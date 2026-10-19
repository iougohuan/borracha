import Foundation

public struct JournalEntry: Codable, Sendable, Identifiable, Equatable {
    public enum Kind: String, Codable, Sendable {
        /// Moveu para outra pasta (ex.: arquivo por data). Desfazer = mover de volta.
        case move
        /// Mandou para o Lixo. Desfazer = tirar do Lixo para o lugar original.
        case trash
        /// Trocou o nome (e talvez a pasta, ex.: organizar prints). Desfazer = voltar nome e lugar.
        case rename
    }

    public let id: UUID
    public let date: Date
    public let kind: Kind
    public let source: URL
    public let destination: URL
    public let bytes: Int64
    public var undoneAt: Date?

    public var isUndone: Bool { undoneAt != nil }
}

/// Registro persistente de tudo que o Borracha fez no disco.
/// Fica em `~/Library/Application Support/Borracha/journal.json`.
public actor ActionJournal {
    public static var defaultURL: URL {
        URL.applicationSupportDirectory
            .appending(path: "Borracha", directoryHint: .isDirectory)
            .appending(path: "journal.json")
    }

    private let fileURL: URL
    private var cache: [JournalEntry]?

    public init(fileURL: URL = ActionJournal.defaultURL) {
        self.fileURL = fileURL
    }

    public func entries() throws -> [JournalEntry] {
        if let cache { return cache }
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        let data = try Data(contentsOf: fileURL)
        let loaded = try Self.decoder.decode([JournalEntry].self, from: data)
        cache = loaded
        return loaded
    }

    func append(_ entry: JournalEntry) throws {
        var all = try entries()
        all.insert(entry, at: 0)
        try save(all)
    }

    func markUndone(_ id: UUID, at date: Date = .now) throws {
        var all = try entries()
        guard let i = all.firstIndex(where: { $0.id == id }) else { return }
        all[i].undoneAt = date
        try save(all)
    }

    private func save(_ all: [JournalEntry]) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Self.encoder.encode(all).write(to: fileURL, options: .atomic)
        cache = all
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
