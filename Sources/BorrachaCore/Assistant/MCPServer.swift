import Foundation

/// Servidor MCP mínimo (JSON-RPC 2.0, uma mensagem por linha no stdio).
/// Só leitura: lista o que o app encontrou. A única "ação" é `propor_plano`,
/// que não executa nada; o app lê o plano da conversa e mostra para o usuário aplicar.
public struct MCPServer: Sendable {
    public static let serverName = "borracha"
    public static let proposePlanTool = "propor_plano"

    let snapshotURL: URL
    let indexURL: URL

    public init(snapshotURL: URL = AssistantSnapshot.defaultURL, indexURL: URL = SearchIndex.defaultURL) {
        self.snapshotURL = snapshotURL
        self.indexURL = indexURL
    }

    /// Lê do stdin e responde no stdout até o stdin fechar.
    public func run() {
        while let line = readLine(strippingNewline: true) {
            guard let response = handle(line: line) else { continue }
            FileHandle.standardOutput.write(Data((response + "\n").utf8))
        }
    }

    /// Processa uma linha e devolve a resposta (nil para notificações).
    public func handle(line: String) -> String? {
        guard let data = line.data(using: .utf8),
              let request = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let method = request["method"] as? String else {
            return encode(["jsonrpc": "2.0", "id": NSNull(),
                           "error": ["code": -32700, "message": "JSON inválido"]])
        }
        guard let id = request["id"] else { return nil } // notificação
        let params = request["params"] as? [String: Any] ?? [:]

        let result: Any
        switch method {
        case "initialize":
            result = [
                "protocolVersion": params["protocolVersion"] as? String ?? "2025-06-18",
                "capabilities": ["tools": [String: Any]()],
                "serverInfo": ["name": Self.serverName, "version": "0.1.0"],
            ]
        case "ping":
            result = [String: Any]()
        case "tools/list":
            result = ["tools": Self.tools]
        case "tools/call":
            let name = params["name"] as? String ?? ""
            let args = params["arguments"] as? [String: Any] ?? [:]
            result = call(name, args)
        default:
            return encode(["jsonrpc": "2.0", "id": id,
                           "error": ["code": -32601, "message": "Método não suportado: \(method)"]])
        }
        return encode(["jsonrpc": "2.0", "id": id, "result": result])
    }

    /// Executa uma ferramenta direto, sem passar pelo protocolo MCP (usado pelas IAs que rodam dentro do app).
    public func callTool(_ name: String, _ arguments: [String: Any]) -> (text: String, isError: Bool) {
        let result = call(name, arguments)
        let content = result["content"] as? [[String: Any]]
        return (content?.first?["text"] as? String ?? "", result["isError"] as? Bool ?? false)
    }

    /// As ferramentas no formato de função da API da OpenAI (Ollama e LM Studio). Com `compact`, a descrição
    /// fica na primeira frase: modelos locais têm contexto curto.
    public static func openAITools(compact: Bool = true) -> [[String: Any]] {
        tools.compactMap { tool in
            guard let name = tool["name"] as? String, let description = tool["description"] as? String else { return nil }
            var text = description
            if compact, let end = description.range(of: ". ") { text = String(description[..<end.lowerBound]) + "." }
            return ["type": "function",
                    "function": ["name": name, "description": text,
                                 "parameters": tool["inputSchema"] ?? ["type": "object", "properties": [String: Any]()]] as [String: Any]]
        }
    }

