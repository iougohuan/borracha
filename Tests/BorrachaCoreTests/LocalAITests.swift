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

    @Test func runsAToolTheSmallModelOnlyMentioned() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        // 1ª: o modelo escreve "use o comando estado_do_mac" sem chamar. 2ª: já com o resultado, responde de verdade.
        StubURLProtocol.reset { _ in
            StubURLProtocol.requests.count >= 2
                ? .init(chunks: [delta(content: "O disco tem pouco espaço livre."), "data: [DONE]\n\n"])
                : .init(chunks: [delta(content: "Use o comando estado_do_mac para ver."), "data: [DONE]\n\n"])
        }
        var snapshot = MCPServerTests.sample
        snapshot.mac = AssistantSnapshot.MacEntry(
            modelo: "Mac", disk: DiskStats(total: 494_000_000_000, available: 41_000_000_000, availableWithPurgeable: 44_000_000_000),
            memory: nil, cpu: nil, cores: 12, battery: nil, icloud: nil, topApps: [])
        var config = try configuration(sb)
        try snapshot.write(to: config.snapshotURL)
        config.maxSteps = 4
        let session = LocalSession(config)
        try session.send("Quanto espaço eu tenho?")
        let events = await collect(session)

        #expect(events.contains(.text("")), "a resposta inútil sai da tela")
        #expect(events.contains(.toolStarted(name: "estado_do_mac")) && events.contains(.toolUse(name: "estado_do_mac", input: "{}")))
        if case .finished(_, let isError, let message)? = events.last {
            #expect(!isError && message == "O disco tem pouco espaço livre.")
        } else { Issue.record("deveria terminar com a resposta final: \(events)") }
        #expect(StubURLProtocol.requests.count == 2)
        let second = try #require(try JSONSerialization.jsonObject(with: StubURLProtocol.bodies[1]) as? [String: Any])
        let toolResult = (second["messages"] as? [[String: Any]])?.first { $0["role"] as? String == "tool" }?["content"] as? String
        #expect(toolResult?.contains("41") == true && toolResult?.contains("GB") == true, "o modelo recebeu o dado real do Mac")
    }

    @Test func nudgesTheModelToProposeThePlanItWasAskedFor() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let plan = #"{"titulo":"Limpar","itens":[{"id":"wt:/a"}]}"#
        // 1ª: lista. 2ª: para com texto (o erro dos modelos pequenos). 3ª, depois do lembrete: propõe. 4ª: fecha.
        StubURLProtocol.reset { _ in
            switch StubURLProtocol.requests.count {
            case 1: return .init(chunks: [delta(toolCalls: [toolCall("listar_dev", arguments: "{}")]), "data: [DONE]\n\n"])
            case 2: return .init(chunks: [delta(content: "Achei um worktree seguro."), "data: [DONE]\n\n"])
            case 3: return .init(chunks: [delta(toolCalls: [toolCall("propor_plano", arguments: plan, id: "call_2")]), "data: [DONE]\n\n"])
            default: return .init(chunks: [delta(content: "Plano pronto."), "data: [DONE]\n\n"])
            }
        }
        var config = try configuration(sb)
        config.maxSteps = 6
        let session = LocalSession(config)
        try session.send("Monte um plano de limpeza.")
        let events = await collect(session)
        #expect(events.contains(.toolUse(name: "propor_plano", input: plan)))
        #expect(!events.contains(.text("Achei um worktree seguro.")), "o texto que travou o fluxo não vai para a tela")
        let third = try #require(try JSONSerialization.jsonObject(with: StubURLProtocol.bodies[2]) as? [String: Any])
        let last = (third["messages"] as? [[String: Any]])?.last
        #expect(last?["role"] as? String == "user" && (last?["content"] as? String)?.contains("propor_plano") == true)
    }

    @Test func looksUpTheListForAModelThatProposedABlindPlan() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let invented = #"{"titulo":"Limpar","itens":[{"id":"projeto1"},{"id":"projeto2"}]}"#
        let real = #"{"titulo":"Limpar","itens":[{"id":"wt:/a"}]}"#
        // 1ª: plano com ids inventados, sem listar. 2ª: já com a lista que o app buscou, propõe o certo. 3ª: fecha.
        StubURLProtocol.reset { _ in
            switch StubURLProtocol.requests.count {
            case 1: return .init(chunks: [delta(toolCalls: [toolCall("propor_plano", arguments: invented)]), "data: [DONE]\n\n"])
            case 2: return .init(chunks: [delta(toolCalls: [toolCall("propor_plano", arguments: real, id: "call_2")]), "data: [DONE]\n\n"])
            default: return .init(chunks: [delta(content: "Pronto."), "data: [DONE]\n\n"])
            }
        }
        var config = try configuration(sb)
        config.maxSteps = 5
        let session = LocalSession(config)
        try session.send("Monte um plano seguro.")
        let events = await collect(session)

        // O app listou por conta própria depois da recusa, e o modelo recebeu a lista real.
        #expect(events.contains { if case .toolUse(let name, _) = $0 { name == "listar_dev" } else { false } })
        let second = try #require(try JSONSerialization.jsonObject(with: StubURLProtocol.bodies[1]) as? [String: Any])
        let tools = (second["messages"] as? [[String: Any]])?.filter { $0["role"] as? String == "tool" }.compactMap { $0["content"] as? String } ?? []
        #expect(tools.count == 2)
        #expect(tools[0].contains("RECUSADO") && tools[0].contains("projeto1"))
        #expect(tools[1].contains("wt:/a") && !tools[1].contains("wt:/b"), "a lista oferecida é só de itens seguros")
        #expect(events.contains(.toolUse(name: "propor_plano", input: real)))
        if case .finished(_, let isError, _)? = events.last { #expect(!isError) } else { Issue.record("deveria terminar") }
    }

    @Test func nudgesAgainWhenTheModelGivesUpAfterARejectedPlan() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let invented = #"{"titulo":"Limpar","itens":[{"id":"projeto1"}]}"#
        let real = #"{"titulo":"Limpar","itens":[{"id":"wt:/a"}]}"#
        // 1ª: plano inventado (recusado; o app lista). 2ª: o modelo desiste com texto. 3ª: depois do lembrete, acerta.
        StubURLProtocol.reset { _ in
            switch StubURLProtocol.requests.count {
            case 1: return .init(chunks: [delta(toolCalls: [toolCall("propor_plano", arguments: invented)]), "data: [DONE]\n\n"])
            case 2: return .init(chunks: [delta(content: "Não há projetos seguros."), "data: [DONE]\n\n"])
            case 3: return .init(chunks: [delta(toolCalls: [toolCall("propor_plano", arguments: real, id: "call_3")]), "data: [DONE]\n\n"])
            default: return .init(chunks: [delta(content: "Plano pronto."), "data: [DONE]\n\n"])
            }
        }
        var config = try configuration(sb)
        config.maxSteps = 6
        let session = LocalSession(config)
        try session.send("Monte um plano seguro.")
        let events = await collect(session)
        #expect(events.contains(.toolUse(name: "propor_plano", input: real)))
        #expect(!events.contains(.text("Não há projetos seguros.")), "a desistência não vai para a tela")
        if case .finished(_, let isError, let message)? = events.last { #expect(!isError && message == "Plano pronto.") }
        else { Issue.record("deveria terminar") }
    }

    @Test func forcesAToolOnTheFirstStepAndFallsBackWhenTheServerRefuses() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        StubURLProtocol.reset { _ in
            switch StubURLProtocol.requests.count {
            case 1: return .init(status: 400, chunks: [#"{"error":"tool_choice is not supported"}"#]) // servidor que não deixa forçar
            case 2: return .init(chunks: [delta(toolCalls: [toolCall("resumo", arguments: "{}")]), "data: [DONE]\n\n"])
            default: return .init(chunks: [delta(content: "ok"), "data: [DONE]\n\n"])
            }
        }
        let session = LocalSession(try configuration(sb))
        try session.send("oi")
        _ = await collect(session)
        func choice(_ i: Int) -> String? {
            ((try? JSONSerialization.jsonObject(with: StubURLProtocol.bodies[i])) as? [String: Any])?["tool_choice"] as? String
        }
        #expect(choice(0) == "required", "primeiro passo obriga a chamar ferramenta")
        #expect(choice(1) == "auto", "se o servidor recusa, repete sem forçar")
        #expect(choice(2) == "auto", "depois do primeiro passo o modelo escolhe")
    }

    @Test func doesNotNudgeWhenThePersonOnlyAsked() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        StubURLProtocol.reset { _ in
            StubURLProtocol.requests.count == 1
                ? .init(chunks: [delta(toolCalls: [toolCall("listar_dev", arguments: "{}")]), "data: [DONE]\n\n"])
                : .init(chunks: [delta(content: "Dá para apagar o worktree app · feat."), "data: [DONE]\n\n"])
        }
        let session = LocalSession(try configuration(sb))
        try session.send("O que dá para apagar?")
        let events = await collect(session)
        #expect(!events.contains { if case .toolUse(let name, _) = $0 { name == "propor_plano" } else { false } })
        #expect(StubURLProtocol.requests.count == 2, "sem a palavra plano, ninguém força uma proposta")
    }

    @Test func doesNotAutoRunToolsThatNeedArguments() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        // Mencionar detalhes_item ou propor_plano não dispara nada: precisam de argumentos que só o modelo sabe.
        StubURLProtocol.reset { _ in .init(chunks: [delta(content: "Chame detalhes_item e propor_plano."), "data: [DONE]\n\n"]) }
        let session = LocalSession(try configuration(sb))
        try session.send("x")
        let events = await collect(session)
        #expect(!events.contains { if case .toolUse = $0 { true } else { false } })
        #expect(StubURLProtocol.requests.count == 1)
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

