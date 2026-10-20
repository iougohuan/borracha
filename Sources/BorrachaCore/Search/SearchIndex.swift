import Foundation
import SQLite3

/// O que o índice guarda de um arquivo. `content` é só o começo do texto (para a busca) e fica neste Mac.
public struct IndexedDocument: Sendable, Equatable {
    public var path: String
    public var name: String
    /// Pasta com `~` (ex.: `~/Downloads`).
    public var folder: String
    public var ext: String
    public var kind: FileKind
    public var bytes: Int64
    public var modified: Date?
    public var label: String?
    public var content: String?
    public var vector: TextVector?

    public init(path: String, name: String, folder: String, ext: String, kind: FileKind, bytes: Int64,
                modified: Date?, label: String? = nil, content: String? = nil, vector: TextVector? = nil) {
        self.path = path; self.name = name; self.folder = folder; self.ext = ext; self.kind = kind
        self.bytes = bytes; self.modified = modified; self.label = label; self.content = content; self.vector = vector
    }
}

public struct SearchHit: Sendable, Equatable, Identifiable {
    public enum Reason: String, Sendable {
        case name = "nome", content = "conteúdo", meaning = "parecido"

        /// Texto para a interface; o `rawValue` (em português) segue para o assistente e o índice.
        public var label: String {
            switch self {
            case .name: String(localized: "nome")
            case .content: String(localized: "conteúdo")
            case .meaning: String(localized: "parecido")
            }
        }
    }

    /// `label` (categoria em português guardada no índice) no idioma atual.
    public var localizedLabel: String? { label.map(ContentLabel.Category.localizedName(forStored:)) }
    public var id: String { path }
    public let path: String
    public let name: String
    public let folder: String
    public let kind: FileKind
    public let bytes: Int64
    public let modified: Date?
    public let label: String?
    public let score: Double
    public let reasons: [Reason]
    /// Trecho do conteúdo em volta do achado (só para mostrar na tela, nunca para IA na nuvem).
    public let snippet: String?
}

/// Índice de busca local: SQLite com FTS5 (palavras, com prefixo e sem acento) e vetores de sentido.
/// Fica em `~/Library/Application Support/Borracha/index.sqlite` e pode ser apagado a qualquer momento.
public final class SearchIndex: @unchecked Sendable {
    public static var defaultURL: URL {
        if let path = ProcessInfo.processInfo.environment["BORRACHA_INDEX_DB"] { return URL(filePath: path) }
        return URL.applicationSupportDirectory
            .appending(path: "Borracha", directoryHint: .isDirectory)
            .appending(path: "index.sqlite")
    }

    private let url: URL
    private let db: OpaquePointer
    private let lock = NSLock()
    private var vectors: [Int64: TextVector]?

