import Foundation

public enum DevCategory: String, CaseIterable, Sendable, Codable {
    case worktrees, dependencies, buildOutputs, xcode, simulators, docker, toolCaches, processes

    public var label: String {
        switch self {
        case .worktrees: "Git worktrees"
        case .dependencies: String(localized: "Dependências de projetos")
        case .buildOutputs: String(localized: "Saídas de build")
        case .xcode: "Xcode"
        case .simulators: String(localized: "Simuladores")
        case .docker: "Docker"
        case .toolCaches: String(localized: "Caches de ferramentas e apps")
        case .processes: String(localized: "Processos rodando")
        }
    }

    public var icon: String {
        switch self {
        case .worktrees: "arrow.triangle.branch"
        case .dependencies: "shippingbox"
        case .buildOutputs: "hammer"
        case .xcode: "swift"
        case .simulators: "iphone"
        case .docker: "cube.box"
        case .toolCaches: "internaldrive"
        case .processes: "memorychip"
        }
    }
}

public enum DevSafety: String, Sendable, Codable {
    /// Recriável ou claramente abandonado.
    case safe
    /// Pode estar em uso ou guardar algo que não volta.
    case review
    /// Tem trabalho não salvo (ex.: worktree com alterações). Nunca pré-marcado.
    case care
}

public enum DevAction: Sendable, Hashable {
    /// Manda para o Lixo. Reversível.
    case trash(URL)
    /// `git worktree remove` sem `--force`. Reversível: o branch é mantido.
    case removeWorktree(repo: URL, path: URL, ref: String, isBranch: Bool)
    /// Comando da própria ferramenta (simctl, docker prune, git prune). Irreversível.
    case command(tool: String, arguments: [String])
    /// SIGTERM para um processo do usuário.
    case terminate(pid: Int32)
    /// Só informativo.
    case none

    public var isReversible: Bool {
        switch self {
        case .trash, .removeWorktree: true
        case .command, .terminate, .none: false
        }
    }

    public var isActionable: Bool {
        if case .none = self { return false }
        return true
    }
}

public struct DevItem: Identifiable, Sendable, Hashable {
    public let id: String
    public let category: DevCategory
    public let title: String
    public let detail: String
    public let path: URL?
    /// Espaço em disco que a ação libera.
    public let bytes: Int64
    /// Memória em uso (só processos).
    public let memoryBytes: Int64?
    public let lastActivity: Date?
    public let safety: DevSafety
    /// Por que o Borracha sugere (ou não) mexer nisso, em uma frase.
    public let reason: String
    public let action: DevAction

    public init(
        id: String, category: DevCategory, title: String, detail: String = "",
        path: URL? = nil, bytes: Int64 = 0, memoryBytes: Int64? = nil,
        lastActivity: Date? = nil, safety: DevSafety, reason: String, action: DevAction
    ) {
        self.id = id
        self.category = category
        self.title = title
        self.detail = detail
        self.path = path
        self.bytes = bytes
        self.memoryBytes = memoryBytes
        self.lastActivity = lastActivity
        self.safety = safety
        self.reason = reason
        self.action = action
    }
}

public struct DevReport: Sendable {
    public let items: [DevItem]
    /// Avisos para o usuário, ex.: "Docker está parado".
    public let notes: [String]
    public let duration: TimeInterval

    public init(items: [DevItem], notes: [String], duration: TimeInterval) {
        self.items = items
        self.notes = notes
        self.duration = duration
    }

    public var reclaimableBytes: Int64 {
        items.filter(\.action.isActionable).reduce(0) { $0 + $1.bytes }
    }

    public var safeBytes: Int64 { bytes(.safe) }

    /// Espaço por nível de risco (inclui itens só informativos, como worktrees com alterações).
    public func bytes(_ safety: DevSafety) -> Int64 {
        items.filter { $0.safety == safety && $0.category != .processes }.reduce(0) { $0 + $1.bytes }
    }

    public func items(in category: DevCategory) -> [DevItem] {
        items.filter { $0.category == category }
    }

    public func removing(_ ids: Set<String>) -> DevReport {
        DevReport(items: items.filter { !ids.contains($0.id) }, notes: notes, duration: duration)
    }
}

struct ProbeResult: Sendable {
    var items: [DevItem] = []
    var notes: [String] = []
}

enum DevFormat {
    static func daysAgo(_ date: Date?, now: Date = .now) -> Int? {
        guard let date else { return nil }
        return Int(now.timeIntervalSince(date) / 86_400)
    }

    static func tilde(_ url: URL, home: URL) -> String {
        let p = url.path
        return p.hasPrefix(home.path) ? "~" + p.dropFirst(home.path.count) : p
    }

    static func modificationDate(_ url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }
}
