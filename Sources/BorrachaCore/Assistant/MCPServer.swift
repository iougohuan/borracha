import Foundation

/// Servidor MCP mínimo (JSON-RPC 2.0, uma mensagem por linha no stdio).
/// Só leitura: lista o que o app encontrou. A única "ação" é `propor_plano`,
/// que não executa nada; o app lê o plano da conversa e mostra para o usuário aplicar.
public struct MCPServer {
    public static let serverName = "borracha"
    public static let proposePlanTool = "propor_plano"

    let snapshotURL: URL

    public init(snapshotURL: URL = AssistantSnapshot.defaultURL) {
        self.snapshotURL = snapshotURL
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

    func call(_ name: String, _ args: [String: Any]) -> [String: Any] {
        if name == Self.proposePlanTool {
            let count = (args["itens"] as? [Any])?.count ?? 0
            return text("Plano com \(count) itens enviado para a pessoa revisar. Nada foi executado; ela decide se aplica.")
        }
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
            return text("Nenhum item com o id \(id) na última varredura.", isError: true)
        default:
            return text("Ferramenta desconhecida: \(name)", isError: true)
        }
    }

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
            "name": "listar_historico",
            "description": "Ações que o Borracha já executou (mais recentes primeiro): o que foi feito, quando, quanto espaço e se ainda dá para desfazer pelo Histórico do app.",
            "inputSchema": ["type": "object", "properties": ["limite": ["type": "integer"]]],
        ],
        [
            "name": proposePlanTool,
            "description": "Propõe um plano de limpeza para a pessoa revisar e aplicar no app. NÃO executa nada. Use só ids que vieram de listar_dev ou listar_arquivos_parados. Nunca inclua itens de risco cuidado.",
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
