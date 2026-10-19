import Foundation
import Testing
@testable import BorrachaCore

/// Servidor de mentira: responde pelas regras que o teste definir, sem abrir porta nenhuma.
final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    struct Reply {
        var status = 200
        var chunks: [String] = []
        var error: URLError?
    }

    nonisolated(unsafe) static var handler: (@Sendable (URLRequest) -> Reply)?
    nonisolated(unsafe) static var requests: [URLRequest] = []
    nonisolated(unsafe) static var bodies: [Data] = []

    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: config)
    }

    static func reset(_ handler: @escaping @Sendable (URLRequest) -> Reply) {
        self.handler = handler
        requests = []
        bodies = []
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: buffer.count)
                if read <= 0 { break }
                body.append(buffer, count: read)
            }
            stream.close()
        }
        Self.requests.append(request)
        Self.bodies.append(body)
        let reply = Self.handler?(request) ?? Reply(status: 404)
        if let error = reply.error {
            client?.urlProtocol(self, didFailWithError: error)
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        for chunk in reply.chunks { client?.urlProtocol(self, didLoad: Data(chunk.utf8)) }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// Uma linha de SSE no formato da API da OpenAI.
private func sse(_ object: [String: Any]) -> String {
    let data = try! JSONSerialization.data(withJSONObject: object)
    return "data: \(String(decoding: data, as: UTF8.self))\n\n"
}

private func delta(content: String? = nil, toolCalls: [[String: Any]]? = nil) -> String {
    var d: [String: Any] = [:]
    if let content { d["content"] = content }
    if let toolCalls { d["tool_calls"] = toolCalls }
    return sse(["choices": [["index": 0, "delta": d]]])
}

private func toolCall(_ name: String, arguments: String, id: String = "call_1", index: Int = 0) -> [String: Any] {
    ["index": index, "id": id, "type": "function", "function": ["name": name, "arguments": arguments]]
}

private func collect(_ session: LocalSession, until limit: Int = 40) async -> [ChatEvent] {
    var iterator = session.events.makeAsyncIterator()
    var events: [ChatEvent] = []
    while events.count < limit, let event = await iterator.next() {
        events.append(event)
        if case .finished = event { break }
    }
    return events
}

/// Os dois grupos usam o mesmo servidor de mentira: precisam rodar um de cada vez.
@Suite(.serialized) enum LocalAINetwork {}

extension LocalAINetwork {
@Suite struct Detector {
    @Test func readsModelsFromOllamaAndLMStudio() async {
        StubURLProtocol.reset { request in
            switch request.url?.path {
            case "/api/tags":
                return .init(chunks: [#"{"models":[{"name":"qwen2.5:3b","size":1900000000},{"name":"llama3.2:3b","size":2000000000}]}"#])
            case "/v1/models":
                return .init(chunks: [#"{"data":[{"id":"gemma-3-4b"},{"id":"text-embedding-nomic-embed-text-v1.5"}]}"#])
            default: return .init(status: 404)
            }
        }
        let all = await LocalAIDetector.detect(session: StubURLProtocol.session())
        let ollama = try! #require(all.first { $0.runtime == .ollama })
        #expect(ollama.isReady && ollama.models.map(\.name) == ["qwen2.5:3b", "llama3.2:3b"])
        #expect(ollama.models.first?.bytes == 1_900_000_000)
        #expect(ollama.providers == [.ollama(model: "qwen2.5:3b"), .ollama(model: "llama3.2:3b")])

        let lm = try! #require(all.first { $0.runtime == .lmStudio })
        #expect(lm.isReady && lm.models.map(\.name) == ["gemma-3-4b"], "modelo de embeddings não serve para conversar")
        #expect(all.contains { $0.runtime == .appleIntelligence })
    }

    @Test func explainsWhatToDoWhenThingsAreMissing() async {
        // Ollama no ar, sem modelos; LM Studio fora do ar.
        StubURLProtocol.reset { request in
            request.url?.path == "/api/tags" ? .init(chunks: [#"{"models":[]}"#]) : .init(error: URLError(.cannotConnectToHost))
        }
        let all = await LocalAIDetector.detect(session: StubURLProtocol.session())
        let ollama = all.first { $0.runtime == .ollama }
        #expect(ollama?.state == .noModels("O Ollama está rodando, mas sem modelo. Baixe um: `ollama pull qwen2.5:3b`."))
        #expect(ollama?.providers.isEmpty == true)

        let lm = all.first { $0.runtime == .lmStudio }
        switch lm?.state {
        case .notRunning?, .notInstalled?: #expect(lm?.hint?.contains("LM Studio") == true)
        default: Issue.record("esperava notRunning ou notInstalled, veio \(String(describing: lm?.state))")
        }
        #expect(lm?.isReady == false)
    }
}

@Suite struct Session {
    func configuration(_ sb: Sandbox, model: String = "qwen2.5:3b") throws -> LocalSession.Configuration {
        let state = sb.home.appending(path: "state.json")
        try MCPServerTests.sample.write(to: state)
        return .init(baseURL: LocalAIDetector.ollamaURL, model: model, label: "Ollama", snapshotURL: state,
                     urlSession: StubURLProtocol.session())
    }

    @Test func runsTheToolsInsideTheAppAndAnswersFromTheirResult() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        // 1ª chamada: o modelo pede o resumo. 2ª: responde com o que a ferramenta devolveu.
        StubURLProtocol.reset { request in
            let isSecond = StubURLProtocol.requests.count >= 2
            if !isSecond {
                return .init(chunks: [delta(content: "Vou olhar. "), delta(toolCalls: [toolCall("resumo", arguments: "{}")]),
                                      "data: [DONE]\n\n"])
            }
            return .init(chunks: [delta(content: "Dá para liberar "), delta(content: "5 GB com segurança."), "data: [DONE]\n\n"])
        }
        let session = LocalSession(try configuration(sb))
        try session.send("O que dá para apagar?")
        let events = await collect(session)

        #expect(events.first == .started(sessionID: events.first.flatMap { if case .started(let id, _) = $0 { id } else { nil } } ?? "", toolsReady: true))
        #expect(events.contains(.toolStarted(name: "resumo")))
        #expect(events.contains(.toolUse(name: "resumo", input: "{}")))
        #expect(events.contains(.textDelta("Dá para liberar ")))
        if case .finished(_, let isError, let message)? = events.last {
            #expect(!isError && message == "Dá para liberar 5 GB com segurança.")
        } else {
            Issue.record("a conversa deveria terminar com .finished: \(events)")
        }

        // A 1ª requisição leva o prompt curto, o modelo certo e as ferramentas do Borracha.
        let first = try #require(try JSONSerialization.jsonObject(with: StubURLProtocol.bodies[0]) as? [String: Any])
        #expect(first["model"] as? String == "qwen2.5:3b" && first["stream"] as? Bool == true)
        let messages = try #require(first["messages"] as? [[String: Any]])
        #expect(messages.first?["role"] as? String == "system")
        #expect((messages.first?["content"] as? String)?.contains("nunca invente") == true)
        let tools = (first["tools"] as? [[String: Any]])?.compactMap { ($0["function"] as? [String: Any])?["name"] as? String }
        #expect(tools?.contains("propor_plano") == true && tools?.contains("estado_do_mac") == true)
        #expect(StubURLProtocol.requests[0].url?.path == "/v1/chat/completions")

        // A 2ª leva o resultado REAL da ferramenta (lido do snapshot), ligado pelo id da chamada.
        let second = try #require(try JSONSerialization.jsonObject(with: StubURLProtocol.bodies[1]) as? [String: Any])
        let history = try #require(second["messages"] as? [[String: Any]])
        let tool = try #require(history.first { $0["role"] as? String == "tool" })
        #expect(tool["tool_call_id"] as? String == "call_1")
        #expect((tool["content"] as? String)?.contains("seguroBytes") == true)
        let assistant = try #require(history.first { $0["tool_calls"] != nil })
        #expect(((assistant["tool_calls"] as? [[String: Any]])?.first?["function"] as? [String: Any])?["name"] as? String == "resumo")
    }

    @Test func proposedPlansReachTheApp() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let plan = #"{"titulo":"Limpar","itens":[{"id":"wt:/a","motivo":"mergeado"}]}"#
        StubURLProtocol.reset { _ in
            StubURLProtocol.requests.count >= 2
                ? .init(chunks: [delta(content: "Montei o plano."), "data: [DONE]\n\n"])
                : .init(chunks: [delta(toolCalls: [toolCall("propor_plano", arguments: plan)]), "data: [DONE]\n\n"])
        }
        let session = LocalSession(try configuration(sb))
        try session.send("limpa pra mim")
        let events = await collect(session)
        #expect(events.contains(.toolUse(name: "propor_plano", input: plan)))
        let body = try #require(try JSONSerialization.jsonObject(with: StubURLProtocol.bodies[1]) as? [String: Any])
        let toolMessage = (body["messages"] as? [[String: Any]])?.first { $0["role"] as? String == "tool" }
        #expect((toolMessage?["content"] as? String)?.contains("Nada foi executado") == true, "a IA local também não executa nada")
    }

    @Test func splitToolCallArgumentsAreAssembled() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        StubURLProtocol.reset { _ in
            StubURLProtocol.requests.count >= 2
                ? .init(chunks: [delta(content: "ok"), "data: [DONE]\n\n"])
                : .init(chunks: [delta(toolCalls: [toolCall("listar_dev", arguments: #"{"ris"#)]),
                                 delta(toolCalls: [["index": 0, "function": ["arguments": #"co":"seguro"}"#]]]),
                                 "data: [DONE]\n\n"])
        }
        let session = LocalSession(try configuration(sb))
        try session.send("x")
        let events = await collect(session)
        #expect(events.contains(.toolUse(name: "listar_dev", input: #"{"risco":"seguro"}"#)))
        let second = try #require(try JSONSerialization.jsonObject(with: StubURLProtocol.bodies[1]) as? [String: Any])
        let result = (second["messages"] as? [[String: Any]])?.first { $0["role"] as? String == "tool" }?["content"] as? String
        #expect(result?.contains("wt:/a") == true && result?.contains("wt:/b") == false, "o filtro risco=seguro foi aplicado")
    }

    @Test func reportsAServerThatIsDownAndAMissingModel() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        StubURLProtocol.reset { _ in .init(error: URLError(.cannotConnectToHost)) }
        let down = LocalSession(try configuration(sb))
        try down.send("oi")
        if case .finished(_, true, let message)? = await collect(down).last {
            #expect(message?.contains("Não consegui falar com Ollama") == true)
        } else { Issue.record("deveria terminar com erro") }

        StubURLProtocol.reset { _ in .init(status: 404, chunks: [#"{"error":"model 'fantasma:1b' not found"}"#]) }
        let missing = LocalSession(try configuration(sb, model: "fantasma:1b"))
        try missing.send("oi")
        if case .finished(_, true, let message)? = await collect(missing).last {
            #expect(message?.contains("ollama pull fantasma:1b") == true)
        } else { Issue.record("deveria terminar com erro") }

        StubURLProtocol.reset { _ in .init(status: 400, chunks: [#"{"error":"registry.ollama.ai/library/gemma:2b does not support tools"}"#]) }
        let noTools = LocalSession(try configuration(sb, model: "gemma:2b"))
        try noTools.send("oi")
        if case .finished(_, true, let message)? = await collect(noTools).last {
            #expect(message?.contains("não sabe usar ferramentas") == true)
        } else { Issue.record("deveria terminar com erro") }
    }

    @Test func givesUpAfterTooManyToolRounds() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        StubURLProtocol.reset { _ in .init(chunks: [delta(toolCalls: [toolCall("resumo", arguments: "{}")]), "data: [DONE]\n\n"]) }
        var config = try configuration(sb)
        config.maxSteps = 3
        let session = LocalSession(config)
        try session.send("x")
        if case .finished(_, true, let message)? = await collect(session, until: 100).last {
            #expect(message?.contains("não terminou") == true)
        } else { Issue.record("deveria desistir com erro") }
        #expect(StubURLProtocol.requests.count == 3)
    }
}

}

@Suite struct AIProviderTests {
    @Test func idsRoundTripEvenWithColonsInTheModelName() throws {
        for provider in [AIProvider.claude(model: "sonnet"), .ollama(model: "qwen2.5:3b"), .lmStudio(model: "gemma-3-4b"), .appleIntelligence] {
            #expect(AIProvider(id: provider.id) == provider)
        }
        #expect(AIProvider(id: "ollama:qwen2.5:3b") == .ollama(model: "qwen2.5:3b"))
        #expect(AIProvider(id: "desconhecido:x") == nil && AIProvider(id: "ollama:") == nil)
    }

    @Test func tiersDecideWhatTheAICanSee() {
        #expect(AIProvider.claude(model: "opus").tier == .cloud)
        #expect(AIProvider.ollama(model: "x").tier == .local && AIProvider.appleIntelligence.tier == .local)
        #expect(AITier.local.allowsContentExcerpts)
        #expect(!AITier.cloud.allowsContentExcerpts && !AITier.none.allowsContentExcerpts)
    }

    @Test func compactToolsStayShortForSmallModels() {
        let full = MCPServer.openAITools(compact: false)
        let compact = MCPServer.openAITools(compact: true)
        #expect(full.count == compact.count && compact.count >= 9)
        func length(_ tools: [[String: Any]]) -> Int {
            tools.compactMap { ($0["function"] as? [String: Any])?["description"] as? String }.reduce(0) { $0 + $1.count }
        }
        #expect(length(compact) < length(full))
        let plan = compact.first { ($0["function"] as? [String: Any])?["name"] as? String == "propor_plano" }
        #expect(((plan?["function"] as? [String: Any])?["parameters"] as? [String: Any])?["required"] != nil)
    }

    @Test func localPromptKeepsTheSafetyRulesAndStaysSmall() {
        let prompt = LocalPrompt.text
        for needle in ["nunca invente", "propor_plano", "Nunca inclua itens de risco", "não têm desfazer"] {
            #expect(prompt.contains(needle))
        }
        #expect(prompt.count < ClaudeCLI.systemPrompt.count / 2, "modelos locais têm contexto curto")
    }
}