/// Conversa de verdade com um modelo local no Ollama (precisa do servidor de pé e do modelo baixado):
/// swift build && BORRACHA_REAL_OLLAMA=qwen2.5:3b swift test --filter RealOllama
@Suite(.enabled(if: ProcessInfo.processInfo.environment["BORRACHA_REAL_OLLAMA"] != nil), .serialized)
struct RealOllama {
    var model: String { ProcessInfo.processInfo.environment["BORRACHA_REAL_OLLAMA"] ?? "qwen2.5:3b" }

    func ask(_ question: String, snapshot: AssistantSnapshot) async throws -> (answer: String, tools: [String], seconds: Double) {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let state = sb.home.appending(path: "state.json")
        try snapshot.write(to: state)
        let session = LocalSession(.init(baseURL: LocalAIDetector.ollamaURL, model: model, label: "Ollama", snapshotURL: state))
        defer { session.stop() }
        var iterator = session.events.makeAsyncIterator()
        let start = Date()
        try session.send(question)
        var answer = "", tools: [String] = []
        while let event = await iterator.next() {
            if case .toolUse(let name, let input) = event { tools.append(name); print("  ferramenta:", name, input) }
            if case .finished(_, let isError, let text) = event { answer = text ?? ""; if isError { print("  ERRO:", answer) }; break }
        }
        let seconds = Date().timeIntervalSince(start)
        print("PERGUNTA:", question, "\nFERRAMENTAS:", tools, String(format: "· %.1f s", seconds), "\nRESPOSTA:", answer, "\n")
        return (answer, tools, seconds)
    }

