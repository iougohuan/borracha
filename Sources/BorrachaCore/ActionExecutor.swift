import Foundation

/// Único lugar do app que altera o disco. Toda ação passa pelo `PathGuard`
/// e fica registrada no `ActionJournal`, para poder ser desfeita.
/// Nunca apaga de verdade: o mais destrutivo que faz é mandar para o Lixo.
public actor ActionExecutor {
    public enum ExecutorError: Error, LocalizedError, Equatable {
        case missing(String)
        case alreadyUndone
        case originalOccupied(String)
        case invalidName(String)

        public var errorDescription: String? {
            switch self {
            case .missing(let p): "O item não está mais em \(p)."
            case .alreadyUndone: "Esta ação já foi desfeita."
            case .originalOccupied(let p): "Já existe outro item no local original: \(p)"
            case .invalidName(let n): "Nome inválido: \(n)"
            }
        }
    }

    public let pathGuard: PathGuard
    public let journal: ActionJournal

    public init(pathGuard: PathGuard = PathGuard(), journal: ActionJournal = ActionJournal()) {
        self.pathGuard = pathGuard
        self.journal = journal
    }

    /// Move `source` para dentro da pasta `directory`, criando-a se preciso.
    /// Se o nome já existir lá, acrescenta " 2", " 3"…
    @discardableResult
    public func move(_ source: URL, into directory: URL) async throws -> JournalEntry {
        try pathGuard.check(source)
        let target = Self.uniqueURL(for: source.lastPathComponent, in: directory)
        try pathGuard.check(target)
        let bytes = Self.size(of: source)

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: source, to: target)

        let entry = JournalEntry(id: UUID(), date: .now, kind: .move, source: source,
                                 destination: target, bytes: bytes)
        try await journal.append(entry)
        return entry
    }

    /// Dá um novo nome a `source`. Se `directory` vier, também muda de pasta
    /// (renomear e arquivar viram uma entrada só, desfeita de uma vez).
    /// Se o nome já existir no destino, acrescenta " 2", " 3"…
    @discardableResult
    public func rename(_ source: URL, to newName: String, in directory: URL? = nil) async throws -> JournalEntry {
        guard !newName.isEmpty, !newName.contains("/"), !newName.contains(":"),
              newName != ".", newName != "..", !newName.hasPrefix(".") else {
            throw ExecutorError.invalidName(newName)
        }
        try pathGuard.check(source)
        let folder = directory ?? source.deletingLastPathComponent()
        // Mesmo nome na mesma pasta: nada a fazer (e nada a desfazer).
        if newName == source.lastPathComponent,
           folder.standardizedFileURL == source.deletingLastPathComponent().standardizedFileURL {
            throw ExecutorError.invalidName(newName)
        }
        let target = Self.uniqueURL(for: newName, in: folder)
        try pathGuard.check(target)
        let bytes = Self.size(of: source)

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: source, to: target)

        let entry = JournalEntry(id: UUID(), date: .now, kind: .rename, source: source,
                                 destination: target, bytes: bytes)
        try await journal.append(entry)
        return entry
    }

    @discardableResult
    public func trash(_ source: URL) async throws -> JournalEntry {
        try pathGuard.check(source)
        let bytes = Self.size(of: source)

        var resulting: NSURL?
        try FileManager.default.trashItem(at: source, resultingItemURL: &resulting)

        let entry = JournalEntry(id: UUID(), date: .now, kind: .trash, source: source,
                                 destination: (resulting as URL?) ?? source, bytes: bytes)
        try await journal.append(entry)
        return entry
    }

    /// Devolve o item ao lugar original.
    public func undo(_ entry: JournalEntry) async throws {
        guard !entry.isUndone else { throw ExecutorError.alreadyUndone }
        let fm = FileManager.default
        guard fm.fileExists(atPath: entry.destination.path) else {
            throw ExecutorError.missing(entry.destination.path)
        }
        guard !fm.fileExists(atPath: entry.source.path) else {
            throw ExecutorError.originalOccupied(entry.source.path)
        }
        // O destino de um item no Lixo fica em ~/.Trash, que o guard bloqueia
        // para ações novas; para desfazer, só o local original precisa ser válido.
        try pathGuard.check(entry.source)

        try fm.createDirectory(at: entry.source.deletingLastPathComponent(),
                               withIntermediateDirectories: true)
        try fm.moveItem(at: entry.destination, to: entry.source)
        try await journal.markUndone(entry.id)
    }

    static func uniqueURL(for name: String, in directory: URL) -> URL {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = directory.appending(path: name)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let numbered = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
            candidate = directory.appending(path: numbered)
            n += 1
        }
        return candidate
    }

    static func size(of url: URL) -> Int64 {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if isDir.boolValue { return Scanner.directorySize(url) }
        let v = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey])
        return Int64(v?.totalFileAllocatedSize ?? v?.fileAllocatedSize ?? 0)
    }
}
