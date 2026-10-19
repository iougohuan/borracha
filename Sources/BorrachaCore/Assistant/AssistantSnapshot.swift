import Foundation

/// O que a IA pode ver: um resumo das varreduras que o app grava em disco e o
/// servidor MCP (`borracha-mcp`) lê. Só metadados (nomes, caminhos, tamanhos,
/// datas); o conteúdo dos arquivos nunca entra aqui.
public struct AssistantSnapshot: Codable, Sendable {
    public struct DevEntry: Codable, Sendable, Equatable {
        public let id: String
        public let categoria: String
        public let titulo: String
        public let detalhe: String
        public let bytes: Int64
        public let memoriaBytes: Int64?
        public let risco: String
        public let motivo: String
        public let acao: String
        public let reversivel: Bool
    }

    public struct FileEntry: Codable, Sendable, Equatable {
        public let id: String
        public let nome: String
        public let pasta: String
        public let tipo: String
        public let bytes: Int64
        public let ultimoUso: Date?
    }

    public struct PrintEntry: Codable, Sendable, Equatable {
        public let id: String
        public let nomeAtual: String
        public let nomeSugerido: String
        public let tema: String
    }

    public struct KindEntry: Codable, Sendable, Equatable {
        public let tipo: String
        public let itens: Int
        public let bytes: Int64
    }

    public var geradoEm: Date
    public var acessoTotalAoDisco: Bool
    public var diasParaParado: Int
    public var dev: [DevEntry]
    public var arquivosParados: [FileEntry]
    public var prints: [PrintEntry]
    public var espacoPorTipo: [KindEntry]

    public init(geradoEm: Date = .now, acessoTotalAoDisco: Bool, diasParaParado: Int,
                dev: [DevEntry] = [], arquivosParados: [FileEntry] = [],
                prints: [PrintEntry] = [], espacoPorTipo: [KindEntry] = []) {
        self.geradoEm = geradoEm
        self.acessoTotalAoDisco = acessoTotalAoDisco
        self.diasParaParado = diasParaParado
        self.dev = dev
        self.arquivosParados = arquivosParados
        self.prints = prints
        self.espacoPorTipo = espacoPorTipo
    }

    public static var defaultURL: URL {
        URL.applicationSupportDirectory
            .appending(path: "Borracha", directoryHint: .isDirectory)
            .appending(path: "assistant-state.json")
    }

    /// Limite de arquivos parados e prints no snapshot (os maiores primeiro).
    public static let fileLimit = 300

    public init(devReport: DevReport?, staleRecords: [FileRecord], screenshots: [ScreenshotSuggestion],
                scan: ScanReport?, fullDiskAccess: Bool, staleDays: Int) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        self.init(
            acessoTotalAoDisco: fullDiskAccess,
            diasParaParado: staleDays,
            dev: (devReport?.items ?? []).map { item in
                DevEntry(id: item.id, categoria: item.category.label, titulo: item.title, detalhe: item.detail,
                         bytes: item.bytes, memoriaBytes: item.memoryBytes, risco: Self.label(item.safety),
                         motivo: item.reason, acao: Self.label(item.action),
                         reversivel: item.action.isReversible)
            },
            arquivosParados: staleRecords.sorted { $0.bytes > $1.bytes }.prefix(Self.fileLimit).map { r in
                FileEntry(id: r.url.path, nome: r.url.lastPathComponent,
                          pasta: DevFormat.tilde(r.url.deletingLastPathComponent(), home: home),
                          tipo: r.kind.label, bytes: r.bytes, ultimoUso: r.lastTouched)
            },
            prints: screenshots.prefix(Self.fileLimit).map { s in
                PrintEntry(id: s.record.url.path, nomeAtual: s.record.url.lastPathComponent,
                           nomeSugerido: s.suggestedName, tema: s.theme)
            },
            espacoPorTipo: (scan?.byKind ?? [:]).sorted { $0.value.bytes > $1.value.bytes }.map {
                KindEntry(tipo: $0.key.label, itens: $0.value.count, bytes: $0.value.bytes)
            }
        )
    }

    static func label(_ safety: DevSafety) -> String {
        switch safety {
        case .safe: "seguro"
        case .review: "revisar"
        case .care: "cuidado"
        }
    }

    static func label(_ action: DevAction) -> String {
        switch action {
        case .trash: "mandar para o Lixo"
        case .removeWorktree: "remover worktree (mantém o branch)"
        case .command(let tool, let args): "comando: \(([tool] + args).joined(separator: " "))"
        case .terminate: "encerrar processo"
        case .none: "nenhuma (só informativo)"
        }
    }

    public func write(to url: URL = AssistantSnapshot.defaultURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    public static func read(from url: URL = AssistantSnapshot.defaultURL) throws -> AssistantSnapshot {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(AssistantSnapshot.self, from: Data(contentsOf: url))
    }
}

/// Um plano que a IA propõe. O app mostra como cartão; nada roda sem o usuário aplicar.
public struct AssistantPlan: Sendable, Equatable {
    public struct Step: Sendable, Equatable {
        public let id: String
        /// "lixo" ou "arquivar" (arquivos parados); ignorado para itens do Dev.
        public let acao: String?
        public let motivo: String?
    }

    public let titulo: String
    public let passos: [Step]

    /// Lê os argumentos da ferramenta `propor_plano`.
    public init?(toolInput: [String: Any]) {
        guard let items = toolInput["itens"] as? [[String: Any]] else { return nil }
        titulo = toolInput["titulo"] as? String ?? "Plano"
        passos = items.compactMap { item in
            guard let id = item["id"] as? String else { return nil }
            return Step(id: id, acao: item["acao"] as? String, motivo: item["motivo"] as? String)
        }
        if passos.isEmpty { return nil }
    }
}