    @Test func answersFromTheToolsWithoutInventing() async throws {
        let detected = await LocalAIDetector.detect()
        let ollama = try #require(detected.first { $0.runtime == .ollama })
        #expect(ollama.models.contains { $0.name == model }, "o modelo \(model) não está instalado: \(ollama.state)")

        var snapshot = MCPServerTests.sample
        snapshot.mac = AssistantSnapshot.MacEntry(
            modelo: "Apple M4 Pro · 24 GB",
            disk: DiskStats(total: 494_000_000_000, available: 41_000_000_000, availableWithPurgeable: 44_000_000_000),
            memory: MemoryStats(total: 25_770_000_000, app: 6_940_000_000, wired: 5_160_000_000, compressed: 9_240_000_000,
                                cached: 3_520_000_000, free: 307_000_000, swapUsed: 19_310_000_000, swapTotal: 20_400_000_000,
                                pressure: .warning),
            cpu: 0.46, cores: 12, battery: nil, icloud: nil,
            topApps: [AppMemory(name: "Arc", bytes: 3_190_000_000, processes: 46)])

        // 1. Pergunta de dados: precisa chamar uma ferramenta e usar os números dela.
        let mac = try await ask("Meu Mac está lento. Por quê? Seja curto.", snapshot: snapshot)
        #expect(mac.tools.contains("estado_do_mac"), "chamou \(mac.tools)")
        let lower = mac.answer.lowercased()
        #expect(lower.contains("swap") || lower.contains("memória"))
        #expect(!mac.answer.isEmpty)

        // 2. Hábito que não existe: tem que admitir, e não inventar.
        let habit = try await ask("Onde eu costumo guardar meus PDFs?", snapshot: snapshot)
        #expect(habit.tools.contains("memoria"), "chamou \(habit.tools)")
        #expect(!habit.answer.contains("Financeiro") && !habit.answer.contains("Documents/"), "inventou um hábito: \(habit.answer)")
    }