    func call(_ name: String, _ args: [String: Any]) -> [String: Any] {
        if name == Self.proposePlanTool { return validatePlan(args) }
        if name == "buscar_arquivos" { return searchFiles(args) }
        guard let snapshot = try? AssistantSnapshot.read(from: snapshotURL) else {
            return text("Ainda não há varredura. Peça para a pessoa clicar em \"Varrer tudo\" no Borracha.", isError: true)
        }
        let limit = max(1, min(args["limite"] as? Int ?? 50, AssistantSnapshot.fileLimit))
        switch name {
        case "resumo":
            return json(summary(snapshot))
        case "listar_dev":
            var items = snapshot.dev
            if let risco = args["risco"] as? String { items = items.filter { $0.risco == risco } }
            if let categoria = args["categoria"] as? String {
                items = items.filter { $0.categoria.localizedCaseInsensitiveContains(categoria) }
            }
            return json(Array(items.prefix(limit)))
        case "listar_arquivos_parados":
            return json(Array(snapshot.arquivosParados.prefix(limit)))
        case "listar_prints":
            return json(Array(snapshot.prints.prefix(limit)))
        case "listar_duplicatas":
            guard let list = snapshot.duplicatas else { return text("Sem leitura de duplicatas ainda. Peça uma nova varredura.", isError: true) }
            return list.isEmpty ? text("Nenhuma duplicata encontrada.") : json(Array(list.prefix(limit)))
        case "listar_instaladores":
            guard let list = snapshot.instaladores else { return text("Sem leitura de instaladores ainda. Peça uma nova varredura.", isError: true) }
            return list.isEmpty ? text("Nenhum instalador de app já instalado.") : json(Array(list.prefix(limit)))
        case "memoria":
            guard !snapshot.memoria.isEmpty else {
                return text("O Borracha ainda não aprendeu nenhum hábito da pessoa (ou o aprendizado está pausado). Não invente hábitos.")
            }
            return json(snapshot.memoria)
        case "estado_do_mac":
            guard let mac = snapshot.mac else { return text("Sem leitura do Mac ainda.", isError: true) }
            return macResponse(mac)
        case "listar_historico":
            return json(Array(snapshot.historico.prefix(limit)))
        case "detalhes_item":
            let id = args["id"] as? String ?? ""
            if let item = snapshot.dev.first(where: { $0.id == id }) { return json(item) }
            if let file = snapshot.arquivosParados.first(where: { $0.id == id }) {
                return json([
                    "nome": file.nome, "pasta": file.pasta, "tipo": file.tipo, "bytes": file.bytes,
                    "ultimoUso": file.ultimoUso.map { AssistantSnapshot.localISO($0) } ?? "desconhecido",
                    "arquivar": AssistantSnapshot.explainFile(archive: true),
                    "lixo": AssistantSnapshot.explainFile(archive: false),
                ] as [String: Any])
            }
            if let print = snapshot.prints.first(where: { $0.id == id }) { return json(print) }
            if let copy = snapshot.duplicatas?.first(where: { $0.id == id }) {
                return json(["copia": copy.nome, "pasta": copy.pasta, "bytes": copy.bytes, "igualA": copy.igualA,
                             "lixo": AssistantSnapshot.explainFile(archive: false)] as [String: Any])
            }
            if let installer = snapshot.instaladores?.first(where: { $0.id == id }) {
                return json(["instalador": installer.nome, "pasta": installer.pasta, "bytes": installer.bytes,
                             "appInstalado": installer.appInstalado,
                             "lixo": AssistantSnapshot.explainFile(archive: false)] as [String: Any])
            }
            return text("Nenhum item com o id \(id) na última varredura.", isError: true)
        default:
            return text("Ferramenta desconhecida: \(name)", isError: true)
        }
    }

