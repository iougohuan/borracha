import Foundation
import SQLite3

/// De onde vem cada sinal que o Borracha aprende. Cada fonte liga e desliga sozinha.
public enum MemorySource: String, CaseIterable, Codable, Sendable {
    /// O que você aceita, desfaz ou ignora dentro do Borracha.
    case borracha
    /// Arquivos que aparecem, mudam de pasta ou somem em Downloads, Desktop e Documentos.
    case folders
    /// O que vai para o Lixo.
    case trash
    /// Quanto tempo cada app fica em primeiro plano (só o total por dia, nada de janelas ou conteúdo).
    case apps

    public var label: String {
        switch self {
        case .borracha: String(localized: "Suas escolhas no Borracha")
        case .folders: String(localized: "Pastas observadas")
        case .trash: String(localized: "Lixo")
        case .apps: String(localized: "Uso de apps")
        }
    }

    public var detail: String {
        switch self {
        case .borracha: String(localized: "O que você aceita, desfaz ou marca como \"nunca sugerir\".")
        case .folders: String(localized: "Onde você salva e move arquivos em Downloads, Desktop e Documentos: extensão, pasta e site de origem, nunca o conteúdo.")
        case .trash: String(localized: "Quais tipos de arquivo você manda para o Lixo e de que pasta.")
        case .apps: String(localized: "Quanto tempo cada app fica em primeiro plano, somado por dia.")
        }
    }

    public var icon: String {
        switch self {
        case .borracha: "hand.thumbsup"
        case .folders: "folder"
        case .trash: "trash"
        case .apps: "app.badge.checkmark"
        }
    }
}

/// Um sinal a registrar. Só metadados: nunca o nome nem o conteúdo do arquivo.
public struct NewMemoryEvent: Sendable {
    public var date: Date
    public var source: MemorySource
    /// created, moved, trashed, deleted, accepted, undone, ignored…
    public var kind: String
    public var ext: String
    public var folder: String
    public var toFolder: String
    /// Site de onde o arquivo foi baixado (só o domínio).
    public var origin: String
    public var sizeBand: String
    public var detail: String

    public init(date: Date = .now, source: MemorySource, kind: String, ext: String = "", folder: String = "",
                toFolder: String = "", origin: String = "", sizeBand: String = "", detail: String = "") {
        self.date = date
        self.source = source
        self.kind = kind
        self.ext = ext
        self.folder = folder
        self.toFolder = toFolder
        self.origin = origin
        self.sizeBand = sizeBand
        self.detail = detail
    }
}

public struct MemoryEvent: Sendable, Equatable, Identifiable {
    public let id: Int64
    public let date: Date
    public let source: MemorySource
    public let kind: String
    public let ext: String
    public let folder: String
    public let toFolder: String
    public let origin: String
    public let sizeBand: String
    public let detail: String
}

/// Algo que o Borracha aprendeu, em frase legível. A pessoa vê, desliga e apaga.
public struct MemoryRule: Sendable, Equatable, Identifiable {
    public let id: Int64
    /// Identifica a regra, para ela ser atualizada em vez de duplicada.
    public let key: String
    public let kind: String
    public let text: String
    /// Quantas vezes o padrão foi visto.
    public let evidence: Int
    /// 0 a 1.
    public let confidence: Double
    public let enabled: Bool
    public let updated: Date
}

public struct AppUsageDay: Sendable, Equatable {
    public let app: String
    public let seconds: Double
}

public enum MemoryError: Error, LocalizedError, Equatable {
    case sqlite(String)
    case invalidExport

    public var errorDescription: String? {
        switch self {
        case .sqlite(let message): String(localized: "Erro no banco da memória: \(message)")
        case .invalidExport: String(localized: "O arquivo não é uma exportação da memória do Borracha.")
        }
    }
}

