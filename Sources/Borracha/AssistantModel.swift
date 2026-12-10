import BorrachaCore
import Foundation

/// Uma linha do cartão de plano, já ligada ao item real que o executor sabe tratar.
struct PlanLine: Identifiable {
    enum Target {
        case dev(DevItem)
        case file(FileRecord, archive: Bool)
    }

    /// Andamento da linha quando o plano é aplicado.
    enum Status: Equatable {
        case pending
        case running
        case done
        case failed(String)
    }

    let id: String
    let target: Target
    let reason: String?
    var checked = true
    var status: Status = .pending

    var title: String {
        switch target {
        case .dev(let item): item.title
        case .file(let record, let archive):
            archive ? String(localized: "Arquivar \(record.url.lastPathComponent)")
                    : String(localized: "Mandar para o Lixo: \(record.url.lastPathComponent)")
        }
    }

    var bytes: Int64 {
        switch target {
        case .dev(let item): item.bytes
        case .file(let record, _): record.bytes
        }
    }

    var safety: DevSafety {
        switch target {
        case .dev(let item): item.safety
        case .file: .review
        }
    }

    var isReversible: Bool {
        switch target {
        case .dev(let item): item.action.isReversible
        case .file: true
        }
    }
}

struct ChatMessage: Identifiable {
    enum Role { case user, assistant, steps, error }

    struct Step: Identifiable {
        let id = UUID()
        let label: String
        var done = false
    }

    let id = UUID()
    let role: Role
    var text: String
    var steps: [Step] = []
    var planTitle: String?
    var plan: [PlanLine] = []
    var planApplied = false
    var planApplying = false
    /// Ids que a IA citou e que o Borracha não reconheceu (ou bloqueou, como "cuidado").
    var skipped = 0
}

@MainActor
@Observable
final class AssistantModel {
    enum Status: Equatable {
        case ready
        case notInstalled
        case needsLogin(String)
        /// A IA local escolhida não está pronta (servidor parado, sem modelo, recurso desligado).
        case localUnavailable(String)
    }

    private(set) var messages: [ChatMessage] = []
    private(set) var isRunning = false
    private(set) var status: Status
    var draft = ""
    /// A IA escolhida. Quem nunca escolheu fica com a melhor opção local detectada, ou com o Claude.
    private(set) var provider: AIProvider
    private(set) var localStatuses: [LocalAIStatus] = []
    private(set) var isDetecting = false
    @ObservationIgnored private var chosenByUser: Bool

    /// O login do Claude expirou: ainda dá para tentar de novo depois de entrar.
    var isNeedsLogin: Bool { if case .needsLogin = status { true } else { false } }

    var availableLocalProviders: [AIProvider] { localStatuses.flatMap(\.providers) }

    /// Escolha feita no menu: guarda e recomeça a conversa (cada IA tem o seu contexto).
    func choose(_ new: AIProvider) {
        guard new != provider else { return }
        chosenByUser = true
        UserDefaults.standard.set(new.id, forKey: "assistantProvider")
        provider = new
        newConversation()
        status = computeStatus()
    }

    /// Procura de novo o que há de IA local (só fala com o próprio Mac, em localhost).
    func refreshLocal() async {
        guard !isDetecting else { return }
        isDetecting = true
        localStatuses = await LocalAIDetector.detect()
        isDetecting = false
        // Sem Claude instalado e sem escolha feita, a IA local pronta vira a padrão (com a conversa parada e vazia).
        // Com o Claude instalado nada muda sozinho: modelos locais pequenos são mais fracos, então a troca é da pessoa.
        if !chosenByUser, messages.isEmpty, !isRunning, provider.tier == .cloud, ClaudeCLI.locate() == nil,
           let local = availableLocalProviders.first {
            provider = local
            restartSession()
        }
        status = computeStatus()
    }

    private func computeStatus() -> Status {
        switch provider {
        case .claude:
            return ClaudeCLI.locate() == nil ? .notInstalled : .ready
        case .ollama, .lmStudio, .appleIntelligence:
            guard !localStatuses.isEmpty else { return .ready } // ainda detectando
            if availableLocalProviders.contains(provider) { return .ready }
            let runtime: LocalAIStatus.Runtime = switch provider {
            case .ollama: .ollama
            case .lmStudio: .lmStudio
            default: .appleIntelligence
            }
            let hint = localStatuses.first { $0.runtime == runtime }?.hint
                ?? String(localized: "Esta IA local não está disponível agora.")
            return .localUnavailable(hint)
        }
    }

