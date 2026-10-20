import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Cria a sessão do Apple Intelligence (modelo do sistema, no aparelho, sem internet) ou nil se não estiver disponível.
public enum AppleIntelligence {
    public static func makeSession(snapshotURL: URL = AssistantSnapshot.defaultURL) -> (any AssistantSession)? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), SystemLanguageModel.default.availability == .available {
            return AppleSession(snapshotURL: snapshotURL)
        }
        #endif
        return nil
    }

    /// Resultado de ferramenta acima disso é cortado: a janela do modelo da Apple é de ~4 mil tokens no total.
    static let maxToolResultCharacters = 2_000
}

#if canImport(FoundationModels)

@available(macOS 26.0, *)
public final class AppleSession: AssistantSession, @unchecked Sendable {
    public let events: AsyncStream<ChatEvent>

    private let continuation: AsyncStream<ChatEvent>.Continuation
    private let session: LanguageModelSession
    private let sessionID = "apple-\(UUID().uuidString.prefix(8))"
    private let lock = NSLock()
    private var task: Task<Void, Never>?
    private var started = false

    public init(snapshotURL: URL) {
        (events, continuation) = AsyncStream.makeStream(of: ChatEvent.self)
        let server = MCPServer(snapshotURL: snapshotURL)
        let report: @Sendable (String, String) -> Void = { [continuation] name, input in
            continuation.yield(.toolStarted(name: name))
            continuation.yield(.toolUse(name: name, input: input))
        }
        session = LanguageModelSession(
            model: .default,
            tools: AppleTools.all(server: server, report: report),
            instructions: LocalPrompt.text
        )
    }

    public var isAlive: Bool { lock.withLock { started } }

    public func start() throws { lock.withLock { started = true } }

    public func send(_ text: String) throws {
        try start()
        let session = self.session, continuation = self.continuation, id = sessionID
        lock.withLock {
            task = Task {
                continuation.yield(.started(sessionID: id, toolsReady: true))
                var previous = ""
                do {
                    for try await snapshot in session.streamResponse(to: text) {
                        let current = snapshot.content
                        if current.hasPrefix(previous) {
                            let piece = String(current.dropFirst(previous.count))
                            if !piece.isEmpty { continuation.yield(.textDelta(piece)) }
                        }
                        previous = current
                    }
                    if !previous.isEmpty { continuation.yield(.text(previous)) }
                    continuation.yield(.finished(sessionID: id, isError: false, message: previous))
                } catch is CancellationError {
                } catch {
                    continuation.yield(.finished(sessionID: id, isError: true, message: Self.explain(error)))
                }
            }
        }
    }

    public func stop() {
        lock.withLock {
            task?.cancel()
            task = nil
            started = false
        }
        continuation.finish()
    }

    static func explain(_ error: Error) -> String {
        if let generation = error as? LanguageModelSession.GenerationError {
            switch generation {
            case .exceededContextWindowSize:
                return String(localized: "A conversa ficou longa demais para o Apple Intelligence (o modelo tem janela curta). Comece uma nova conversa.")
            case .guardrailViolation:
                return String(localized: "O Apple Intelligence recusou essa resposta pelas regras de segurança do sistema. Reformule a pergunta.")
            case .assetsUnavailable:
                return String(localized: "O modelo do Apple Intelligence ainda não está pronto. Tente de novo em instantes.")
            default: break
            }
        }
        return error.localizedDescription
    }
}

// MARK: Ferramentas

/// As ferramentas do Borracha no formato do Apple Intelligence. Cada uma executa direto no `MCPServer`,
/// avisa a interface (`report`) e devolve um texto curto.
@available(macOS 26.0, *)
enum AppleTools {
    static func all(server: MCPServer, report: @escaping @Sendable (String, String) -> Void) -> [any Tool] {
        [
            Summary(server: server, report: report), DevList(server: server, report: report),
            StaleFiles(server: server, report: report), Duplicates(server: server, report: report),
            Installers(server: server, report: report), FindFiles(server: server, report: report), Screenshots(server: server, report: report),
            ItemDetails(server: server, report: report), MacState(server: server, report: report),
            Memory(server: server, report: report), History(server: server, report: report),
            ProposePlan(server: server, report: report),
        ]
    }

