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
    enum Role { case user, assistant, tools, error }

    let id = UUID()
    let role: Role
    var text: String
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

    private(set) var messages: [ChatMessage] = []
    private(set) var isRunning = false
    private(set) var status: Status
    var draft = ""

    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var sessionID: String?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var streamingID: UUID?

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

    func newConversation() {
        cancel()
        messages = []
        sessionID = nil
    }

    func cancel() {
        task?.cancel()
        task = nil
        isRunning = false
    }

    func send(_ text: String? = nil) {
        let message = (text ?? draft).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty, !isRunning, let app else { return }
        draft = ""
        guard let claude = ClaudeCLI.locate() else {
            status = .notInstalled
            return
        }
        messages.append(ChatMessage(role: .user, text: message))

        let options: ClaudeCLI.Options
        do {
            options = try prepare(claude: claude, app: app)
        } catch {
            messages.append(ChatMessage(role: .error, text: error.localizedDescription))
            return
        }

        isRunning = true
        streamingID = nil
        task = Task {
            do {
                for try await event in ClaudeCLI.send(message, options: options) {
                    handle(event)
                }
            } catch is CancellationError {
            } catch {
                messages.append(ChatMessage(role: .error, text: error.localizedDescription))
            }
            isRunning = false
            streamingID = nil
        }
    }

    /// Grava o que a IA pode ver e o `--mcp-config` antes de cada mensagem.
    private func prepare(claude: URL, app: AppModel) throws -> ClaudeCLI.Options {
        let support = URL.applicationSupportDirectory.appending(path: "Borracha", directoryHint: .isDirectory)
        let workspace = support.appending(path: "assistente", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)

        let snapshot = AssistantSnapshot.defaultURL
        try AssistantSnapshot(
            devReport: app.dev.report, staleRecords: app.staleRecords, screenshots: app.screenshots,
            scan: app.report, fullDiskAccess: app.fullDiskAccess == .granted, staleDays: app.staleDays
        ).write(to: snapshot)

        let helper = Bundle.main.executableURL!.deletingLastPathComponent().appending(path: "borracha-mcp")
        guard FileManager.default.isExecutableFile(atPath: helper.path) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey:
                "O servidor de ferramentas do Borracha (borracha-mcp) não está junto do app. Gere o app de novo com scripts/bundle.sh."])
        }
        let config = support.appending(path: "mcp.json")
        try ClaudeCLI.mcpConfig(helper: helper, snapshot: snapshot).write(to: config, options: .atomic)

        return ClaudeCLI.Options(executable: claude, mcpConfig: config,
                                 workingDirectory: workspace, resumeSessionID: sessionID)
    }

    private func handle(_ event: ChatEvent) {
        switch event {
        case .started(let id, let toolsReady):
            sessionID = id
            if !toolsReady {
                // Sem as ferramentas a IA só poderia inventar: interrompe a resposta.
                messages.append(ChatMessage(role: .error,
                    text: "As ferramentas do Borracha não conectaram, então a resposta foi interrompida para a IA não inventar dados. Tente de novo; se continuar, reabra o Borracha."))
                task?.cancel()
            }
        case .textDelta(let text):
            if let id = streamingID, let i = messages.firstIndex(where: { $0.id == id }) {
                messages[i].text += text
            } else {
                let message = ChatMessage(role: .assistant, text: text)
                streamingID = message.id
                messages.append(message)
            }
        case .text(let full):
            if let id = streamingID, let i = messages.firstIndex(where: { $0.id == id }) {
                messages[i].text = full
            } else {
                messages.append(ChatMessage(role: .assistant, text: full))
            }
            streamingID = nil
        case .toolUse(let name, let input):
            streamingID = nil
            let tool = ClaudeCLI.shortToolName(name)
            if tool == MCPServer.proposePlanTool {
                appendPlan(input)
            } else if let last = messages.last, last.role == .tools {
                messages[messages.count - 1].text += ", " + Self.toolLabel(tool)
            } else {
                messages.append(ChatMessage(role: .tools, text: "Consultou " + Self.toolLabel(tool)))
            }
        case .finished(let id, let isError, let text):
            if let id { sessionID = id }
            if isError {
                let detail = text ?? "Erro desconhecido"
                if Self.looksLikeLoginProblem(detail) {
                    status = .needsLogin(detail)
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

    private func appendPlan(_ input: String) {
        guard let app,
              let obj = (try? JSONSerialization.jsonObject(with: Data(input.utf8))) as? [String: Any],
              let plan = AssistantPlan(toolInput: obj) else { return }
        let devItems = Dictionary(uniqueKeysWithValues: app.dev.allItems.map { ($0.id, $0) })
        let files = Dictionary(uniqueKeysWithValues: app.staleRecords.map { ($0.url.path, $0) })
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

    static func toolLabel(_ tool: String) -> String {
        switch tool {
        case "resumo": "o resumo"
        case "listar_dev": "os itens do Dev"
        case "listar_arquivos_parados": "os arquivos parados"
        case "listar_prints": "os prints"
        default: tool
        }
    }

    static func looksLikeLoginProblem(_ text: String) -> Bool {
        let t = text.lowercased()
        return ["/login", "not logged in", "invalid api key", "authenticat", "oauth", "expired"].contains(where: t.contains)
    }
}