    /// O comando entre crases de uma dica (ex.: `ollama pull qwen2.5:3b`), para copiar.
    static func command(in hint: String) -> String? {
        guard let start = hint.firstIndex(of: "`"), let end = hint[hint.index(after: start)...].firstIndex(of: "`") else { return nil }
        return String(hint[hint.index(after: start)..<end])
    }

    private var claudeModel: String {
        if case .claude(let model) = provider { return model }
        return "sonnet"
    }

    /// Varreduras com mais que isso são refeitas antes de responder.
    static let maxScanAge: TimeInterval = 3600

    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var sessionID: String?
    @ObservationIgnored private var session: (any AssistantSession)?
    @ObservationIgnored private var listener: Task<Void, Never>?
    @ObservationIgnored private var streamingID: UUID?
    /// Ferramentas anunciadas por `toolStarted` que ainda não chegaram completas.
    @ObservationIgnored private var pendingToolStarts = 0

    init() {
        let defaults = UserDefaults.standard
        // "assistantModel" era a escolha antiga, só entre os modelos do Claude.
        let saved = defaults.string(forKey: "assistantProvider").flatMap(AIProvider.init(id:))
            ?? defaults.string(forKey: "assistantModel").map { AIProvider.claude(model: $0) }
        chosenByUser = saved != nil
        provider = saved ?? .claude(model: "sonnet")
        status = ClaudeCLI.locate() == nil && saved?.tier != .local ? .notInstalled : .ready
    }

    func attach(_ app: AppModel) {
        self.app = app
        Task { await refreshLocal() }
    }

    static var suggestions: [String] {
        [
            String(localized: "O que dá para apagar com segurança?"),
            String(localized: "Quais worktrees posso remover?"),
            String(localized: "O que está usando memória agora?"),
            String(localized: "Quais arquivos parados são maiores?"),
        ]
    }

    // MARK: Sessão

    /// Abre a IA antes de a pessoa digitar, para a primeira resposta vir mais rápido.
    func prewarm() {
        guard status == .ready, session?.isAlive != true else { return }
        try? openSession()
    }