    static func run(_ name: String, _ arguments: [String: Any], server: MCPServer,
                    report: @Sendable (String, String) -> Void) -> String {
        let json = (try? JSONSerialization.data(withJSONObject: arguments)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        report(name, json)
        let text = server.callTool(name, arguments).text
        guard text.count > AppleIntelligence.maxToolResultCharacters else { return text }
        return String(text.prefix(AppleIntelligence.maxToolResultCharacters)) + "\n… (cortado; peça menos itens com o parâmetro limite)"
    }

    @Generable struct NoArguments {
        @Guide(description: "Deixe vazio") var observacao: String?
    }

    @Generable struct Limit {
        @Guide(description: "Máximo de itens (padrão 15)") var limite: Int?
    }

    struct Summary: Tool {
        let server: MCPServer
        let report: @Sendable (String, String) -> Void
        let name = "resumo"
        let description = "Resumo da última varredura: espaço por risco, arquivos parados, prints."
        func call(arguments: NoArguments) async throws -> String { AppleTools.run(name, [:], server: server, report: report) }
    }

    struct DevList: Tool {
        @Generable struct Arguments {
            @Guide(description: "Nível de risco a listar; use todos se a pessoa não pediu um nível", .anyOf(["todos", "seguro", "revisar", "cuidado"])) var risco: String
            @Guide(description: "Máximo de itens (padrão 15)") var limite: Int?
        }
        let server: MCPServer
        let report: @Sendable (String, String) -> Void
        let name = "listar_dev"
        let description = "Itens do modo dev (worktrees, Xcode, Docker, caches, processos), do maior para o menor."
        func call(arguments: Arguments) async throws -> String {
            var args: [String: Any] = ["limite": arguments.limite ?? 15]
            if arguments.risco != "todos" { args["risco"] = arguments.risco }
            return AppleTools.run(name, args, server: server, report: report)
        }
    }

    struct StaleFiles: Tool {
        let server: MCPServer
        let report: @Sendable (String, String) -> Void
        let name = "listar_arquivos_parados"
        let description = "Arquivos de Desktop, Downloads e Documentos sem uso há muitos dias."
        func call(arguments: Limit) async throws -> String {
            AppleTools.run(name, ["limite": arguments.limite ?? 15], server: server, report: report)
        }
    }

    struct Duplicates: Tool {
        let server: MCPServer
        let report: @Sendable (String, String) -> Void
        let name = "listar_duplicatas"
        let description = "Cópias idênticas de arquivos; cada item é a cópia extra que pode ir para o Lixo."
        func call(arguments: Limit) async throws -> String {
            AppleTools.run(name, ["limite": arguments.limite ?? 15], server: server, report: report)
        }
    }

    struct FindFiles: Tool {
        @Generable struct Arguments {
            @Guide(description: "O que a pessoa procura, nas palavras dela") var consulta: String
        }
        let server: MCPServer
        let report: @Sendable (String, String) -> Void
        let name = "buscar_arquivos"
        let description = "Acha arquivos pelo nome, conteúdo e sentido; entende tipo e época."
        func call(arguments: Arguments) async throws -> String {
            AppleTools.run(name, ["consulta": arguments.consulta, "limite": 8], server: server, report: report)
        }
    }

    struct Installers: Tool {
        let server: MCPServer
        let report: @Sendable (String, String) -> Void
        let name = "listar_instaladores"
        let description = "Instaladores .dmg e .pkg de apps que já estão instalados."
        func call(arguments: Limit) async throws -> String {
            AppleTools.run(name, ["limite": arguments.limite ?? 15], server: server, report: report)
        }
    }

    struct Screenshots: Tool {
        let server: MCPServer
        let report: @Sendable (String, String) -> Void
        let name = "listar_prints"
        let description = "Capturas de tela com o nome e o tema sugeridos."
        func call(arguments: Limit) async throws -> String {
            AppleTools.run(name, ["limite": arguments.limite ?? 15], server: server, report: report)
        }
    }

    struct ItemDetails: Tool {
        @Generable struct Arguments {
            @Guide(description: "O id do item, vindo de uma das listas") var id: String
        }
        let server: MCPServer
        let report: @Sendable (String, String) -> Void
        let name = "detalhes_item"
        let description = "Detalhes de um item pelo id: o que a ação faz de verdade e como desfazer."
        func call(arguments: Arguments) async throws -> String {
            AppleTools.run(name, ["id": arguments.id], server: server, report: report)
        }
    }

    struct MacState: Tool {
        let server: MCPServer
        let report: @Sendable (String, String) -> Void
        let name = "estado_do_mac"
        let description = "Disco, memória, swap, CPU, bateria, iCloud e os apps que mais usam memória."
        func call(arguments: NoArguments) async throws -> String { AppleTools.run(name, [:], server: server, report: report) }
    }

    struct Memory: Tool {
        let server: MCPServer
        let report: @Sendable (String, String) -> Void
        let name = "memoria"
        let description = "Hábitos que o Borracha aprendeu sobre a pessoa (onde salva, o que apaga, o que ignora)."
        func call(arguments: NoArguments) async throws -> String { AppleTools.run(name, [:], server: server, report: report) }
    }

    struct History: Tool {
        let server: MCPServer
        let report: @Sendable (String, String) -> Void
        let name = "listar_historico"
        let description = "Ações que o Borracha já executou e se ainda dá para desfazer."
        func call(arguments: Limit) async throws -> String {
            AppleTools.run(name, ["limite": arguments.limite ?? 10], server: server, report: report)
        }
    }

    struct ProposePlan: Tool {
        @Generable struct Item {
            @Guide(description: "O id do item") var id: String
            @Guide(description: "Só para arquivos parados", .anyOf(["lixo", "arquivar"])) var acao: String?
            @Guide(description: "Motivo em uma frase") var motivo: String?
        }
        @Generable struct Arguments {
            @Guide(description: "Título curto do plano") var titulo: String
            @Guide(description: "Itens do plano, só com ids que vieram das listas") var itens: [Item]
        }
        let server: MCPServer
        let report: @Sendable (String, String) -> Void
        let name = "propor_plano"
        let description = "Propõe um plano para a pessoa revisar. NÃO executa nada. Nunca inclua itens de risco cuidado."
        func call(arguments: Arguments) async throws -> String {
            let items = arguments.itens.map { item -> [String: Any] in
                var dict: [String: Any] = ["id": item.id]
                if let a = item.acao { dict["acao"] = a }
                if let m = item.motivo { dict["motivo"] = m }
                return dict
            }
            return AppleTools.run(name, ["titulo": arguments.titulo, "itens": items], server: server, report: report)
        }
    }
}

#endif
