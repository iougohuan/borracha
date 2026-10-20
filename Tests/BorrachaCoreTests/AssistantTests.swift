import Foundation
import Testing
@testable import BorrachaCore

private func object(_ line: String?) -> [String: Any] {
    guard let line, let data = line.data(using: .utf8) else { return [:] }
    return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
}

private func toolText(_ response: [String: Any]) -> String {
    let result = response["result"] as? [String: Any]
    let content = result?["content"] as? [[String: Any]]
    return content?.first?["text"] as? String ?? ""
}

@Suite struct MCPServerTests {
    func server(with snapshot: AssistantSnapshot?) throws -> (MCPServer, Sandbox) {
        let sb = try Sandbox()
        let url = sb.home.appending(path: "state.json")
        try snapshot?.write(to: url)
        return (MCPServer(snapshotURL: url), sb)
    }

    static let sample = AssistantSnapshot(
        acessoTotalAoDisco: true, diasParaParado: 90,
        dev: [
            .init(id: "wt:/a", categoria: "Git worktrees", titulo: "app · feat", detalhe: "~/app-feat",
                  bytes: 5_000_000_000, memoriaBytes: nil, risco: "seguro", motivo: "Mergeado",
                  acao: "remover worktree", reversivel: true),
            .init(id: "wt:/b", categoria: "Git worktrees", titulo: "app · wip", detalhe: "~/app-wip",
                  bytes: 1_000_000_000, memoriaBytes: nil, risco: "cuidado", motivo: "Alterações",
                  acao: "nenhuma", reversivel: false),
        ]
    )