    private func makeSession(_ app: AppModel) throws -> any AssistantSession {
        try writeSnapshot(app)
        switch provider {
        case .claude:
            guard let claude = ClaudeCLI.locate() else {
                status = .notInstalled
                throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey: String(localized: "O Claude Code não está instalado.")])
            }
            return ClaudeSession(options: try options(claude: claude))
        case .ollama(let model):
            return LocalSession(.init(baseURL: LocalAIDetector.ollamaURL, model: model, label: "Ollama"))
        case .lmStudio(let model):
            return LocalSession(.init(baseURL: LocalAIDetector.lmStudioURL, model: model, label: "LM Studio"))
        case .appleIntelligence:
            guard let session = AppleIntelligence.makeSession() else {
                status = .localUnavailable(String(localized: "O Apple Intelligence não está disponível. Ligue em Ajustes do Sistema."))
                throw CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: String(localized: "O Apple Intelligence não está disponível.")])
            }
            return session
        }
    }

    private func openSession() throws {
        guard let app else { return }
        let new = try makeSession(app)
        try new.start()
        session = new
        listener?.cancel()
        listener = Task { [weak self] in
            for await event in new.events {
                self?.handle(event)
            }
            // A sessão acabou: a próxima mensagem abre outra.
            if let current = self?.session, current === new { self?.session = nil }
        }
    }

    private func restartSession() {
        session?.stop()
        session = nil
        if !isRunning { prewarm() }
    }

    /// Só para `--snapshots`: uma conversa de exemplo, para fotografar a tela do chat.
    func seedForSnapshot() {
        let sample = DevItem(id: "snap", category: .xcode, title: "Cache de módulos (DerivedData)", path: nil,
                             bytes: 5_340_000_000, safety: .safe, reason: "Recriado no próximo build.",
                             action: .trash(URL(filePath: "/tmp/x")))
        var steps = ChatMessage(role: .steps, text: "", steps: [.init(label: "Lendo o resumo da varredura", done: true),
                                                                .init(label: "Olhando os itens do Dev", done: true)])
        steps.steps[1].done = true
        messages = [
            ChatMessage(role: .user, text: "O que apagar com segurança?"),
            steps,
            ChatMessage(role: .assistant, text: "Achei **5,3 GB** que dá para liberar sem perder nada: o cache de módulos do Xcode, que o próprio Xcode recria no próximo build."),
            ChatMessage(role: .assistant, text: "", planTitle: "Limpar o cache do Xcode",
                        plan: [PlanLine(id: "snap", target: .dev(sample), reason: "Recriado no próximo build.")]),
        ]
    }

    func newConversation() {
        cancel()
        messages = []
        sessionID = nil
        restartSession()
    }

    func cancel() {
        session?.stop()
        session = nil
        isRunning = false
        streamingID = nil
        pendingToolStarts = 0
        finishSteps()
    }

    // MARK: Mensagens

    func send(_ text: String? = nil) {
        let message = (text ?? draft).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty, !isRunning, let app else { return }
        draft = ""
        status = computeStatus()
        guard status == .ready else { return }
        messages.append(ChatMessage(role: .user, text: message))
        isRunning = true
        streamingID = nil
        pendingToolStarts = 0

        Task {
            await ensureFreshScan(app)
            guard isRunning else { return } // cancelado durante a varredura
            do {
                let topApps = await MacStats.topMemoryApps(limit: 8)
                try writeSnapshot(app, topApps: topApps)
                if session?.isAlive != true { try openSession() }
                try session?.send(message)
            } catch {
                messages.append(ChatMessage(role: .error, text: error.localizedDescription))
                isRunning = false
                finishSteps()
            }
        }
    }

    /// Sem varredura, ou com uma de mais de 1 h: varre antes de responder.
    private func ensureFreshScan(_ app: AppModel) async {
        let newest = [app.report?.finishedAt, app.dev.scannedAt].compactMap { $0 }.max()
        let stale = newest.map { Date.now.timeIntervalSince($0) > Self.maxScanAge } ?? true
        guard stale || app.isBusy else { return }
        addStep(app.isBusy ? String(localized: "Esperando a varredura terminar") : String(localized: "Varrendo o Mac (arquivos e projetos)"))
        if !app.isBusy { app.scanAll() }
        while app.isBusy { try? await Task.sleep(for: .milliseconds(400)) }
        finishSteps()
    }

    /// Grava o que a IA pode ver (o servidor MCP lê esse arquivo a cada consulta).
    private func writeSnapshot(_ app: AppModel, topApps: [AppMemory]? = nil) throws {
        let monitor = app.monitor
        // Disco, memória e bateria são leituras baratas: sempre frescas, mesmo sem a tela Mac aberta.
        let mac = AssistantSnapshot.MacEntry(
            modelo: monitor.machine, disk: MacStats.disk(), memory: MacStats.memory(), cpu: monitor.cpu,
            cores: monitor.cores,
            battery: MacStats.battery(), icloud: monitor.icloud, topApps: topApps ?? monitor.topApps)
        try AssistantSnapshot(
            devReport: app.dev.report, staleRecords: app.staleRecords, screenshots: app.screenshots,
            scan: app.report, journal: app.journal, mac: mac, memory: app.memory.rules,
            fullDiskAccess: app.fullDiskAccess == .granted,
            staleDays: app.staleDays
        ).write(to: AssistantSnapshot.defaultURL)
    }

    private func options(claude: URL) throws -> ClaudeCLI.Options {
        let support = URL.applicationSupportDirectory.appending(path: "Borracha", directoryHint: .isDirectory)
        let workspace = support.appending(path: "assistente", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)

        let helper = Bundle.main.executableURL!.deletingLastPathComponent().appending(path: "borracha-mcp")
        guard FileManager.default.isExecutableFile(atPath: helper.path) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey:
                String(localized: "O servidor de ferramentas do Borracha (borracha-mcp) não está junto do app. Gere o app de novo com scripts/bundle.sh.")])
        }
        let config = support.appending(path: "mcp.json")
        try ClaudeCLI.mcpConfig(helper: helper, snapshot: AssistantSnapshot.defaultURL).write(to: config, options: .atomic)

        return ClaudeCLI.Options(executable: claude, mcpConfig: config, workingDirectory: workspace,
                                 resumeSessionID: sessionID, model: claudeModel)
    }

    // MARK: Eventos

    private func handle(_ event: ChatEvent) {
        switch event {
        case .started(let id, let toolsReady):
            sessionID = id
            if !toolsReady && isRunning {
                // Sem as ferramentas a IA só poderia inventar: interrompe a resposta.
                messages.append(ChatMessage(role: .error,
                    text: String(localized: "As ferramentas do Borracha não conectaram, então a resposta foi interrompida para a IA não inventar dados. Tente de novo; se continuar, reabra o Borracha.")))
                cancel()
            }
        case .textDelta(let text):
            finishSteps()
            if let id = streamingID, let i = messages.firstIndex(where: { $0.id == id }) {
                messages[i].text += text
            } else {
                let message = ChatMessage(role: .assistant, text: text)
                streamingID = message.id
                messages.append(message)
            }
        case .text(let full):
            finishSteps()
            if full.isEmpty {
                // A IA trocou a resposta por uma consulta: tira o balão que já tinha aparecido.
                if let id = streamingID { messages.removeAll { $0.id == id } }
                streamingID = nil
                return
            }
            if let id = streamingID, let i = messages.firstIndex(where: { $0.id == id }) {
                messages[i].text = full
            } else {
                messages.append(ChatMessage(role: .assistant, text: full))
            }
            streamingID = nil
        case .toolStarted(let name):
            streamingID = nil
            pendingToolStarts += 1
            addStep(Self.stepLabel(ClaudeCLI.shortToolName(name)))
        case .toolUse(let name, let input):
            streamingID = nil
            let tool = ClaudeCLI.shortToolName(name)
            if pendingToolStarts > 0 {
                pendingToolStarts -= 1
            } else {
                addStep(Self.stepLabel(tool))
            }
            if tool == MCPServer.proposePlanTool {
                finishSteps()
                appendPlan(input)
            }
        case .finished(let id, let isError, let text):
            if let id { sessionID = id }
            isRunning = false
            streamingID = nil
            pendingToolStarts = 0
            finishSteps()
            if isError {
                let detail = text ?? String(localized: "Erro desconhecido")
                if provider.tier == .cloud, Self.looksLikeLoginProblem(detail) {
                    status = .needsLogin(detail)
                    session?.stop()
                    session = nil
                }
                // O Claude Code repete o erro como texto; mostra só uma vez, como erro.
                if let last = messages.last, last.role == .assistant, last.text == detail {
                    messages.removeLast()
                }
                messages.append(ChatMessage(role: .error, text: detail))
            } else if status != .ready {
                status = .ready
            }
        }
    }

    /// Acrescenta um passo ao bloco de passos atual (e conclui o anterior).
    private func addStep(_ label: String) {
        if let last = messages.indices.last, messages[last].role == .steps {
            for i in messages[last].steps.indices { messages[last].steps[i].done = true }
            messages[last].steps.append(.init(label: label))
        } else {
            messages.append(ChatMessage(role: .steps, text: "", steps: [.init(label: label)]))
        }
    }

    private func finishSteps() {
        guard let last = messages.indices.last, messages[last].role == .steps else { return }
        for i in messages[last].steps.indices { messages[last].steps[i].done = true }
    }

    static func stepLabel(_ tool: String) -> String {
        switch tool {
        case "resumo": String(localized: "Lendo o resumo da varredura")
        case "listar_dev": String(localized: "Olhando os itens do Dev")
        case "listar_arquivos_parados": String(localized: "Olhando os arquivos parados")
        case "listar_prints": String(localized: "Olhando os prints")
        case "buscar_arquivos": String(localized: "Procurando nos seus arquivos")
        case "listar_duplicatas": String(localized: "Procurando arquivos repetidos")
        case "listar_instaladores": String(localized: "Olhando instaladores de apps que você já tem")
        case "detalhes_item": String(localized: "Conferindo os detalhes do item")
        case "listar_historico": String(localized: "Olhando o histórico de ações")
        case "estado_do_mac": String(localized: "Lendo disco, memória e iCloud do Mac")
        case "memoria": String(localized: "Consultando o que aprendi sobre os seus hábitos")
        case MCPServer.proposePlanTool: String(localized: "Montando o plano")
        default: String(localized: "Consultando \(tool)")
        }
    }

    private func appendPlan(_ input: String) {
        guard let app,
              let obj = (try? JSONSerialization.jsonObject(with: Data(input.utf8))) as? [String: Any],
              let plan = AssistantPlan(toolInput: obj) else { return }
        let devItems = Dictionary(app.dev.allItems.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let files = Dictionary(app.planFileRecords.map { ($0.url.path, $0) }, uniquingKeysWith: { first, _ in first })
        var lines: [PlanLine] = []
        var skipped = 0
        for step in plan.passos {
            if let item = devItems[step.id], item.action.isActionable, item.safety != .care {
                lines.append(PlanLine(id: step.id, target: .dev(item), reason: step.motivo))
            } else if let record = files[step.id] {
                lines.append(PlanLine(id: step.id, target: .file(record, archive: step.acao == "arquivar"),
                                      reason: step.motivo))
            } else {
                skipped += 1
            }
        }
        // O servidor recusa planos com ids inválidos e a IA corrige: só mostra o cartão do plano que vale por inteiro.
        guard skipped == 0, !lines.isEmpty else { return }
        messages.append(ChatMessage(role: .assistant, text: "", planTitle: plan.titulo, plan: lines))
    }

    func toggle(_ lineID: String, in messageID: UUID) {
        guard let m = messages.firstIndex(where: { $0.id == messageID }),
              let l = messages[m].plan.firstIndex(where: { $0.id == lineID }) else { return }
        messages[m].plan[l].checked.toggle()
    }

    /// Aplica as linhas marcadas, uma de cada vez, pelo mesmo executor da interface (diário e desfazer).
    /// Cada linha mostra o andamento e, no fim, o chat ganha um resumo do que deu certo.
    func apply(_ messageID: UUID) async {
        guard let app, let m = messages.firstIndex(where: { $0.id == messageID }),
              !messages[m].planApplying, !messages[m].planApplied else { return }
        messages[m].planApplying = true
        var freed: Int64 = 0
        var done = 0
        var failures: [String] = []

        for (l, line) in messages[m].plan.enumerated() where line.checked {
            messages[m].plan[l].status = .running
            let before = Set(app.journal.map(\.id))
            app.lastError = nil
            switch line.target {
            case .dev(let item): await app.dev.apply([item])
            case .file(let record, let toArchive):
                if toArchive { await app.archiveByDate([record]) } else { await app.trash([record]) }
            }
            if let error = app.lastError {
                // O erro aparece na própria linha; o alerta da janela fica para o resto do app.
                app.lastError = nil
                messages[m].plan[l].status = .failed(error)
                failures.append(line.title)
            } else {
                let added = app.journal.filter { !before.contains($0.id) }
                freed += added.isEmpty ? line.bytes : added.reduce(0) { $0 + $1.bytes }
                done += 1
                messages[m].plan[l].status = .done
            }
        }

        messages[m].planApplying = false
        messages[m].planApplied = true
        messages.append(ChatMessage(role: .assistant, text: Self.summary(done: done, failures: failures, freed: freed)))
    }

    static func summary(done: Int, failures: [String], freed: Int64) -> String {
        var parts: [String] = []
        if done > 0 {
            parts.append(String(localized: "Pronto: \(done) de \(done + failures.count) itens aplicados, \(freed.formattedBytes) liberados."))
            parts.append(String(localized: "Tudo que é reversível pode ser desfeito no Histórico."))
        }
        if !failures.isEmpty {
            parts.append(String(localized: "Não consegui aplicar: \(failures.joined(separator: ", ")). O motivo está em cada linha do plano."))
        }
        return parts.joined(separator: " ")
    }

    static func looksLikeLoginProblem(_ text: String) -> Bool {
        let t = text.lowercased()
        return ["/login", "not logged in", "invalid api key", "authenticat", "oauth", "expired"].contains(where: t.contains)
    }
}