    /// Busca no índice local. Devolve só metadados (nome, pasta, data, tipo): o texto dos arquivos fica no Mac.
    func searchFiles(_ args: [String: Any]) -> [String: Any] {
        let question = (args["consulta"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return text("Passe a pergunta em \"consulta\", por exemplo: fatura do cartão de outubro.", isError: true) }
        guard FileManager.default.fileExists(atPath: indexURL.path), let index = try? SearchIndex(url: indexURL), index.count() > 0 else {
            return text("O índice de busca está vazio ou desligado. Peça para a pessoa abrir a tela Buscar ou clicar em \"Varrer tudo\".", isError: true)
        }
        let limit = max(1, min(args["limite"] as? Int ?? 10, 25))
        let hits = index.search(question, limit: limit)
        guard !hits.isEmpty else { return text("Nenhum arquivo encontrado para \"\(question)\". Não invente arquivos.") }
        let entries = hits.map { hit -> [String: Any] in
            var entry: [String: Any] = ["nome": hit.name, "pasta": hit.folder, "tipo": hit.kind.label, "bytes": hit.bytes,
                                        "achouPor": hit.reasons.map(\.rawValue)]
            if let modified = hit.modified { entry["modificadoEm"] = AssistantSnapshot.localISO(modified) }
            if let label = hit.label { entry["parecerSer"] = label }
            return entry
        }
        return json(["arquivos": entries, "observacao": "Só os metadados. Para abrir, a pessoa usa a tela Buscar ou a command bar."] as [String: Any])
    }

    /// Os dados do Mac com um resumo já legível: bytes crus de 10 dígitos levam a erros de conversão.
    func macResponse(_ mac: AssistantSnapshot.MacEntry) -> [String: Any] {
        let encoder = JSONEncoder()
        let data = (try? JSONSerialization.jsonObject(with: encoder.encode(mac))) ?? [String: Any]()
        return json(["resumoLegivel": Self.readable(mac), "dadosEmBytes": data] as [String: Any])
    }

    static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    static func readable(_ mac: AssistantSnapshot.MacEntry) -> [String] {
        var lines = [mac.modelo]
        if let d = mac.disco {
            lines.append("Disco: \(size(d.livre)) livres de \(size(d.total)) (usado \(size(d.usado)); \(size(d.purgavel)) purgáveis, que o macOS libera sozinho)")
        }
        if let m = mac.memoria {
            lines.append("Memória: \(size(m.emUso)) em uso de \(size(m.total)) (apps \(size(m.apps)), fixa \(size(m.fixa)), comprimida \(size(m.comprimida)), cache \(size(m.cache)), livre \(size(m.livre)))")
            lines.append("Swap: \(size(m.swapUsado)) usados de \(size(m.swapTotal)) · pressão de memória: \(m.pressao)")
        }
        if let busy = mac.nucleosAtivos, let cores = mac.nucleos {
            lines.append("CPU: \(busy.formatted(.number.precision(.fractionLength(1)))) de \(cores) núcleos ocupados")
        }
        if let b = mac.bateria {
            let state = b.carregando ? "carregando" : b.naTomada ? "na tomada" : "na bateria"
            var text = "Bateria (\(state)): "
            if let current = b.cargaAtualMah, let max = b.capacidadeMaximaMah {
                text += "\(current) de \(max) mAh"
            } else {
                text += "nível \(b.nivel)%"
            }
            if let max = b.capacidadeMaximaMah, let design = b.capacidadeDeFabricaMah {
                text += " · capacidade máxima hoje \(max) mAh, de fábrica \(design) mAh"
            }
            if let cycles = b.ciclos { text += " · \(cycles) ciclos" }
            lines.append(text)
        }
        if let i = mac.icloud {
            if !i.contaConectada { lines.append("iCloud: nenhuma conta conectada") }
            else if !i.driveLigado { lines.append("iCloud Drive: desligado neste Mac") }
            else { lines.append("iCloud Drive: \(size(i.baixadoBytes)) baixados, \(size(i.soNaNuvemBytes)) só na nuvem") }
            if let fotos = i.fotosNoMacBytes { lines.append("Biblioteca de Fotos neste Mac: \(size(fotos))") }
        }
        if !mac.appsQueMaisUsamMemoria.isEmpty {
            lines.append("Apps que mais usam memória: " + mac.appsQueMaisUsamMemoria.map {
                "\($0.nome) \(size($0.bytes))" + ($0.processos > 1 ? " (\($0.processos) processos)" : "")
            }.joined(separator: ", "))
        }
        return lines
    }

    /// Recusa planos com ids que não existem na varredura ou de itens que o Borracha não mexe (risco cuidado,
    /// só informativos). A resposta traz ids válidos para a IA corrigir sem chutar: modelos pequenos inventam ids.
    func validatePlan(_ args: [String: Any]) -> [String: Any] {
        guard let snapshot = try? AssistantSnapshot.read(from: snapshotURL) else {
            return text("Ainda não há varredura. Peça para a pessoa clicar em \"Varrer tudo\" no Borracha.", isError: true)
        }
        let items = args["itens"] as? [[String: Any]] ?? []
        guard !items.isEmpty else {
            return text("O plano está vazio. Chame listar_dev (ou listar_arquivos_parados) e inclua ids que ela devolver.", isError: true)
        }
        let dev = Dictionary(snapshot.dev.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let files = Set(snapshot.arquivosParados.map(\.id)
            + (snapshot.duplicatas ?? []).map(\.id) + (snapshot.instaladores ?? []).map(\.id))
        var unknown: [String] = [], blocked: [String] = []
        for item in items {
            let id = item["id"] as? String ?? ""
            if let entry = dev[id] {
                if entry.risco == "cuidado" || entry.acao.hasPrefix("nenhuma") { blocked.append(id) }
            } else if !files.contains(id) {
                unknown.append(id)
            }
        }
        guard unknown.isEmpty, blocked.isEmpty else {
            var message = "Plano RECUSADO, nada foi enviado."
            if !unknown.isEmpty { message += " Estes ids não existem na varredura: \(unknown.joined(separator: ", "))." }
            if !blocked.isEmpty { message += " Estes itens não podem entrar em planos (risco cuidado ou só informativos): \(blocked.joined(separator: ", "))." }
            let valid = snapshot.dev.filter { $0.risco == "seguro" && !$0.acao.hasPrefix("nenhuma") && $0.memoriaBytes == nil }.prefix(8)
            if !valid.isEmpty {
                message += " Ids seguros que você pode usar: " + valid.map { "\($0.id) (\($0.titulo))" }.joined(separator: "; ") + "."
            }
            message += " Use SÓ ids de listar_dev ou listar_arquivos_parados e chame propor_plano de novo."
            return text(message, isError: true)
        }
        return text("Plano com \(items.count) itens enviado para a pessoa revisar. Nada foi executado; ela decide se aplica.")
    }

    /// Ferramentas que a IA local pode ter mencionado em texto sem chamar, e que dá para executar sem argumentos.
    public static let argumentFreeTools = ["resumo", "estado_do_mac", "memoria", "listar_dev", "listar_arquivos_parados",
                                           "listar_prints", "listar_historico", "listar_duplicatas", "listar_instaladores"]

    func summary(_ s: AssistantSnapshot) -> [String: Any] {
        func total(_ risco: String) -> Int64 {
            s.dev.filter { $0.risco == risco && $0.memoriaBytes == nil }.reduce(0) { $0 + $1.bytes }
        }
        let byCategory = Dictionary(grouping: s.dev, by: \.categoria).mapValues { entries in
            ["itens": entries.count, "bytes": entries.reduce(0) { $0 + $1.bytes }]
        }
        return [
            "agora": AssistantSnapshot.localISO(.now),
            "fusoHorario": TimeZone.current.identifier,
            "varridoEm": AssistantSnapshot.localISO(s.geradoEm),
            "acessoTotalAoDisco": s.acessoTotalAoDisco,
            "dev": ["seguroBytes": total("seguro"), "revisarBytes": total("revisar"),
                    "cuidadoBytes": total("cuidado"), "porCategoria": byCategory],
            "duplicatas": ["copias": s.duplicatas?.count ?? 0, "bytes": (s.duplicatas ?? []).reduce(0) { $0 + $1.bytes }],
            "instaladoresJaInstalados": ["itens": s.instaladores?.count ?? 0, "bytes": (s.instaladores ?? []).reduce(0) { $0 + $1.bytes }],
            "arquivosParados": ["dias": s.diasParaParado, "itens": s.arquivosParados.count,
                                "bytes": s.arquivosParados.reduce(0) { $0 + $1.bytes }],
            "prints": s.prints.count,
            "espacoPorTipo": s.espacoPorTipo.map { ["tipo": $0.tipo, "itens": $0.itens, "bytes": $0.bytes] },
        ]
    }

    // MARK: Respostas

    func text(_ message: String, isError: Bool = false) -> [String: Any] {
        ["content": [["type": "text", "text": message]], "isError": isError]
    }

    func json(_ value: some Encodable) -> [String: Any] {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = AssistantSnapshot.localDateEncoding
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let data = (try? encoder.encode(value)) ?? Data("[]".utf8)
        return text(String(decoding: data, as: UTF8.self))
    }

    func json(_ value: [String: Any]) -> [String: Any] {
        let data = (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])) ?? Data("{}".utf8)
        return text(String(decoding: data, as: UTF8.self))
    }