    public init(url: URL = SearchIndex.defaultURL) throws {
        self.url = url
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
              let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? String(localized: "não abriu")
            sqlite3_close(handle)
            throw MemoryError.sqlite(message)
        }
        db = handle
        try MemoryStore.exec(db, "PRAGMA journal_mode = WAL")
        let version = try MemoryStore.query(db, "PRAGMA user_version", []).first?.first?.int ?? 0
        if version < 1 {
            try MemoryStore.exec(db, """
            CREATE TABLE files (
                id INTEGER PRIMARY KEY AUTOINCREMENT, path TEXT NOT NULL UNIQUE, name TEXT NOT NULL, folder TEXT NOT NULL,
                ext TEXT NOT NULL, kind TEXT NOT NULL, bytes INTEGER NOT NULL, modified REAL, label TEXT, vec TEXT
            );
            CREATE VIRTUAL TABLE fts USING fts5(name, folder, label, content, tokenize = 'unicode61 remove_diacritics 2');
            PRAGMA user_version = 1;
            """)
        }
    }

    deinit { sqlite3_close(db) }

    // MARK: Escrita

    /// `true` se o arquivo ainda não está no índice ou mudou desde a última leitura.
    public func needsUpdate(path: String, modified: Date?) -> Bool {
        lock.withLock {
            let rows = try? MemoryStore.query(db, "SELECT modified FROM files WHERE path = ?", [.text(path)])
            guard let row = rows?.first else { return true }
            return Int64(row[0].double ?? 0) != Int64(modified?.timeIntervalSince1970 ?? 0)
        }
    }

    public func upsert(_ doc: IndexedDocument) throws {
        try lock.withLock {
            try MemoryStore.exec(db, "BEGIN")
            do {
                if let old = try MemoryStore.query(db, "SELECT id FROM files WHERE path = ?", [.text(doc.path)]).first?[0].int {
                    try MemoryStore.run(db, "DELETE FROM fts WHERE rowid = ?", [.int(old)])
                    try MemoryStore.run(db, "DELETE FROM files WHERE id = ?", [.int(old)])
                    vectors?[old] = nil
                }
                try MemoryStore.run(db, """
                    INSERT INTO files(path, name, folder, ext, kind, bytes, modified, label, vec) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """, [.text(doc.path), .text(doc.name), .text(doc.folder), .text(doc.ext), .text(doc.kind.rawValue),
                          .int(doc.bytes), doc.modified.map { .double($0.timeIntervalSince1970) } ?? .null,
                          doc.label.map { .text($0) } ?? .null, doc.vector.map { .text($0.encoded) } ?? .null])
                let id = sqlite3_last_insert_rowid(db)
                try MemoryStore.run(db, "INSERT INTO fts(rowid, name, folder, label, content) VALUES(?, ?, ?, ?, ?)",
                                    [.int(id), .text(doc.name), .text(doc.folder), .text(doc.label ?? ""), .text(doc.content ?? "")])
                vectors?[id] = doc.vector
                try MemoryStore.exec(db, "COMMIT")
            } catch {
                try? MemoryStore.exec(db, "ROLLBACK")
                throw error
            }
        }
    }

    /// Tira do índice o que não existe mais (`keeping` = caminhos que continuam valendo).
    @discardableResult
    public func prune(keeping paths: Set<String>, under roots: [String]) throws -> Int {
        try lock.withLock {
            let all = try MemoryStore.query(db, "SELECT id, path FROM files", [])
            var removed = 0
            for row in all {
                guard let id = row[0].int, let path = row[1].string,
                      roots.contains(where: { path.hasPrefix($0 + "/") }), !paths.contains(path) else { continue }
                try MemoryStore.run(db, "DELETE FROM fts WHERE rowid = ?", [.int(id)])
                try MemoryStore.run(db, "DELETE FROM files WHERE id = ?", [.int(id)])
                vectors?[id] = nil
                removed += 1
            }
            return removed
        }
    }

    public func clear() throws {
        try lock.withLock {
            try MemoryStore.exec(db, "DELETE FROM fts; DELETE FROM files;")
            try MemoryStore.exec(db, "VACUUM")
            vectors = [:]
        }
    }

    // MARK: Leitura

    public func count() -> Int {
        lock.withLock { Int((try? MemoryStore.query(db, "SELECT COUNT(*) FROM files", []).first?.first?.int) ?? 0) }
    }

    public func fileSize() -> Int64 {
        let sizes = ["", "-wal", "-shm"].compactMap { try? URL(filePath: url.path + $0).resourceValues(forKeys: [.fileSizeKey]).fileSize }
        return Int64(sizes.reduce(0, +))
    }

    public func search(_ query: ParsedQuery, limit: Int = 20, now: Date = .now) -> [SearchHit] {
        lock.withLock { (try? searchLocked(query, limit: limit, now: now)) ?? [] }
    }

    public func search(_ text: String, limit: Int = 20, now: Date = .now) -> [SearchHit] {
        search(QueryParser.parse(text, now: now), limit: limit, now: now)
    }

    private struct Row {
        var id: Int64; var path: String; var name: String; var folder: String; var ext: String; var kind: FileKind
        var bytes: Int64; var modified: Date?; var label: String?
    }

    private func searchLocked(_ q: ParsedQuery, limit: Int, now: Date) throws -> [SearchHit] {
        guard !q.isEmpty else { return [] }
        var scores: [Int64: Double] = [:]
        var reasons: [Int64: Set<SearchHit.Reason>] = [:]
        var snippets: [Int64: String] = [:]

        // 1) Palavras (FTS5): todas as palavras; se nada vier, qualquer uma.
        if !q.terms.isEmpty {
            for joiner in [" AND ", " OR "] {
                let match = q.terms.map { "\"\($0.replacingOccurrences(of: "\"", with: ""))\"*" }.joined(separator: joiner)
                let rows = try MemoryStore.query(db, """
                    SELECT rowid, bm25(fts, 6.0, 1.0, 2.0, 1.0),
                           snippet(fts, 3, '', '', '…', 12), highlight(fts, 0, '[', ']'), highlight(fts, 1, '[', ']')
                    FROM fts WHERE fts MATCH ? ORDER BY bm25(fts, 6.0, 1.0, 2.0, 1.0) LIMIT 300
                    """, [.text(match)])
                for row in rows {
                    guard let id = row[0].int, let rank = row[1].double else { continue }
                    // bm25 do SQLite vem negativo: quanto mais negativo, melhor.
                    scores[id, default: 0] += (joiner == " AND " ? 1.0 : 0.5) + min(1, max(0, -rank) / 8) * 0.5
                    let inName = (row[3].string ?? "").contains("[") || (row[4].string ?? "").contains("[")
                    if inName { scores[id, default: 0] += 0.5 }
                    reasons[id, default: []].insert(inName ? .name : .content)
                    if let s = row[2].string, !s.isEmpty, !inName { snippets[id] = s }
                }
                if !scores.isEmpty { break }
            }
        }

        // 2) Sentido: vetores do mesmo idioma da pergunta.
        if q.semanticText.contains(where: \.isLetter), let queryVector = LocalEmbedder.vector(for: q.semanticText) {
            for (id, vector) in try loadVectors() {
                let sim = queryVector.similarity(to: vector)
                guard sim >= 0.45 else { continue }
                scores[id, default: 0] += (sim - 0.4) * 1.6
                reasons[id, default: []].insert(.meaning)
            }
        }

        // Só filtros (ex.: "pdfs da semana passada"): lista os mais recentes.
        if q.terms.isEmpty {
            let rows = try MemoryStore.query(db, "SELECT id FROM files ORDER BY modified DESC LIMIT 400", [])
            for row in rows { if let id = row[0].int { scores[id, default: 0] += 0.5 } }
        }

        guard !scores.isEmpty else { return [] }
        let ids = scores.keys.map(String.init).joined(separator: ",")
        let rows = try MemoryStore.query(db,
            "SELECT id, path, name, folder, ext, kind, bytes, modified, label FROM files WHERE id IN (\(ids))", [])
        var hits: [SearchHit] = []
        for r in rows {
            guard let id = r[0].int else { continue }
            let row = Row(id: id, path: r[1].string ?? "", name: r[2].string ?? "", folder: r[3].string ?? "",
                          ext: r[4].string ?? "", kind: FileKind(rawValue: r[5].string ?? "") ?? .other, bytes: r[6].int ?? 0,
                          modified: r[7].double.map { Date(timeIntervalSince1970: $0) }, label: r[8].string)
            if !q.kinds.isEmpty || !q.extensions.isEmpty {
                guard q.kinds.contains(row.kind) || q.extensions.contains(row.ext) else { continue }
            }
            if let range = q.dateRange { guard let m = row.modified, range.contains(m) else { continue } }
            var score = scores[id] ?? 0
            if row.kind == .code { score -= 0.3 } // arquivos de projeto cobrem tudo; ficam atrás de documentos
            if let m = row.modified { score += max(0, 0.15 - now.timeIntervalSince(m) / (365 * 86_400) * 0.15) }
            hits.append(SearchHit(path: row.path, name: row.name, folder: row.folder, kind: row.kind, bytes: row.bytes,
                                  modified: row.modified, label: row.label, score: score,
                                  reasons: [.name, .content, .meaning].filter { reasons[id]?.contains($0) == true },
                                  snippet: snippets[id]))
        }
        return Array(hits.sorted { $0.score > $1.score }.prefix(limit))
    }

    private func loadVectors() throws -> [Int64: TextVector] {
        if let vectors { return vectors }
        var loaded: [Int64: TextVector] = [:]
        for row in try MemoryStore.query(db, "SELECT id, vec FROM files WHERE vec IS NOT NULL", []) {
            if let id = row[0].int, let text = row[1].string, let vector = TextVector(encoded: text) { loaded[id] = vector }
        }
        vectors = loaded
        return loaded
    }
}