/// Banco local da memória (SQLite do próprio macOS, modo WAL). Tudo fica em
/// `~/Library/Application Support/Borracha/memory.sqlite`; nada vai para a rede.
public actor MemoryStore {
    public static var defaultURL: URL {
        // Para testes e capturas de tela: usa um banco à parte, sem tocar na memória real.
        if let path = ProcessInfo.processInfo.environment["BORRACHA_MEMORY_DB"] { return URL(filePath: path) }
        return URL.applicationSupportDirectory
            .appending(path: "Borracha", directoryHint: .isDirectory)
            .appending(path: "memory.sqlite")
    }

    /// Eventos brutos expiram; as regras aprendidas e o uso diário de apps ficam.
    public static let eventRetentionDays = 90

    /// Fecha o banco quando o store some (o `deinit` de um actor não pode tocar no ponteiro).
    private final class Box: @unchecked Sendable {
        let pointer: OpaquePointer
        init(_ pointer: OpaquePointer) { self.pointer = pointer }
        deinit { sqlite3_close(pointer) }
    }

    private let box: Box?
    private var db: OpaquePointer? { box?.pointer }
    private let url: URL

    public init(url: URL = MemoryStore.defaultURL) throws {
        self.url = url
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
              let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? String(localized: "não abriu")
            sqlite3_close(handle)
            throw MemoryError.sqlite(message)
        }
        box = Box(handle)
        try Self.migrate(handle)
        _ = try? Self.run(handle, "DELETE FROM events WHERE ts < ?", [.double(Date.now.timeIntervalSince1970 - Double(Self.eventRetentionDays) * 86_400)])
    }

    // MARK: Esquema

    private static func migrate(_ db: OpaquePointer) throws {
        try exec(db, "PRAGMA journal_mode = WAL")
        let version = try query(db, "PRAGMA user_version", []).first?.first?.int ?? 0
        if version < 1 {
            try exec(db, """
            CREATE TABLE events (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                ts REAL NOT NULL, source TEXT NOT NULL, kind TEXT NOT NULL,
                ext TEXT NOT NULL DEFAULT '', folder TEXT NOT NULL DEFAULT '', to_folder TEXT NOT NULL DEFAULT '',
                origin TEXT NOT NULL DEFAULT '', size_band TEXT NOT NULL DEFAULT '', detail TEXT NOT NULL DEFAULT ''
            );
            CREATE INDEX idx_events_ts ON events(ts);
            CREATE INDEX idx_events_kind ON events(kind, ext);
            CREATE TABLE rules (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                key TEXT NOT NULL UNIQUE, kind TEXT NOT NULL, text TEXT NOT NULL,
                evidence INTEGER NOT NULL, confidence REAL NOT NULL,
                enabled INTEGER NOT NULL DEFAULT 1, updated REAL NOT NULL
            );
            CREATE TABLE app_usage (
                day TEXT NOT NULL, app TEXT NOT NULL, seconds REAL NOT NULL, PRIMARY KEY (day, app)
            );
            CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);
            PRAGMA user_version = 1;
            """)
        }
    }

    // MARK: Preferências

    public func isEnabled(_ source: MemorySource) throws -> Bool {
        try setting("source.\(source.rawValue)") != "off"
    }

    public func setEnabled(_ source: MemorySource, _ enabled: Bool) throws {
        try setSetting("source.\(source.rawValue)", enabled ? "on" : "off")
    }

    public func isPaused() throws -> Bool { try setting("paused") == "on" }
    public func setPaused(_ paused: Bool) throws { try setSetting("paused", paused ? "on" : "off") }

    /// A pessoa já viu o aviso da primeira vez.
    /// Regras automáticas que a pessoa criou ("sempre fazer isso"). Ficam nas configurações, em JSON.
    public func autoRules() throws -> [AutoRule] {
        guard let json = try setting("autoRules"), let data = json.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([AutoRule].self, from: data)) ?? []
    }

    public func setAutoRules(_ rules: [AutoRule]) throws {
        let data = try JSONEncoder().encode(rules)
        try setSetting("autoRules", String(decoding: data, as: UTF8.self))
    }

    /// Temas que a pessoa pediu para nunca mais sugerir (ex.: "Instaladores").
    public func mutedTopics() throws -> Set<String> {
        guard let json = try setting("mutedTopics"), let data = json.data(using: .utf8) else { return [] }
        return Set((try? JSONDecoder().decode([String].self, from: data)) ?? [])
    }

    public func setMutedTopics(_ topics: Set<String>) throws {
        let data = try JSONEncoder().encode(topics.sorted())
        try setSetting("mutedTopics", String(decoding: data, as: UTF8.self))
    }

    public func noticeAcknowledged() throws -> Bool { try setting("noticeAcknowledged") == "yes" }
    public func acknowledgeNotice() throws { try setSetting("noticeAcknowledged", "yes") }

    /// Pastas observadas (padrão: Downloads, Desktop e Documentos).
    public func watchedFolders(home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> [URL] {
        guard let raw = try setting("watched") else {
            return ["Downloads", "Desktop", "Documents"].map { home.appending(path: $0, directoryHint: .isDirectory) }
        }
        return raw.split(separator: "\n").map { URL(filePath: String($0), directoryHint: .isDirectory) }
    }

    public func setWatchedFolders(_ folders: [URL]) throws {
        try setSetting("watched", folders.map(\.path).joined(separator: "\n"))
    }

    /// Caminhos que o próprio Borracha vai mexer: o observador não os conta como hábito da pessoa.
    private var selfInflicted: [String: Date] = [:]

    public func markSelfInflicted(_ urls: [URL], for seconds: TimeInterval = 30) {
        let until = Date.now.addingTimeInterval(seconds)
        for url in urls { selfInflicted[PathGuard.canonical(url).path] = until }
        selfInflicted = selfInflicted.filter { $0.value > .now }
    }

    public func isSelfInflicted(_ path: String) -> Bool {
        guard let until = selfInflicted[PathGuard.canonical(URL(filePath: path)).path] else { return false }
        return until > .now
    }

    /// Pastas que nunca são observadas, além das protegidas.
    public func excludedFolders() throws -> [String] {
        (try setting("excluded") ?? "").split(separator: "\n").map(String.init)
    }

    public func setExcludedFolders(_ folders: [String]) throws {
        try setSetting("excluded", folders.joined(separator: "\n"))
    }

    /// Aprende agora? (não pausado e a fonte ligada)
    public func isLearning(_ source: MemorySource) -> Bool {
        ((try? isPaused()) == false) && ((try? isEnabled(source)) == true)
    }

    private func setting(_ key: String) throws -> String? {
        try Self.query(handle(), "SELECT value FROM settings WHERE key = ?", [.text(key)]).first?.first?.string
    }

    private func setSetting(_ key: String, _ value: String) throws {
        try Self.run(handle(), "INSERT INTO settings(key, value) VALUES(?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                     [.text(key), .text(value)])
    }

    // MARK: Eventos

    /// Registra um evento se a memória não estiver pausada e a fonte estiver ligada.
    @discardableResult
    public func record(_ e: NewMemoryEvent) -> Bool {
        guard isLearning(e.source), let db else { return false }
        return (try? Self.run(db, """
            INSERT INTO events(ts, source, kind, ext, folder, to_folder, origin, size_band, detail)
            VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, [.double(e.date.timeIntervalSince1970), .text(e.source.rawValue), .text(e.kind), .text(e.ext),
                  .text(e.folder), .text(e.toFolder), .text(e.origin), .text(e.sizeBand), .text(e.detail)])) != nil
    }

    public func events(limit: Int = 100, source: MemorySource? = nil) throws -> [MemoryEvent] {
        let rows = try Self.query(handle(), """
            SELECT id, ts, source, kind, ext, folder, to_folder, origin, size_band, detail FROM events
            \(source == nil ? "" : "WHERE source = ?") ORDER BY ts DESC, id DESC LIMIT ?
            """, (source.map { [.text($0.rawValue)] } ?? []) + [.int(Int64(limit))])
        return rows.compactMap { r in
            guard let source = MemorySource(rawValue: r[2].string ?? "") else { return nil }
            return MemoryEvent(id: r[0].int ?? 0, date: Date(timeIntervalSince1970: r[1].double ?? 0), source: source,
                               kind: r[3].string ?? "", ext: r[4].string ?? "", folder: r[5].string ?? "",
                               toFolder: r[6].string ?? "", origin: r[7].string ?? "", sizeBand: r[8].string ?? "",
                               detail: r[9].string ?? "")
        }
    }

    public func eventCounts() throws -> [MemorySource: Int] {
        var result: [MemorySource: Int] = [:]
        for row in try Self.query(handle(), "SELECT source, COUNT(*) FROM events GROUP BY source", []) {
            if let s = MemorySource(rawValue: row[0].string ?? "") { result[s] = Int(row[1].int ?? 0) }
        }
        return result
    }

    // MARK: Uso de apps

    public func addAppUsage(app: String, seconds: Double, day: String) throws {
        guard isLearning(.apps), seconds > 0 else { return }
        try Self.run(handle(), """
            INSERT INTO app_usage(day, app, seconds) VALUES(?, ?, ?)
            ON CONFLICT(day, app) DO UPDATE SET seconds = seconds + excluded.seconds
            """, [.text(day), .text(app), .double(seconds)])
    }

    /// Os apps mais usados nos últimos `days` dias.
    public func topApps(days: Int = 14, limit: Int = 8) throws -> [AppUsageDay] {
        let since = Self.dayString(Date.now.addingTimeInterval(-Double(days) * 86_400))
        return try Self.query(handle(), """
            SELECT app, SUM(seconds) FROM app_usage WHERE day >= ? GROUP BY app ORDER BY SUM(seconds) DESC LIMIT ?
            """, [.text(since), .int(Int64(limit))]).map { AppUsageDay(app: $0[0].string ?? "", seconds: $0[1].double ?? 0) }
    }

    public static func dayString(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    // MARK: Regras

    public func rules() throws -> [MemoryRule] {
        try Self.query(handle(), "SELECT id, key, kind, text, evidence, confidence, enabled, updated FROM rules ORDER BY confidence DESC, evidence DESC", [])
            .map { r in
                MemoryRule(id: r[0].int ?? 0, key: r[1].string ?? "", kind: r[2].string ?? "", text: r[3].string ?? "",
                           evidence: Int(r[4].int ?? 0), confidence: r[5].double ?? 0, enabled: (r[6].int ?? 1) != 0,
                           updated: Date(timeIntervalSince1970: r[7].double ?? 0))
            }
    }

    /// Cria ou atualiza uma regra pela chave, mantendo se a pessoa a desligou.
    public func upsertRule(key: String, kind: String, text: String, evidence: Int, confidence: Double) throws {
        try Self.run(handle(), """
            INSERT INTO rules(key, kind, text, evidence, confidence, enabled, updated) VALUES(?, ?, ?, ?, ?, 1, ?)
            ON CONFLICT(key) DO UPDATE SET text = excluded.text, evidence = excluded.evidence,
                confidence = excluded.confidence, updated = excluded.updated
            """, [.text(key), .text(kind), .text(text), .int(Int64(evidence)), .double(confidence),
                  .double(Date.now.timeIntervalSince1970)])
    }

    public func setRuleEnabled(_ id: Int64, _ enabled: Bool) throws {
        try Self.run(handle(), "UPDATE rules SET enabled = ? WHERE id = ?", [.int(enabled ? 1 : 0), .int(id)])
    }

    public func deleteRule(_ id: Int64) throws {
        try Self.run(handle(), "DELETE FROM rules WHERE id = ?", [.int(id)])
    }

    // MARK: Exportar, importar, esquecer

    /// Tudo o que a memória guarda, em JSON legível.
    public func exportJSON() throws -> Data {
        let events = try self.events(limit: 1_000_000).map { e -> [String: Any] in
            ["date": ISO8601DateFormatter().string(from: e.date), "source": e.source.rawValue, "kind": e.kind, "ext": e.ext,
             "folder": e.folder, "toFolder": e.toFolder, "origin": e.origin, "sizeBand": e.sizeBand, "detail": e.detail]
        }
        let rules = try self.rules().map { r -> [String: Any] in
            ["key": r.key, "kind": r.kind, "text": r.text, "evidence": r.evidence, "confidence": r.confidence, "enabled": r.enabled]
        }
        let usage = try Self.query(handle(), "SELECT day, app, seconds FROM app_usage ORDER BY day", [])
            .map { ["day": $0[0].string ?? "", "app": $0[1].string ?? "", "seconds": $0[2].double ?? 0] as [String: Any] }
        let sources = Dictionary(uniqueKeysWithValues: try MemorySource.allCases.map { ($0.rawValue, try isEnabled($0)) })
        let object: [String: Any] = [
            "app": "Borracha", "version": 1, "exportedAt": ISO8601DateFormatter().string(from: .now),
            "paused": try isPaused(), "sources": sources, "rules": rules, "events": events, "appUsage": usage,
        ]
        return try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    /// Junta uma exportação à memória atual (regras por chave; eventos e uso somados).
    @discardableResult
    public func importJSON(_ data: Data) throws -> Int {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["app"] as? String == "Borracha", object["version"] as? Int == 1 else { throw MemoryError.invalidExport }
        let db = try handle()
        var imported = 0
        let iso = ISO8601DateFormatter()
        for e in object["events"] as? [[String: Any]] ?? [] {
            guard let date = (e["date"] as? String).flatMap(iso.date(from:)), let source = e["source"] as? String,
                  MemorySource(rawValue: source) != nil, let kind = e["kind"] as? String else { continue }
            try Self.run(db, """
                INSERT INTO events(ts, source, kind, ext, folder, to_folder, origin, size_band, detail)
                VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, [.double(date.timeIntervalSince1970), .text(source), .text(kind), .text(e["ext"] as? String ?? ""),
                      .text(e["folder"] as? String ?? ""), .text(e["toFolder"] as? String ?? ""),
                      .text(e["origin"] as? String ?? ""), .text(e["sizeBand"] as? String ?? ""), .text(e["detail"] as? String ?? "")])
            imported += 1
        }
        for r in object["rules"] as? [[String: Any]] ?? [] {
            guard let key = r["key"] as? String, let text = r["text"] as? String else { continue }
            try upsertRule(key: key, kind: r["kind"] as? String ?? "", text: text,
                           evidence: r["evidence"] as? Int ?? 1, confidence: r["confidence"] as? Double ?? 0.3)
            imported += 1
        }
        for u in object["appUsage"] as? [[String: Any]] ?? [] {
            guard let day = u["day"] as? String, let app = u["app"] as? String, let seconds = u["seconds"] as? Double else { continue }
            try Self.run(db, """
                INSERT INTO app_usage(day, app, seconds) VALUES(?, ?, ?)
                ON CONFLICT(day, app) DO UPDATE SET seconds = MAX(seconds, excluded.seconds)
                """, [.text(day), .text(app), .double(seconds)])
            imported += 1
        }
        return imported
    }

    /// Apaga tudo o que foi aprendido. As preferências (fontes, pausa) ficam.
    public func forgetAll() throws {
        let db = try handle()
        try Self.exec(db, "DELETE FROM events; DELETE FROM rules; DELETE FROM app_usage; DELETE FROM settings WHERE key IN ('autoRules', 'mutedTopics');")
        try Self.exec(db, "VACUUM")
    }

    /// Tamanho do arquivo do banco em bytes.
    public func fileSize() -> Int64 {
        let keys: [URLResourceKey] = [.fileSizeKey]
        let sizes = ["", "-wal", "-shm"].compactMap {
            try? URL(filePath: url.path + $0).resourceValues(forKeys: Set(keys)).fileSize
        }
        return Int64(sizes.reduce(0, +))
    }

    // MARK: SQLite

    enum Value {
        case int(Int64), double(Double), text(String), null

        var int: Int64? { if case .int(let v) = self { v } else { nil } }
        var double: Double? { switch self { case .double(let v): v; case .int(let v): Double(v); default: nil } }
        var string: String? { if case .text(let v) = self { v } else { nil } }
    }

    func handle() throws -> OpaquePointer {
        guard let db else { throw MemoryError.sqlite(String(localized: "banco fechado")) }
        return db
    }

    static func exec(_ db: OpaquePointer, _ sql: String) throws {
        var error: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(db, sql, nil, nil, &error) == SQLITE_OK else {
            let message = error.map { String(cString: $0) } ?? String(localized: "erro")
            sqlite3_free(error)
            throw MemoryError.sqlite(message)
        }
    }

    @discardableResult
    static func run(_ db: OpaquePointer, _ sql: String, _ params: [Value]) throws -> Int {
        _ = try query(db, sql, params)
        return Int(sqlite3_changes(db))
    }

    static func query(_ db: OpaquePointer, _ sql: String, _ params: [Value]) throws -> [[Value]] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw MemoryError.sqlite(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in params.enumerated() {
            let i = Int32(index + 1)
            switch value {
            case .int(let v): sqlite3_bind_int64(statement, i, v)
            case .double(let v): sqlite3_bind_double(statement, i, v)
            case .text(let v): sqlite3_bind_text(statement, i, v, -1, transient)
            case .null: sqlite3_bind_null(statement, i)
            }
        }
        var rows: [[Value]] = []
        while true {
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { break }
            guard status == SQLITE_ROW else { throw MemoryError.sqlite(String(cString: sqlite3_errmsg(db))) }
            rows.append((0..<sqlite3_column_count(statement)).map { column in
                switch sqlite3_column_type(statement, column) {
                case SQLITE_INTEGER: .int(sqlite3_column_int64(statement, column))
                case SQLITE_FLOAT: .double(sqlite3_column_double(statement, column))
                case SQLITE_TEXT: .text(String(cString: sqlite3_column_text(statement, column)))
                default: .null
                }
            })
        }
        return rows
    }
}