    func encode(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Ferramentas

    static var tools: [[String: Any]] { [
        [
            "name": "resumo",
            "description": "Visão geral da última varredura do Borracha: espaço por nível de risco (seguro, revisar, cuidado) e por categoria do modo dev, arquivos parados, prints e espaço por tipo de arquivo.",
            "inputSchema": ["type": "object", "properties": [String: Any]()],
        ],
        [
            "name": "listar_dev",
            "description": "Itens do modo dev (worktrees git, node_modules e builds, Xcode, simuladores, Docker, caches, processos), do maior para o menor. Cada item tem id, risco, motivo e a ação que o Borracha faria.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "risco": ["type": "string", "enum": ["seguro", "revisar", "cuidado"]],
                    "categoria": ["type": "string", "description": "Parte do nome da categoria, ex.: worktrees, Xcode, Docker, processos"],
                    "limite": ["type": "integer", "description": "Máximo de itens (padrão 50)"],
                ],
            ],
        ],
        [
            "name": "listar_arquivos_parados",
            "description": "Arquivos de Desktop, Downloads e Documentos sem uso há muitos dias, do maior para o menor. O id é o caminho.",
            "inputSchema": ["type": "object", "properties": ["limite": ["type": "integer"]]],
        ],
        [
            "name": "buscar_arquivos",
            "description": "Acha arquivos em Desktop, Downloads e Documentos a partir de uma pergunta em português: pelo nome, pelo texto dentro de PDFs e prints, e pelo sentido. Entende tipo e época (\"planilha da semana passada\", \"prints de ontem\"). Devolve só nome, pasta, tipo e data.",
            "inputSchema": [
                "type": "object",
                "required": ["consulta"],
                "properties": [
                    "consulta": ["type": "string", "description": "O que a pessoa procura, nas palavras dela"],
                    "limite": ["type": "integer", "description": "Máximo de arquivos (padrão 10)"],
                ],
            ],
        ],
        [
            "name": "listar_duplicatas",
            "description": "Cópias idênticas (mesmo conteúdo, conferido por hash) de arquivos em Desktop, Downloads e Documentos. Cada item é a cópia EXTRA; `igualA` é o arquivo que fica. Mandar a cópia extra para o Lixo libera o espaço sem perder nada. O id é o caminho.",
            "inputSchema": ["type": "object", "properties": ["limite": ["type": "integer"]]],
        ],
        [
            "name": "listar_instaladores",
            "description": "Instaladores (.dmg, .pkg) de apps que já estão instalados no Mac; costumam poder ir para o Lixo. O id é o caminho.",
            "inputSchema": ["type": "object", "properties": ["limite": ["type": "integer"]]],
        ],
        [
            "name": "listar_prints",
            "description": "Capturas de tela com o nome e o tema que o Borracha sugere (via OCR local).",
            "inputSchema": ["type": "object", "properties": ["limite": ["type": "integer"]]],
        ],
        [
            "name": "detalhes_item",
            "description": "Detalhes de um item pelo id (de listar_dev, listar_arquivos_parados ou listar_prints): risco, motivo, último uso e, principalmente, o que a ação faz de verdade e como desfazer. Use antes de responder se algo é seguro ou reversível.",
            "inputSchema": [
                "type": "object",
                "required": ["id"],
                "properties": ["id": ["type": "string"]],
            ],
        ],
        [
            "name": "estado_do_mac",
            "description": "Estado do Mac agora: disco (usado, livre, purgável), memória (apps, fixa, comprimida, cache, swap e pressão), CPU, bateria, iCloud Drive e os apps que mais usam memória. Use para perguntas como \"por que o Mac está lento?\" ou \"quanto espaço tenho?\".",
            "inputSchema": ["type": "object", "properties": [String: Any]()],
        ],
        [
            "name": "memoria",
            "description": "O que o Borracha aprendeu sobre os hábitos da pessoa: onde ela costuma salvar cada tipo de arquivo, o que costuma mandar para o Lixo, que sugestões costuma ignorar e quando costuma limpar. Cada regra traz quantas vezes foi vista e a confiança. Use para sugerir de acordo com o jeito dela.",
            "inputSchema": ["type": "object", "properties": [String: Any]()],
        ],
        [
            "name": "listar_historico",
            "description": "Ações que o Borracha já executou (mais recentes primeiro): o que foi feito, quando, quanto espaço e se ainda dá para desfazer pelo Histórico do app.",
            "inputSchema": ["type": "object", "properties": ["limite": ["type": "integer"]]],
        ],
        [
            "name": proposePlanTool,
            "description": "Propõe um plano de limpeza para a pessoa revisar e aplicar no app. NÃO executa nada. Use só ids que vieram de listar_dev, listar_arquivos_parados, listar_duplicatas ou listar_instaladores. Nunca inclua itens de risco cuidado.",
            "inputSchema": [
                "type": "object",
                "required": ["titulo", "itens"],
                "properties": [
                    "titulo": ["type": "string", "description": "Título curto do plano"],
                    "itens": [
                        "type": "array",
                        "items": [
                            "type": "object",
                            "required": ["id"],
                            "properties": [
                                "id": ["type": "string"],
                                "acao": ["type": "string", "enum": ["lixo", "arquivar"],
                                         "description": "Só para arquivos parados: mandar para o Lixo ou arquivar na pasta por data"],
                                "motivo": ["type": "string"],
                            ],
                        ],
                    ],
                ],
            ],
        ],
    ] }
}