    @Test func handshakeAndToolList() throws {
        let (server, sb) = try server(with: nil); defer { sb.cleanUp() }
        let initResponse = object(server.handle(line: #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#))
        let result = initResponse["result"] as? [String: Any]
        #expect(result?["protocolVersion"] as? String == "2025-06-18")
        #expect((result?["serverInfo"] as? [String: Any])?["name"] as? String == "borracha")
        #expect(server.handle(line: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)

        let list = object(server.handle(line: #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#))
        let names = ((list["result"] as? [String: Any])?["tools"] as? [[String: Any]])?.compactMap { $0["name"] as? String }
        #expect(names == ["resumo", "listar_dev", "listar_arquivos_parados", "buscar_arquivos", "listar_duplicatas", "listar_instaladores",
                        "listar_prints", "detalhes_item", "estado_do_mac", "memoria", "listar_historico", "propor_plano"])

        let unknown = object(server.handle(line: #"{"jsonrpc":"2.0","id":3,"method":"resources/list"}"#))
        #expect((unknown["error"] as? [String: Any])?["code"] as? Int == -32601)
    }

    @Test func toolsReadTheSnapshot() throws {
        let (server, sb) = try server(with: Self.sample); defer { sb.cleanUp() }
        let summary = toolText(object(server.handle(line:
            #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"resumo","arguments":{}}}"#)))
        #expect(summary.contains("\"seguroBytes\":5000000000"))
        #expect(summary.contains("\"cuidadoBytes\":1000000000"))

        let safeOnly = toolText(object(server.handle(line:
            #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"listar_dev","arguments":{"risco":"seguro"}}}"#)))
        #expect(safeOnly.contains("wt:/a") && !safeOnly.contains("wt:/b"))

        let plan = toolText(object(server.handle(line:
            #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"propor_plano","arguments":{"titulo":"x","itens":[{"id":"wt:/a"}]}}}"#)))
        #expect(plan.contains("Nada foi executado"))
    }

    @Test func detailsExplainWhatTheActionDoes() throws {
        var snapshot = Self.sample
        snapshot.dev[0] = .init(id: "wt:/a", categoria: "Git worktrees", titulo: "app · feat", detalhe: "~/app-feat",
                                bytes: 5_000_000_000, memoriaBytes: nil, risco: "seguro", motivo: "Mergeado",
                                acao: "remover worktree", reversivel: true,
                                oQueAcontece: AssistantSnapshot.explain(.removeWorktree(
                                    repo: URL(filePath: "/r"), path: URL(filePath: "/a"), ref: "feat", isBranch: true)))
        snapshot.historico = [.init(quando: .now, tipo: "worktree", descricao: "git worktree remove · feat · guardou .env",
                                    bytes: 1, podeDesfazer: true, desfeito: false,
                                    observacao: "Os arquivos fora do git foram guardados e voltam no desfazer.")]
        let (server, sb) = try server(with: snapshot); defer { sb.cleanUp() }

        let details = toolText(object(server.handle(line:
            #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"detalhes_item","arguments":{"id":"wt:/a"}}}"#)))
        #expect(details.contains("git worktree remove") && details.contains(".env") && details.contains("Desfazer pelo Histórico"))

        let missing = object(server.handle(line:
            #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"detalhes_item","arguments":{"id":"nada"}}}"#))
        #expect((missing["result"] as? [String: Any])?["isError"] as? Bool == true)

        let history = toolText(object(server.handle(line:
            #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"listar_historico","arguments":{}}}"#)))
        #expect(history.contains("guardou .env") && history.contains("\"podeDesfazer\":true"))
    }

    @Test func systemPromptTeachesTheApp() {
        let prompt = ClaudeCLI.systemPrompt
        for needle in ["Lixo", "Histórico", "git worktree remove", ".env", "NÃO têm Desfazer", "detalhes_item", "listar_historico",
                       "fuso do Mac", "nunca em UTC", "chame memoria"] {
            #expect(prompt.contains(needle), "o prompt deveria mencionar \(needle)")
        }
    }

    @Test func datesAreLocalWithOffsetNotUTC() throws {
        // 18:53 UTC é 15:53 em Brasília; a IA não pode ver "18:53" como hora local.
        let date = try #require(ISO8601DateFormatter().date(from: "2026-10-19T18:53:00Z"))
        let brasilia = try #require(TimeZone(identifier: "America/Sao_Paulo"))
        #expect(AssistantSnapshot.localISO(date, timeZone: brasilia) == "2026-10-19T15:53:00-03:00")
        #expect(AssistantSnapshot.localISO(date, timeZone: TimeZone(identifier: "UTC")!).hasSuffix("Z"))

        // Ida e volta: o decoder entende o deslocamento e volta ao mesmo instante.
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let url = sb.home.appending(path: "state.json")
        var snapshot = Self.sample
        snapshot.geradoEm = date
        try snapshot.write(to: url)
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(!text.contains("18:53:00Z"))
        #expect(try AssistantSnapshot.read(from: url).geradoEm == date)

        // O resumo das ferramentas traz o "agora" e o fuso.
        let server = MCPServer(snapshotURL: url)
        let summary = toolText(object(server.handle(line:
            #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"resumo","arguments":{}}}"#)))
        let parsed = object(summary)
        #expect(parsed["fusoHorario"] as? String == TimeZone.current.identifier)
        let now = try #require(parsed["agora"] as? String)
        #expect(now.hasSuffix("Z") || now.range(of: #"[+-]\d{2}:\d{2}$"#, options: .regularExpression) != nil)
    }

    @Test func macStateReachesTheAssistant() throws {
        var snapshot = Self.sample
        snapshot.mac = AssistantSnapshot.MacEntry(
            modelo: "Apple M4 Pro", disk: DiskStats(total: 494_000_000_000, available: 41_000_000_000, availableWithPurgeable: 44_000_000_000),
            memory: MemoryStats(total: 25_000_000_000, app: 7_000_000_000, wired: 5_000_000_000, compressed: 9_000_000_000,
                                cached: 3_000_000_000, free: 300_000_000, swapUsed: 19_000_000_000, swapTotal: 20_000_000_000,
                                pressure: .warning),
            cpu: 0.46, cores: 12, battery: BatteryStats(level: 50, isCharging: false, isPluggedIn: false,
                                                        minutesRemaining: 138, cycleCount: 197, healthPercent: 94,
                                                        currentMah: 2_600, maxMah: 5_100, designMah: 5_411),
            icloud: nil,
            topApps: [AppMemory(name: "Arc", bytes: 3_000_000_000, processes: 46)])
        let (withMac, sb) = try server(with: snapshot); defer { sb.cleanUp() }
        let text = toolText(object(withMac.handle(line:
            #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"estado_do_mac","arguments":{}}}"#)))
        let response = object(text)
        let readable = (response["resumoLegivel"] as? [String]) ?? []
        #expect(readable.contains { $0.contains("livre 300 MB") }) // 300 MB, e não "0,3 MB"
        #expect(readable.contains { $0.hasPrefix("Swap:") && $0.contains("warning") })
        let mac = (response["dadosEmBytes"] as? [String: Any]) ?? [:]
        #expect((mac["memoria"] as? [String: Any])?["pressao"] as? String == "warning")
        #expect((mac["memoria"] as? [String: Any])?["swapUsado"] as? Int == 19_000_000_000)
        #expect((mac["disco"] as? [String: Any])?["purgavel"] as? Int == 3_000_000_000)
        #expect(mac["nucleosAtivos"] as? Double == 5.5) // 46% de 12 núcleos
        #expect(mac["nucleos"] as? Int == 12)
        #expect(readable.contains("CPU: 5,5 de 12 núcleos ocupados") || readable.contains("CPU: 5.5 de 12 núcleos ocupados"))
        #expect(readable.contains { $0.hasPrefix("Bateria") && $0.contains("2600 de 5100 mAh") && !$0.contains("%") })
        #expect(!readable.contains { $0.contains("CPU") && $0.contains("%") })
        #expect((mac["appsQueMaisUsamMemoria"] as? [[String: Any]])?.first?["nome"] as? String == "Arc")

        let (empty, sb2) = try server(with: Self.sample); defer { sb2.cleanUp() }
        let missing = object(empty.handle(line:
            #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"estado_do_mac","arguments":{}}}"#))
        #expect((missing["result"] as? [String: Any])?["isError"] as? Bool == true)
    }

    @Test func plansWithInventedOrBlockedIdsAreRefusedWithValidIds() throws {
        let (server, sb) = try server(with: Self.sample); defer { sb.cleanUp() }
        func propose(_ ids: [String]) -> (text: String, isError: Bool) {
            let items = ids.map { #"{"id":"\#($0)"}"# }.joined(separator: ",")
            let line = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"propor_plano","arguments":{"titulo":"x","itens":[\#(items)]}}}"#
            let result = object(server.handle(line: line))["result"] as? [String: Any] ?? [:]
            return (toolText(["result": result]), result["isError"] as? Bool ?? false)
        }

        let invented = propose(["projeto1", "projeto2"])
        #expect(invented.isError)
        #expect(invented.text.contains("RECUSADO") && invented.text.contains("projeto1"))
        #expect(invented.text.contains("wt:/a (app · feat)"), "a recusa ensina quais ids são válidos")
        #expect(!invented.text.contains("wt:/b (app · wip)"), "item cuidado não é oferecido")

        let blocked = propose(["wt:/b"]) // risco cuidado
        #expect(blocked.isError && blocked.text.contains("risco cuidado") && blocked.text.contains("wt:/b"))

        let mixed = propose(["wt:/a", "nao-existe"])
        #expect(mixed.isError, "o plano é recusado por inteiro, sem aceitar só uma parte")

        let valid = propose(["wt:/a"])
        #expect(!valid.isError && valid.text.contains("Nada foi executado"))

        let empty = propose([])
        #expect(empty.isError && empty.text.contains("vazio"))
    }

    @Test func memoryToolSharesOnlyEnabledRules() throws {
        func rule(_ id: Int64, _ text: String, enabled: Bool) -> MemoryRule {
            MemoryRule(id: id, key: "k\(id)", kind: "salva", text: text, evidence: 5, confidence: 0.5, enabled: enabled, updated: .now)
        }
        var snapshot = Self.sample
        snapshot.memoria = [rule(1, "Arquivos .pdf costumam ir para ~/Documents/Financeiro", enabled: true),
                            rule(2, "Você costuma mandar arquivos .dmg para o Lixo", enabled: false)].filter(\.enabled).map(AssistantSnapshot.MemoryEntry.init(rule:))
        let (learned, sb) = try server(with: snapshot); defer { sb.cleanUp() }
        let text = toolText(object(learned.handle(line:
            #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"memoria","arguments":{}}}"#)))
        #expect(text.contains("Financeiro") && text.contains("\"confianca\":\"média\"") && !text.contains("dmg"))

        let (empty, sb2) = try server(with: Self.sample); defer { sb2.cleanUp() }
        let none = toolText(object(empty.handle(line:
            #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"memoria","arguments":{}}}"#)))
        #expect(none.contains("Não invente hábitos"))
    }

    @Test func withoutScanItAsksForOne() throws {
        let (server, sb) = try server(with: nil); defer { sb.cleanUp() }
        let response = object(server.handle(line:
            #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"resumo","arguments":{}}}"#))
        #expect(toolText(response).contains("Varrer tudo"))
        #expect((response["result"] as? [String: Any])?["isError"] as? Bool == true)
    }
}

@Suite struct ClaudeCLITests {
    @Test func argumentsLockDownTheSession() {
        let options = ClaudeCLI.Options(executable: URL(filePath: "/x/claude"), mcpConfig: URL(filePath: "/x/mcp.json"),
                                        workingDirectory: URL(filePath: "/x"), resumeSessionID: "abc")
        let args = ClaudeCLI.arguments(message: "oi", options: options)
        func value(after flag: String) -> String? {
            args.firstIndex(of: flag).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
        }
        #expect(value(after: "--tools") == "")
        #expect(args.contains("--restricted") && args.contains("--strict-mcp-config"))
        #expect(value(after: "--allowedTools") == "mcp__borracha")
        #expect(value(after: "--permission-mode") == "dontAsk")
        #expect(value(after: "--resume") == "abc")
        #expect(!args.contains("--bare")) // --bare não usa a assinatura

        // Sessão viva: sem mensagem na linha de comando, as mensagens vêm pelo stdin.
        var live = options
        live.model = "sonnet"
        let liveArgs = ClaudeCLI.arguments(message: nil, options: live)
        #expect(liveArgs.first == "-p" && liveArgs[1] == "--input-format" && liveArgs[2] == "stream-json")
        #expect(liveArgs.contains("--model") && liveArgs.contains("sonnet"))
    }

    @Test func parsesStreamEvents() {
        #expect(ClaudeCLI.parse(line: #"{"type":"system","subtype":"init","session_id":"s1","mcp_servers":[{"name":"borracha","status":"connected"}]}"#)
                == [.started(sessionID: "s1", toolsReady: true)])
        #expect(ClaudeCLI.parse(line: #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Ol"}}}"#)
                == [.textDelta("Ol")])
        let assistant = ClaudeCLI.parse(line: #"{"type":"assistant","message":{"content":[{"type":"text","text":"Olá"},{"type":"tool_use","name":"mcp__borracha__resumo","input":{}}]}}"#)
        #expect(assistant == [.text("Olá"), .toolUse(name: "mcp__borracha__resumo", input: "{}")])
        #expect(ClaudeCLI.parse(line: #"{"type":"result","subtype":"success","is_error":false,"result":"ok","session_id":"s1"}"#)
                == [.finished(sessionID: "s1", isError: false, message: "ok")])
        #expect(ClaudeCLI.parse(line: #"{"type":"stream_event","event":{"type":"content_block_start","content_block":{"type":"tool_use","name":"mcp__borracha__listar_dev","input":{}}}}"#)
                == [.toolStarted(name: "mcp__borracha__listar_dev")])
        #expect(ClaudeCLI.parse(line: "lixo").isEmpty)
        #expect(ClaudeCLI.shortToolName("mcp__borracha__listar_dev") == "listar_dev")
    }

    @Test func planInputIsParsed() throws {
        let input = try #require(try JSONSerialization.jsonObject(with: Data(
            #"{"titulo":"Limpeza","itens":[{"id":"wt:/a","motivo":"mergeado"},{"id":"/u/x.dmg","acao":"arquivar"},{"semId":1}]}"#.utf8
        )) as? [String: Any])
        let plan = try #require(AssistantPlan(toolInput: input))
        #expect(plan.titulo == "Limpeza")
        #expect(plan.passos.map(\.id) == ["wt:/a", "/u/x.dmg"])
        #expect(plan.passos[1].acao == "arquivar")
        #expect(AssistantPlan(toolInput: ["itens": [[String: Any]]()]) == nil)
    }
}

/// Teste real com o Claude Code instalado (usa um pouco da assinatura):
/// swift build && BORRACHA_REAL_CLAUDE=1 swift test --filter RealClaude
@Suite(.enabled(if: ProcessInfo.processInfo.environment["BORRACHA_REAL_CLAUDE"] != nil))
struct RealClaude {
    @Test func toolsAndPlanEndToEnd() async throws {
        let claude = try #require(ClaudeCLI.locate())
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let snapshot = sb.home.appending(path: "state.json")
        try MCPServerTests.sample.write(to: snapshot)
        // O helper fica no diretório de build do pacote (rode `swift build` antes).
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let helper = root.appending(path: ".build/debug/borracha-mcp")
        #expect(FileManager.default.isExecutableFile(atPath: helper.path), "rode swift build antes")
        let config = sb.home.appending(path: "mcp.json")
        try ClaudeCLI.mcpConfig(helper: helper, snapshot: snapshot).write(to: config)
        let options = ClaudeCLI.Options(executable: claude, mcpConfig: config, workingDirectory: sb.home, model: "sonnet")

        // Sessão viva: duas mensagens no mesmo processo.
        let session = ClaudeSession(options: options)
        defer { session.stop() }
        var iterator = session.events.makeAsyncIterator()
        func turn(_ text: String) async throws -> [ChatEvent] {
            let start = Date()
            try session.send(text)
            var collected: [ChatEvent] = []
            while let event = await iterator.next() {
                print("evento:", event)
                collected.append(event)
                if case .finished = event { break }
            }
            print(String(format: "turno em %.1f s", Date().timeIntervalSince(start)))
            return collected
        }
        let events = try await turn(
            "Use o resumo e o listar_dev, depois proponha um plano só com o que for seguro. Responda em uma frase.")
        let second = try await turn("Quantos itens o plano tinha? Responda só o número.")
        #expect(second.contains { if case .finished(_, false, let text) = $0 { text?.contains("1") == true } else { false } })
        #expect(events.contains { if case .toolStarted = $0 { true } else { false } })
        #expect(events.contains { if case .started(_, true) = $0 { true } else { false } })
        let tools = events.compactMap { if case .toolUse(let name, let input) = $0 { (name, input) } else { nil } }
        #expect(tools.contains { $0.0 == "mcp__borracha__resumo" || $0.0 == "mcp__borracha__listar_dev" })
        let plan = tools.first { $0.0 == "mcp__borracha__propor_plano" }
        #expect(plan?.1.contains("wt:/a") == true)
        #expect(plan?.1.contains("wt:/b") == false)
        #expect(events.contains { if case .finished(_, false, _) = $0 { true } else { false } })
    }
}


/// A pergunta do print do usuário: a IA precisa saber se dá para desfazer, sem mandar conferir no app.
/// swift build && BORRACHA_REAL_CLAUDE=1 swift test --filter RealClaudeKnowsTheApp
@Suite(.enabled(if: ProcessInfo.processInfo.environment["BORRACHA_REAL_CLAUDE"] != nil))
struct RealClaudeKnowsTheApp {
    @Test func answersAboutUndoWithConfidence() async throws {
        let claude = try #require(ClaudeCLI.locate())
        let sb = try Sandbox(); defer { sb.cleanUp() }
        var snapshot = MCPServerTests.sample
        snapshot.dev[0] = .init(id: "wt:/a", categoria: "Git worktrees", titulo: "app · feat", detalhe: "~/app-feat",
                                bytes: 5_000_000_000, memoriaBytes: nil, risco: "seguro", motivo: "Tudo já está em main.",
                                acao: "remover worktree", reversivel: true,
                                oQueAcontece: AssistantSnapshot.explain(.removeWorktree(
                                    repo: URL(filePath: "/r"), path: URL(filePath: "/a"), ref: "feat", isBranch: true)))
        let state = sb.home.appending(path: "state.json")
        try snapshot.write(to: state)
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let helper = root.appending(path: ".build/debug/borracha-mcp")
        let config = sb.home.appending(path: "mcp.json")
        try ClaudeCLI.mcpConfig(helper: helper, snapshot: state).write(to: config)

        let session = ClaudeSession(options: .init(executable: claude, mcpConfig: config, workingDirectory: sb.home, model: "sonnet"))
        defer { session.stop() }
        var iterator = session.events.makeAsyncIterator()
        try session.send("Tenho certeza que posso apagar o worktree app · feat? E se eu me arrepender, dá para desfazer? Explique em poucas frases.")
        var answer = ""
        while let event = await iterator.next() {
            if case .finished(_, _, let text) = event { answer = text ?? ""; break }
        }
        print("RESPOSTA:", answer)
        let lower = answer.lowercased()
        #expect(lower.contains("histórico") || lower.contains("historico"))
        #expect(lower.contains("branch"))
        #expect(!lower.contains("confira no app") && !lower.contains("não sei como o app"))
    }
}


/// O bug do print: a IA dizia "18:53" para uma ação feita às 15:53 locais (lia UTC como hora local).
/// swift build && BORRACHA_REAL_CLAUDE=1 swift test --filter RealClaudeLocalTime
@Suite(.enabled(if: ProcessInfo.processInfo.environment["BORRACHA_REAL_CLAUDE"] != nil))
struct RealClaudeLocalTime {
    @Test func saysLocalTimeNotUTC() async throws {
        let claude = try #require(ClaudeCLI.locate())
        let sb = try Sandbox(); defer { sb.cleanUp() }
        // Uma ação feita há 10 minutos, no fuso do Mac.
        let when = Date.now.addingTimeInterval(-600)
        var snapshot = MCPServerTests.sample
        snapshot.historico = [.init(quando: when, tipo: "lixo", descricao: "Mandou ModuleCache.noindex para o Lixo",
                                    bytes: 5_340_000_000, podeDesfazer: true, desfeito: false)]
        let state = sb.home.appending(path: "state.json")
        try snapshot.write(to: state)
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let config = sb.home.appending(path: "mcp.json")
        try ClaudeCLI.mcpConfig(helper: root.appending(path: ".build/debug/borracha-mcp"), snapshot: state).write(to: config)

        let session = ClaudeSession(options: .init(executable: claude, mcpConfig: config, workingDirectory: sb.home, model: "sonnet"))
        defer { session.stop() }
        var iterator = session.events.makeAsyncIterator()
        try session.send("Que horas foi a última coisa que limpamos? Responda só com a hora (HH:mm).")
        var answer = ""
        while let event = await iterator.next() {
            if case .finished(_, _, let text) = event { answer = text ?? ""; break }
        }
        let local = DateFormatter(); local.dateFormat = "HH:mm"
        let utc = DateFormatter(); utc.dateFormat = "HH:mm"; utc.timeZone = TimeZone(identifier: "UTC")
        print("RESPOSTA:", answer, "| local:", local.string(from: when), "| UTC:", utc.string(from: when))
        #expect(answer.contains(local.string(from: when)))
        if local.string(from: when) != utc.string(from: when) {
            #expect(!answer.contains(utc.string(from: when)))
        }
    }
}


@Suite struct MacStatsTests {
    @Test func diskAddsUp() throws {
        let disk = try #require(MacStats.disk())
        #expect(disk.total > 0)
        #expect(disk.available > 0 && disk.available <= disk.total)
        #expect(disk.used + disk.available == disk.total)
        #expect(disk.availableWithPurgeable >= disk.available)
        #expect((0...1).contains(disk.usedFraction))
    }

    @Test func memoryIsCoherent() throws {
        let memory = try #require(MacStats.memory())
        #expect(memory.total >= 4_000_000_000)
        #expect(memory.app > 0 && memory.wired > 0)
        #expect(memory.used <= memory.total)
        #expect(memory.swapUsed <= memory.swapTotal || memory.swapTotal == 0)
        #expect((0...1).contains(memory.usedFraction))
    }

    @Test func cpuSamplerNeedsTwoReadings() async throws {
        let sampler = CPUSampler()
        #expect(sampler.sample() == nil)
        // Garante ticks suficientes entre as leituras.
        var spin = 0.0
        for i in 0..<5_000_000 { spin += Double(i).squareRoot() }
        try await Task.sleep(for: .milliseconds(300))
        let usage = try #require(sampler.sample(), "segunda leitura deveria devolver um valor (\(spin))")
        #expect((0...1).contains(usage))
    }

    @Test func appsAreGroupedByBundle() {
        let ps = """
        1500000 /Applications/Google Chrome.app/Contents/MacOS/Google Chrome
         800000 /Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer)
        2000000 /Applications/Xcode.app/Contents/MacOS/Xcode
         300000 /usr/libexec/trustd
          10000 /sbin/launchd
        """
        let apps = MacStats.aggregate(psOutput: ps, limit: 3)
        // Chrome (2,3 GB somando o processo auxiliar) passa o Xcode (2,0 GB).
        #expect(apps.map(\.name) == ["Google Chrome", "Xcode", "trustd"])
        #expect(apps[0].processes == 2)
        #expect(apps[0].bytes == (1_500_000 + 800_000) * 1024)
        #expect(MacStats.appName(forExecutable: "/usr/libexec/trustd") == "trustd")
        #expect(MacStats.appName(forExecutable: "/System/Library/Frameworks/Virtualization.framework/Versions/A/XPCServices/com.apple.Virtualization.VirtualMachine.xpc/Contents/MacOS/com.apple.Virtualization.VirtualMachine") == "Máquina virtual")
        #expect(MacStats.appName(forExecutable: "/Users/eu/.local/share/claude/versions/2.1.282/claude") == "Claude Code")
        // O Claude Code embutido no app Claude roda de dentro de um claude.app.
        #expect(MacStats.appName(forExecutable: "/Users/eu/Library/Application Support/Claude/claude-code/2.1.282/claude.app/Contents/MacOS/claude") == "Claude Code")
        #expect(MacStats.appName(forExecutable: "/Applications/Claude.app/Contents/MacOS/Claude") == "Claude")
    }

    @Test func iCloudSeparatesLocalFromCloudOnly() throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let missing = MacStats.iCloudSync(home: sb.home)
        #expect(!missing.exists)

        try sb.file("Library/Mobile Documents/com~apple~CloudDocs/a.pdf", bytes: 100_000)
        try sb.file("Library/Mobile Documents/com~apple~CloudDocs/pasta/b.txt", bytes: 8_000)
        let stats = MacStats.iCloudSync(home: sb.home)
        #expect(stats.exists && stats.readable)
        #expect(stats.localFiles == 2 && stats.cloudOnlyFiles == 0)
        #expect(stats.localBytes >= 108_000)
    }

    @Test func machineDescriptionIsNotEmpty() {
        #expect(!MacStats.machineDescription().isEmpty)
    }
}


/// "Por que o Mac está lento?" com os números do Mac: a IA precisa usar swap, pressão e apps pesados.
/// swift build && BORRACHA_REAL_CLAUDE=1 swift test --filter RealClaudeMac
@Suite(.enabled(if: ProcessInfo.processInfo.environment["BORRACHA_REAL_CLAUDE"] != nil))
struct RealClaudeMac {
    @Test func explainsSlowMacWithTheNumbers() async throws {
        let claude = try #require(ClaudeCLI.locate())
        let sb = try Sandbox(); defer { sb.cleanUp() }
        var snapshot = MCPServerTests.sample
        snapshot.mac = AssistantSnapshot.MacEntry(
            modelo: "Apple M4 Pro · 24 GB",
            disk: DiskStats(total: 494_000_000_000, available: 41_000_000_000, availableWithPurgeable: 44_000_000_000),
            memory: MemoryStats(total: 25_770_000_000, app: 6_940_000_000, wired: 5_160_000_000, compressed: 9_240_000_000,
                                cached: 3_520_000_000, free: 307_000_000, swapUsed: 19_310_000_000,
                                swapTotal: 20_400_000_000, pressure: .warning),
            cpu: 0.46, battery: nil, icloud: nil,
            topApps: [AppMemory(name: "Arc", bytes: 3_190_000_000, processes: 46),
                      AppMemory(name: "Claude", bytes: 1_420_000_000, processes: 21)])
        let state = sb.home.appending(path: "state.json")
        try snapshot.write(to: state)
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let config = sb.home.appending(path: "mcp.json")
        try ClaudeCLI.mcpConfig(helper: root.appending(path: ".build/debug/borracha-mcp"), snapshot: state).write(to: config)

        let session = ClaudeSession(options: .init(executable: claude, mcpConfig: config, workingDirectory: sb.home, model: "sonnet"))
        defer { session.stop() }
        var iterator = session.events.makeAsyncIterator()
        try session.send("Meu Mac está lento. Por quê e o que eu faço? Seja curto.")
        var answer = ""
        var tools: [String] = []
        while let event = await iterator.next() {
            if case .toolUse(let name, _) = event { tools.append(name) }
            if case .finished(_, _, let text) = event { answer = text ?? ""; break }
        }
        print("FERRAMENTAS:", tools)
        print("RESPOSTA:", answer)
        let lower = answer.lowercased()
        #expect(tools.contains("mcp__borracha__estado_do_mac"))
        #expect(lower.contains("swap"))
        #expect(lower.contains("arc"))
        #expect(!lower.contains("0,3 mb")) // o erro de conversão do teste anterior
    }
}


/// A IA precisa usar a memória (e dizer que é hábito, não certeza) e não inventar hábitos que não existem.
/// swift build && BORRACHA_REAL_CLAUDE=1 swift test --filter RealClaudeMemory
@Suite(.enabled(if: ProcessInfo.processInfo.environment["BORRACHA_REAL_CLAUDE"] != nil))
struct RealClaudeMemory {
    func ask(_ question: String, snapshot: AssistantSnapshot) async throws -> (answer: String, tools: [String]) {
        let claude = try #require(ClaudeCLI.locate())
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let state = sb.home.appending(path: "state.json")
        try snapshot.write(to: state)
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let config = sb.home.appending(path: "mcp.json")
        try ClaudeCLI.mcpConfig(helper: root.appending(path: ".build/debug/borracha-mcp"), snapshot: state).write(to: config)
        let session = ClaudeSession(options: .init(executable: claude, mcpConfig: config, workingDirectory: sb.home, model: "sonnet"))
        defer { session.stop() }
        var iterator = session.events.makeAsyncIterator()
        try session.send(question)
        var answer = "", tools: [String] = []
        while let event = await iterator.next() {
            if case .toolUse(let name, _) = event { tools.append(name) }
            if case .finished(_, _, let text) = event { answer = text ?? ""; break }
        }
        print("FERRAMENTAS:", tools, "\nRESPOSTA:", answer)
        return (answer, tools)
    }

    @Test func usesLearnedHabitsAndAdmitsWhenThereAreNone() async throws {
        func rule(_ text: String, times: Int) -> MemoryRule {
            MemoryRule(id: 1, key: "k", kind: "salva", text: text, evidence: times, confidence: 0.6, enabled: true, updated: .now)
        }
        var learned = MCPServerTests.sample
        learned.memoria = [AssistantSnapshot.MemoryEntry(rule: rule("Arquivos .pdf costumam ir para ~/Documents/Financeiro", times: 6))]
        let withMemory = try await ask("Baixei um PDF do banco. Onde costumo guardar esse tipo de arquivo? Responda em uma frase.", snapshot: learned)
        #expect(withMemory.tools.contains("mcp__borracha__memoria"))
        #expect(withMemory.answer.contains("Financeiro"))

        let empty = try await ask("Onde costumo guardar meus PDFs? Responda em uma frase.", snapshot: MCPServerTests.sample)
        #expect(empty.tools.contains("mcp__borracha__memoria"))
        #expect(!empty.answer.contains("Financeiro"), "não pode inventar um hábito que não existe")
    }
}
