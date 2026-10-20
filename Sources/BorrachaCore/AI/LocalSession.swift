import Foundation

/// Instruções curtas para modelos locais, que têm contexto pequeno (o prompt do Claude passa de 900 palavras).
public enum LocalPrompt {
    public static let text = """
    Você é o assistente do Borracha, um app de Mac que limpa e organiza arquivos. Responda no idioma em que a pessoa escrever (português do Brasil por padrão), \
    curto e direto.
    Você só sabe o que as ferramentas dizem: CHAME a ferramenta você mesma antes de responder (nunca peça para a \
    pessoa chamá-la nem escreva o nome dela como instrução) e nunca invente números, itens ou hábitos. \
    Se uma ferramenta não trouxer algo, diga que não sabe. Use o "resumoLegivel" quando existir.
    Você nunca apaga nada. Para sugerir limpeza: 1) chame listar_dev (ou listar_arquivos_parados, listar_duplicatas, listar_instaladores); 2) chame propor_plano \
    usando SÓ os ids que ela devolveu, copiados exatamente. Depois de propor_plano, diga em uma frase o que o plano faz; \
    a pessoa revisa e aplica pelo cartão do plano no app (botão Aplicar), então nunca peça para ela digitar nada. \
    Nunca inclua itens de risco "cuidado".
    Nada é apagado de vez: vai para o Lixo e dá para desfazer pelo Histórico. Comandos de ferramentas (docker prune, \
    simctl) e encerrar processos não têm desfazer: avise.
    Para achar um arquivo que a pessoa descreve, chame buscar_arquivos com as palavras dela e diga onde ele está.
    Datas vêm no horário do Mac; fale no horário local. A memória (memoria) são hábitos observados, não certezas.
    """
}

/// Conversa com um modelo local (Ollama, LM Studio) pela API compatível com a da OpenAI. As ferramentas do
/// Borracha rodam aqui dentro: o modelo pede, o app executa e devolve o resultado. Nada sai do Mac.
public final class LocalSession: AssistantSession, @unchecked Sendable {
    public struct Configuration: Sendable {
        public var baseURL: URL
        public var model: String
        public var label: String
        public var snapshotURL: URL
        public var urlSession: URLSession
        /// Máximo de idas e voltas com ferramentas por pergunta.
        public var maxSteps: Int
        /// Resultado de ferramenta acima disso é cortado (o contexto de modelos locais é curto).
        public var maxToolResultCharacters: Int
        /// Orçamento do histórico enviado ao modelo.
        public var maxHistoryCharacters: Int

        public init(baseURL: URL, model: String, label: String, snapshotURL: URL = AssistantSnapshot.defaultURL,
                    urlSession: URLSession = LocalSession.makeURLSession(), maxSteps: Int = 6,
                    maxToolResultCharacters: Int = 4_000, maxHistoryCharacters: Int = 12_000) {
            self.baseURL = baseURL
            self.model = model
            self.label = label
            self.snapshotURL = snapshotURL
            self.urlSession = urlSession
            self.maxSteps = maxSteps
            self.maxToolResultCharacters = maxToolResultCharacters
            self.maxHistoryCharacters = maxHistoryCharacters
        }
    }

    public let events: AsyncStream<ChatEvent>

    private let continuation: AsyncStream<ChatEvent>.Continuation
    private let agent: Agent
    private let lock = NSLock()
    private var task: Task<Void, Never>?
    private var started = false

    public init(_ configuration: Configuration) {
        (events, continuation) = AsyncStream.makeStream(of: ChatEvent.self)
        agent = Agent(configuration, continuation: continuation)
    }