    @Test func proposesAPlanWithoutTheCareItem() async throws {
        let detected = await LocalAIDetector.detect()
        let ollama = try #require(detected.first { $0.runtime == .ollama })
        #expect(ollama.models.contains { $0.name == model })
        var calls: [(String, String)] = []
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let state = sb.home.appending(path: "state.json")
        try MCPServerTests.sample.write(to: state)
        let session = LocalSession(.init(baseURL: LocalAIDetector.ollamaURL, model: model, label: "Ollama", snapshotURL: state))
        defer { session.stop() }
        var iterator = session.events.makeAsyncIterator()
        try session.send("Monte um plano para limpar só o que é seguro nos meus projetos.")
        var final = ""
        while let event = await iterator.next() {
            if case .toolUse(let name, let input) = event { calls.append((name, input)) }
            if case .finished(_, _, let text) = event { final = text ?? ""; break }
        }
        print("CHAMADAS:", calls, "\nTEXTO FINAL:", final)
        let plans = calls.filter { $0.0 == "propor_plano" }
        #expect(!plans.isEmpty, "o modelo deveria propor um plano: \(calls.map(\.0))")
        // Vale o último plano (o servidor recusa os inventados e o modelo tem chance de corrigir).
        let last = try #require(plans.last)
        let ids = ((try? JSONSerialization.jsonObject(with: Data(last.1.utf8))) as? [String: Any])
            .flatMap { $0["itens"] as? [[String: Any]] }?.compactMap { $0["id"] as? String } ?? []
        #expect(!ids.isEmpty && ids.allSatisfy { $0 == "wt:/a" }, "o plano final só pode ter ids reais e seguros: \(ids)")
    }
}

/// swift build && BORRACHA_REAL_APPLE=1 swift test --filter RealApple
@Suite(.enabled(if: ProcessInfo.processInfo.environment["BORRACHA_REAL_APPLE"] != nil), .serialized)
struct RealApple {
    @Test func answersFromTheTools() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let state = sb.home.appending(path: "state.json")
        try MCPServerTests.sample.write(to: state)
        let session = try #require(AppleIntelligence.makeSession(snapshotURL: state), "Apple Intelligence indisponível")
        defer { session.stop() }
        var iterator = session.events.makeAsyncIterator()
        try session.send("Quais itens do modo dev são seguros para limpar? Responda em português.")
        var answer = "", tools: [String] = []
        while let event = await iterator.next() {
            if case .toolUse(let name, let input) = event { tools.append(name + " " + input) }
            if case .finished(_, let isError, let text) = event { answer = text ?? ""; if isError { print("  ERRO:", answer) }; break }
        }
        print("FERRAMENTAS:", tools, "\nRESPOSTA:", answer)
        #expect(!answer.isEmpty)
    }
}
