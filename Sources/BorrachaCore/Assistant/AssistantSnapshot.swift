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
        public var ultimoUso: Date? = nil
        /// O que acontece de verdade ao aplicar a ação, e como desfazer.
        public var oQueAcontece: String? = nil
    }

    /// Uma ação já feita pelo Borracha (o Histórico do app).
    public struct HistoryEntry: Codable, Sendable, Equatable {
        public let quando: Date
        public let tipo: String
        public let descricao: String
        public let bytes: Int64
        public let podeDesfazer: Bool
        public let desfeito: Bool
        public var observacao: String? = nil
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
    public var historico: [HistoryEntry]

    public init(geradoEm: Date = .now, acessoTotalAoDisco: Bool, diasParaParado: Int,
                dev: [DevEntry] = [], arquivosParados: [FileEntry] = [],
                prints: [PrintEntry] = [], espacoPorTipo: [KindEntry] = [],
                historico: [HistoryEntry] = []) {
        self.historico = historico
        self.geradoEm = geradoEm
        self.acessoTotalAoDisco = acessoTotalAoDisco
        self.diasParaParado = diasParaParado
        self.dev = dev
        self.arquivosParados = arquivosParados
        self.prints = prints
        self.espacoPorTipo = espacoPorTipo
    }

    /// Data no fuso do Mac, com o deslocamento no fim (ex.: 2026-10-19T15:53:00-03:00).
    /// Em UTC ("…Z") a IA lê 18:53 como se fosse a hora local.
    public static func localISO(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = timeZone
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    /// Para os JSONs que a IA lê: datas locais com deslocamento, que o `.iso8601` também decodifica.
    public static var localDateEncoding: JSONEncoder.DateEncodingStrategy {
        .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(AssistantSnapshot.localISO(date))
        }
    }

    public static var defaultURL: URL {
        URL.applicationSupportDirectory
            .appending(path: "Borracha", directoryHint: .isDirectory)
            .appending(path: "assistant-state.json")
    }

    /// Limite de arquivos parados e prints no snapshot (os maiores primeiro).
    public static let fileLimit = 300

    public init(devReport: DevReport?, staleRecords: [FileRecord], screenshots: [ScreenshotSuggestion],
                scan: ScanReport?, journal: [JournalEntry] = [], fullDiskAccess: Bool, staleDays: Int) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        self.init(
            acessoTotalAoDisco: fullDiskAccess,
            diasParaParado: staleDays,
            dev: (devReport?.items ?? []).map { item in
                DevEntry(id: item.id, categoria: item.category.label, titulo: item.title, detalhe: item.detail,
                         bytes: item.bytes, memoriaBytes: item.memoryBytes, risco: Self.label(item.safety),
                         motivo: item.reason, acao: Self.label(item.action),
                         reversivel: item.action.isReversible, ultimoUso: item.lastActivity,
                         oQueAcontece: Self.explain(item.action))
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
            },
            historico: journal.prefix(50).map { e in
                let d = Self.describe(e)
                return HistoryEntry(quando: e.date, tipo: d.tipo, descricao: d.descricao, bytes: e.bytes,
                                    podeDesfazer: e.isUndoable && !e.isUndone, desfeito: e.isUndone,
                                    observacao: d.observacao)
            }
        )
    }

    /// O que a ação faz de verdade, em palavras, para a IA responder "posso desfazer?" com certeza.
    static func explain(_ action: DevAction) -> String {
        switch action {
        case .trash:
            "Move para o Lixo do macOS. Dá para desfazer pelo Histórico do Borracha (ou restaurar pelo Finder) enquanto o Lixo não for esvaziado."
        case .removeWorktree:
            "Roda git worktree remove, sem --force: o git recusa se houver alterações não commitadas. O branch é mantido. O git apaga a pasta inteira, então o Borracha antes copia os arquivos que o git ignora e que não se recriam (ex.: .env) para uma cópia de segurança. Desfazer pelo Histórico recria o worktree no mesmo lugar e devolve essa cópia; node_modules e builds não voltam (é preciso reinstalar ou recompilar). Se esses arquivos forem grandes demais para a cópia, o item aparece como Cuidado e o Borracha não remove."
        case .command(let tool, let args):
            "Executa \(([tool] + args).joined(separator: " ")). Não tem desfazer."
        case .terminate:
            "Envia um pedido de encerramento (SIGTERM) ao processo; ele pode fechar sem salvar. Não tem desfazer, mas o app ou servidor pode ser aberto de novo."
        case .none:
            "O Borracha não faz nada com este item; é só informativo."
        }
    }

    static func explainFile(archive: Bool) -> String {
        archive
            ? "Move para ~/Arquivo/AAAA/MM Mês/. Dá para desfazer pelo Histórico (volta ao lugar de origem)."
            : "Move para o Lixo do macOS. Dá para desfazer pelo Histórico (ou restaurar pelo Finder) enquanto o Lixo não for esvaziado."
    }

    static func describe(_ e: JournalEntry) -> (tipo: String, descricao: String, observacao: String?) {
        switch e.kind {
        case .move:
            return ("mover", "Moveu \(e.source.lastPathComponent) para \(e.destination.deletingLastPathComponent().lastPathComponent)", nil)
        case .trash:
            return ("lixo", "Mandou \(e.source.lastPathComponent) para o Lixo", nil)
        case .rename:
            return ("renomear", "Renomeou \(e.source.lastPathComponent) para \(e.destination.lastPathComponent)", nil)
        case .worktreeRemove:
            return ("worktree", e.detail ?? "Removeu um worktree",
                    e.backupPath == nil ? nil : "Os arquivos fora do git foram guardados e voltam no desfazer.")
        case .command:
            return ("comando", e.detail ?? "Executou um comando", "Sem desfazer.")
        case .terminate:
            return ("processo", e.detail ?? "Encerrou um processo", "Sem desfazer.")
        }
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
        encoder.dateEncodingStrategy = Self.localDateEncoding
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