    /// Sem cache e com tempo longo: carregar um modelo na memória pode levar um minuto.
    public static func makeURLSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 300
        config.timeoutIntervalForResource = 900
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }

    public var isAlive: Bool { lock.withLock { started } }

    public func start() throws { lock.withLock { started = true } }

    public func send(_ text: String) throws {
        try start()
        let agent = self.agent
        lock.withLock {
            task = Task { await agent.run(text) }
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

    // MARK: Agente

    private actor Agent {
        struct ToolCall {
            var id = ""
            var name = ""
            var arguments = ""
        }

        let config: Configuration
        let continuation: AsyncStream<ChatEvent>.Continuation
        let server: MCPServer
        let sessionID = "local-\(UUID().uuidString.prefix(8))"
        var messages: [[String: Any]] = []

        init(_ config: Configuration, continuation: AsyncStream<ChatEvent>.Continuation) {
            self.config = config
            self.continuation = continuation
            server = MCPServer(snapshotURL: config.snapshotURL)
        }

        /// A ferramenta (sem argumentos) que o modelo citou no texto em vez de chamar. Modelos pequenos fazem isso:
        /// respondem "use o comando estado_do_mac". Executar por ele dá a resposta que a pessoa queria.
        static func mentionedTool(in text: String) -> String? {
            MCPServer.argumentFreeTools.first { name in
                text.range(of: "\\b\(name)\\b", options: .regularExpression) != nil
            }
        }

        /// A pessoa pediu um plano de verdade (e não só "o que dá para apagar?").
        static func wantsPlan(_ text: String) -> Bool {
            text.range(of: "\\bplano\\b", options: [.regularExpression, .caseInsensitive, .diacriticInsensitive]) != nil
        }

        func run(_ userText: String) async {
            messages.append(["role": "user", "content": userText])
            continuation.yield(.started(sessionID: sessionID, toolsReady: true))
            var usedTools = false
            var coveredMention = false
            var proposedPlan = false
            var nudged = false
            var listed = false

            for step in 0..<config.maxSteps {
                var text = ""
                var calls: [Int: ToolCall] = [:]
                do {
                    // No primeiro passo de cada pergunta o modelo é obrigado a chamar uma ferramenta: modelos pequenos
                    // preferem inventar a resposta (ex.: escrever "{memory}" em vez de consultar o Mac).
                    var forceTool = step == 0
                    attempt: while true {
                        do {
                            for try await delta in stream(requireTool: forceTool) {
                                switch delta {
                                case .text(let piece):
                                    text += piece
                                    continuation.yield(.textDelta(piece))
                                case .toolCall(let index, let id, let name, let arguments):
                                    var call = calls[index] ?? ToolCall()
                                    if let id { call.id = id }
                                    if let name { call.name = name }
                                    call.arguments += arguments
                                    calls[index] = call
                                }
                            }
                            break attempt
                        } catch LocalAIError.http(let status, let message)
                            where forceTool && status == 400 && message.lowercased().contains("tool_choice") {
                            forceTool = false // o servidor não aceita forçar: segue sem isso
                        }
                    }
                } catch is CancellationError {
                    return
                } catch {
                    continuation.yield(.finished(sessionID: sessionID, isError: true, message: Self.explain(error, config: config)))
                    return
                }
                if Task.isCancelled { return }

                let ordered = calls.keys.sorted().compactMap { calls[$0] }.filter { !$0.name.isEmpty }
                if ordered.isEmpty, !usedTools, !coveredMention, let tool = Self.mentionedTool(in: text) {
                    // Troca a resposta inútil pela ferramenta rodando de verdade, e deixa o modelo responder com o resultado.
                    coveredMention = true
                    usedTools = true
                    continuation.yield(.text(""))
                    let id = "auto_\(tool)"
                    messages.append(["role": "assistant", "content": "",
                                     "tool_calls": [["id": id, "type": "function", "function": ["name": tool, "arguments": "{}"]]]])
                    continuation.yield(.toolStarted(name: tool))
                    continuation.yield(.toolUse(name: tool, input: "{}"))
                    messages.append(["role": "tool", "tool_call_id": id,
                                     "content": Self.clip(server.callTool(tool, [:]).text, to: config.maxToolResultCharacters)])
                    continue
                }
                if ordered.isEmpty, usedTools, !proposedPlan, !nudged, Self.wantsPlan(userText) {
                    // Pediu um plano, o modelo olhou a lista e parou: lembra o próximo passo uma vez.
                    nudged = true
                    continuation.yield(.text(""))
                    messages.append(["role": "assistant", "content": text])
                    messages.append(["role": "user", "content": "Agora chame propor_plano com os ids que você acabou de ver."])
                    continue
                }
                if !text.isEmpty { continuation.yield(.text(text)) }
                guard !ordered.isEmpty else {
                    messages.append(["role": "assistant", "content": text])
                    continuation.yield(.finished(sessionID: sessionID, isError: false, message: text))
                    return
                }
                usedTools = true

                var assistant: [String: Any] = ["role": "assistant", "content": text]
                assistant["tool_calls"] = ordered.enumerated().map { index, call in
                    ["id": call.id.isEmpty ? "call_\(index)" : call.id, "type": "function",
                     "function": ["name": call.name, "arguments": call.arguments.isEmpty ? "{}" : call.arguments]]
                }
                messages.append(assistant)

                var rejectedBlindPlan = false
                for (index, call) in ordered.enumerated() {
                    continuation.yield(.toolStarted(name: call.name))
                    let arguments = (try? JSONSerialization.jsonObject(with: Data(call.arguments.utf8))) as? [String: Any] ?? [:]
                    continuation.yield(.toolUse(name: call.name, input: call.arguments.isEmpty ? "{}" : call.arguments))
                    let result = server.callTool(call.name, arguments)
                    messages.append(["role": "tool", "tool_call_id": call.id.isEmpty ? "call_\(index)" : call.id,
                                     "content": Self.clip(result.text, to: config.maxToolResultCharacters)])
                    if call.name.hasPrefix("listar_") || call.name == "detalhes_item" { listed = true }
                    // Só conta o plano aceito: com um plano recusado o lembrete ainda vale.
                    if call.name == MCPServer.proposePlanTool, !result.isError { proposedPlan = true }
                    if call.name == MCPServer.proposePlanTool, result.isError, !listed { rejectedBlindPlan = true }
                }
                if rejectedBlindPlan {
                    // Propôs um plano sem olhar a lista (ids inventados ou vazio): o app consulta por ele e devolve o resultado.
                    listed = true
                    let args: [String: Any] = ["risco": "seguro", "limite": 10]
                    let json = (try? JSONSerialization.data(withJSONObject: args)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
                    continuation.yield(.toolStarted(name: "listar_dev"))
                    continuation.yield(.toolUse(name: "listar_dev", input: json))
                    messages.append(["role": "assistant", "content": "",
                                     "tool_calls": [["id": "auto_listar_dev", "type": "function",
                                                     "function": ["name": "listar_dev", "arguments": json]]]])
                    messages.append(["role": "tool", "tool_call_id": "auto_listar_dev",
                                     "content": Self.clip(server.callTool("listar_dev", args).text, to: config.maxToolResultCharacters)])
                }
            }
            continuation.yield(.finished(sessionID: sessionID, isError: true,
                                         message: String(localized: "A IA local não terminou depois de várias consultas. Tente uma pergunta mais simples.")))
        }

        static func clip(_ text: String, to limit: Int) -> String {
            guard text.count > limit else { return text }
            return String(text.prefix(limit)) + "\n… (resultado cortado; peça menos itens com o parâmetro limite)"
        }

        // MARK: HTTP

        enum Delta {
            case text(String)
            case toolCall(index: Int, id: String?, name: String?, arguments: String)
        }

        /// Histórico dentro do orçamento: o mais antigo sai primeiro, e um par chamada de ferramenta + resultado
        /// nunca é separado.
        func budgeted() -> [[String: Any]] {
            var kept = messages
            func size(_ m: [String: Any]) -> Int {
                (m["content"] as? String)?.count ?? 0 + ((m["tool_calls"] as? [[String: Any]])?.count ?? 0) * 200
            }
            while kept.count > 1, kept.map(size).reduce(0, +) > config.maxHistoryCharacters {
                kept.removeFirst()
                // Não começa por um resultado de ferramenta nem por uma resposta solta.
                while let first = kept.first, (first["role"] as? String) != "user", kept.count > 1 { kept.removeFirst() }
            }
            return kept
        }

        func stream(requireTool: Bool = false) -> AsyncThrowingStream<Delta, Error> {
            var body: [String: Any] = [
                "model": config.model,
                "messages": [["role": "system", "content": LocalPrompt.text]] + budgeted(),
                "tools": MCPServer.openAITools(compact: true),
                "stream": true,
                "temperature": 0,
                // O Ollama usa isto para o tamanho do contexto (o LM Studio ignora).
                "options": ["num_ctx": 8192],
            ]
            body["tool_choice"] = requireTool ? "required" : "auto"
            var draft = URLRequest(url: config.baseURL.appending(path: "v1/chat/completions"))
            draft.httpMethod = "POST"
            draft.setValue("application/json", forHTTPHeaderField: "Content-Type")
            draft.httpBody = try? JSONSerialization.data(withJSONObject: body)
            let request = draft
            let urlSession = config.urlSession

            return AsyncThrowingStream { continuation in
                let task = Task {
                    do {
                        let (bytes, response) = try await urlSession.bytes(for: request)
                        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                            var data = Data()
                            for try await byte in bytes { data.append(byte); if data.count > 4_000 { break } }
                            throw LocalAIError.http(http.statusCode, Self.errorMessage(data))
                        }
                        for try await line in bytes.lines {
                            guard line.hasPrefix("data:") else { continue }
                            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                            if payload == "[DONE]" { break }
                            for delta in Self.parse(payload) { continuation.yield(delta) }
                        }
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }

        static func parse(_ payload: String) -> [Delta] {
            guard let data = payload.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choice = (object["choices"] as? [[String: Any]])?.first,
                  let delta = choice["delta"] as? [String: Any] else { return [] }
            var result: [Delta] = []
            if let text = delta["content"] as? String, !text.isEmpty { result.append(.text(text)) }
            for call in delta["tool_calls"] as? [[String: Any]] ?? [] {
                let function = call["function"] as? [String: Any] ?? [:]
                // Os argumentos chegam como texto JSON (OpenAI) ou já como objeto (alguns servidores).
                let arguments: String
                if let text = function["arguments"] as? String {
                    arguments = text
                } else if let object = function["arguments"],
                          let data = try? JSONSerialization.data(withJSONObject: object) {
                    arguments = String(decoding: data, as: UTF8.self)
                } else {
                    arguments = ""
                }
                result.append(.toolCall(index: call["index"] as? Int ?? 0, id: call["id"] as? String,
                                        name: function["name"] as? String, arguments: arguments))
            }
            return result
        }

        static func errorMessage(_ data: Data) -> String {
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return String(decoding: data, as: UTF8.self)
            }
            if let error = object["error"] as? [String: Any], let message = error["message"] as? String { return message }
            return object["error"] as? String ?? String(decoding: data, as: UTF8.self)
        }

        static func explain(_ error: Error, config: Configuration) -> String {
            if let local = error as? LocalAIError { return local.message(config: config) }
            if let url = error as? URLError {
                switch url.code {
                case .cannotConnectToHost, .networkConnectionLost, .cannotFindHost:
                    return String(localized: "Não consegui falar com \(config.label) em \(config.baseURL.host ?? "localhost"):\(config.baseURL.port ?? 0). Abra o app e tente de novo.")
                case .timedOut:
                    return String(localized: "\(config.label) demorou demais para responder. O modelo pode ser pesado demais para este Mac.")
                default: break
                }
            }
            return error.localizedDescription
        }
    }
}

enum LocalAIError: Error {
    case http(Int, String)

    func message(config: LocalSession.Configuration) -> String {
        switch self {
        case .http(let status, let text):
            let lower = text.lowercased()
            if lower.contains("not found") || lower.contains("not_found") {
                return String(localized: "O modelo \(config.model) não está instalado em \(config.label). Baixe com `ollama pull \(config.model)` ou escolha outro.")
            }
            if lower.contains("does not support tools") || lower.contains("tool") && lower.contains("support") {
                return String(localized: "O modelo \(config.model) não sabe usar ferramentas, então não consegue consultar o Borracha. Escolha um modelo com suporte a ferramentas (por exemplo qwen2.5 ou llama3.1).")
            }
            return String(localized: "\(config.label) respondeu com erro \(status): \(text)")
        }
    }
}
