import BorrachaCore
import Foundation

/// Uma linha do cartão de plano, já ligada ao item real que o executor sabe tratar.
struct PlanLine: Identifiable {
    enum Target {
        case dev(DevItem)
        case file(FileRecord, archive: Bool)
    }

    let id: String
    let target: Target
    let reason: String?
    var checked = true

    var title: String {
        switch target {
        case .dev(let item): item.title
        case .file(let record, let archive):
            (archive ? "Arquivar " : "Mandar para o Lixo: ") + record.url.lastPathComponent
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
    }

    enum Model: String, CaseIterable, Identifiable {
        case fast = "sonnet"
        case strong = "opus"
        var id: Self { self }
        var label: String {
            switch self {
            case .fast: "Rápido · Sonnet"
            case .strong: "Forte · Opus"
            }
        }
    }

    private(set) var messages: [ChatMessage] = []
    private(set) var isRunning = false
    private(set) var status: Status
    var draft = ""
    var model: Model = Model(rawValue: UserDefaults.standard.string(forKey: "assistantModel") ?? "") ?? .fast {
        didSet {
            UserDefaults.standard.set(model.rawValue, forKey: "assistantModel")
            restartSession()
        }
    }

    /// Varreduras com mais que isso são refeitas antes de responder.
    static let maxScanAge: TimeInterval = 3600

    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var sessionID: String?
    @ObservationIgnored private var session: ClaudeSession?
    @ObservationIgnored private var listener: Task<Void, Never>?
    @ObservationIgnored private var streamingID: UUID?
    /// Ferramentas anunciadas por `toolStarted` que ainda não chegaram completas.
    @ObservationIgnored private var pendingToolStarts = 0

    init() {
        status = ClaudeCLI.locate() == nil ? .notInstalled : .ready
    }

    func attach(_ app: AppModel) {
        self.app = app
    }

    static let suggestions = [
        "O que dá para apagar com segurança?",
        "Quais worktrees posso remover?",
        "O que está usando memória agora?",
        "Quais arquivos parados são maiores?",
    ]

    // MARK: Sessão

    /// Abre o Claude Code antes de a pessoa digitar, para a primeira resposta vir mais rápido.
    func prewarm() {
        guard status != .notInstalled, session?.isAlive != true else { return }
        try? openSession()
    }

    private func openSession() throws {
        guard let claude = ClaudeCLI.locate(), let app else {
            status = .notInstalled
            return
        }
        try writeSnapshot(app)
        let new = ClaudeSession(options: try options(claude: claude))
        try new.start()
        session = new
        listener?.cancel()
        listener = Task { [weak self] in
            for await event in new.events {
                self?.handle(event)
            }
            // O processo acabou: a próxima mensagem abre outro, retomando a conversa.
            if self?.session === new { self?.session = nil }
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
        guard ClaudeCLI.locate() != nil else {
            status = .notInstalled
            return
        }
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
        addStep(app.isBusy ? "Esperando a varredura terminar" : "Varrendo o Mac (arquivos e projetos)")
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
                "O servidor de ferramentas do Borracha (borracha-mcp) não está junto do app. Gere o app de novo com scripts/bundle.sh."])
        }
        let config = support.appending(path: "mcp.json")
        try ClaudeCLI.mcpConfig(helper: helper, snapshot: AssistantSnapshot.defaultURL).write(to: config, options: .atomic)

        return ClaudeCLI.Options(executable: claude, mcpConfig: config, workingDirectory: workspace,
                                 resumeSessionID: sessionID, model: model.rawValue)
    }

    // MARK: Eventos

    private func handle(_ event: ChatEvent) {
        switch event {
        case .started(let id, let toolsReady):
            sessionID = id
            if !toolsReady && isRunning {
                // Sem as ferramentas a IA só poderia inventar: interrompe a resposta.
                messages.append(ChatMessage(role: .error,
                    text: "As ferramentas do Borracha não conectaram, então a resposta foi interrompida para a IA não inventar dados. Tente de novo; se continuar, reabra o Borracha."))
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
                let detail = text ?? "Erro desconhecido"
                if Self.looksLikeLoginProblem(detail) {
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
        case "resumo": "Lendo o resumo da varredura"
        case "listar_dev": "Olhando os itens do Dev"
        case "listar_arquivos_parados": "Olhando os arquivos parados"
        case "listar_prints": "Olhando os prints"
        case "detalhes_item": "Conferindo os detalhes do item"
        case "listar_historico": "Olhando o histórico de ações"
        case "estado_do_mac": "Lendo disco, memória e iCloud do Mac"
        case "memoria": "Consultando o que aprendi sobre os seus hábitos"
        case MCPServer.proposePlanTool: "Montando o plano"
        default: "Consultando \(tool)"
        }
    }

    private func appendPlan(_ input: String) {
        guard let app,
              let obj = (try? JSONSerialization.jsonObject(with: Data(input.utf8))) as? [String: Any],
              let plan = AssistantPlan(toolInput: obj) else { return }
        let devItems = Dictionary(app.dev.allItems.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let files = Dictionary(app.staleRecords.map { ($0.url.path, $0) }, uniquingKeysWith: { first, _ in first })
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
        messages.append(ChatMessage(role: .assistant, text: "", planTitle: plan.titulo, plan: lines, skipped: skipped))
    }

    func toggle(_ lineID: String, in messageID: UUID) {
        guard let m = messages.firstIndex(where: { $0.id == messageID }),
              let l = messages[m].plan.firstIndex(where: { $0.id == lineID }) else { return }
        messages[m].plan[l].checked.toggle()
    }

    /// Aplica as linhas marcadas pelo mesmo executor da interface (diário e desfazer).
    func apply(_ messageID: UUID) async {
        guard let app, let m = messages.firstIndex(where: { $0.id == messageID }) else { return }
        let lines = messages[m].plan.filter(\.checked)
        var devItems: [DevItem] = []
        var trash: [FileRecord] = []
        var archive: [FileRecord] = []
        for line in lines {
            switch line.target {
            case .dev(let item): devItems.append(item)
            case .file(let record, let toArchive): if toArchive { archive.append(record) } else { trash.append(record) }
            }
        }
        if !devItems.isEmpty { await app.dev.apply(devItems) }
        if !trash.isEmpty { await app.trash(trash) }
        if !archive.isEmpty { await app.archiveByDate(archive) }
        messages[m].planApplied = true
    }

    static func looksLikeLoginProblem(_ text: String) -> Bool {
        let t = text.lowercased()
        return ["/login", "not logged in", "invalid api key", "authenticat", "oauth", "expired"].contains(where: t.contains)
    }
}
