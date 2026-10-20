import Foundation

/// Onde a IA roda. Define o que ela pode enxergar (ver docs/PLANO.md, seção 2).
public enum AITier: String, Sendable, Codable {
    /// Sem IA: regras e heurísticas.
    case none
    /// Modelo rodando neste Mac: nada sai dele, então pode ler trechos dos arquivos.
    case local
    /// Assinatura ou chave na nuvem: só metadados e trechos curtos, nas pastas que a pessoa liberar.
    case cloud

    public var label: String {
        switch self {
        case .none: String(localized: "Sem IA")
        case .local: String(localized: "No seu Mac")
        case .cloud: String(localized: "Na nuvem")
        }
    }

    public var icon: String {
        switch self {
        case .none: "slash.circle"
        case .local: "laptopcomputer"
        case .cloud: "cloud"
        }
    }

    /// Trechos do conteúdo dos arquivos podem ser mostrados à IA deste nível (fase 4c).
    public var allowsContentExcerpts: Bool { self == .local }
}

/// A IA escolhida para o Assistente.
public enum AIProvider: Hashable, Sendable {
    case claude(model: String)
    case ollama(model: String)
    case lmStudio(model: String)
    case appleIntelligence

    public var tier: AITier {
        switch self {
        case .claude: .cloud
        case .ollama, .lmStudio, .appleIntelligence: .local
        }
    }

    public var displayName: String {
        switch self {
        case .claude(let model): "Claude · \(model == "opus" ? String(localized: "Forte (Opus)") : String(localized: "Rápido (Sonnet)"))"
        case .ollama(let model): "Ollama · \(model)"
        case .lmStudio(let model): "LM Studio · \(model)"
        case .appleIntelligence: "Apple Intelligence"
        }
    }

    /// Identificador estável para guardar a escolha.
    public var id: String {
        switch self {
        case .claude(let model): "claude:\(model)"
        case .ollama(let model): "ollama:\(model)"
        case .lmStudio(let model): "lmstudio:\(model)"
        case .appleIntelligence: "apple"
        }
    }

    public init?(id: String) {
        if id == "apple" { self = .appleIntelligence; return }
        guard let colon = id.firstIndex(of: ":") else { return nil }
        let model = String(id[id.index(after: colon)...])
        guard !model.isEmpty else { return nil }
        switch id[..<colon] {
        case "claude": self = .claude(model: model)
        case "ollama": self = .ollama(model: model)
        case "lmstudio": self = .lmStudio(model: model)
        default: return nil
        }
    }
}

/// Uma conversa com a IA, qualquer que seja o provedor. As respostas saem em `events`;
/// cada uma termina com `.finished`.
public protocol AssistantSession: AnyObject, Sendable {
    var events: AsyncStream<ChatEvent> { get }
    var isAlive: Bool { get }
    func start() throws
    func send(_ text: String) throws
    func stop()
}

extension ClaudeSession: AssistantSession {}
