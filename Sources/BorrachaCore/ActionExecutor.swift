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
        case notUndoable
        case toolNotAllowed(String)
        case commandFailed(String)
        case protectedProcess(Int32)
        case backupTooLarge(String)

        public var errorDescription: String? {
            switch self {
            case .missing(let p): String(localized: "O item não está mais em \(p).")
            case .alreadyUndone: String(localized: "Esta ação já foi desfeita.")
            case .originalOccupied(let p): String(localized: "Já existe outro item no local original: \(p)")
            case .invalidName(let n): String(localized: "Nome inválido: \(n)")
            case .notUndoable: String(localized: "Esta ação não pode ser desfeita.")
            case .toolNotAllowed(let t): String(localized: "O Borracha não executa \(t).")
            case .commandFailed(let msg): String(localized: "O comando falhou: \(msg)")
            case .protectedProcess(let pid): String(localized: "O processo \(Int(pid)) não pode ser encerrado pelo Borracha.")
            case .backupTooLarge(let files): String(localized: "O worktree tem arquivos fora do git grandes demais para guardar (\(files)). Nada foi removido.")
            }
        }
    }

    /// As únicas ferramentas que o executor roda. Os argumentos vêm dos probes,
    /// nunca de texto livre (nem da IA, quando ela entrar).
    public static let allowedTools: Set<String> = ["git", "xcrun", "docker"]

    public let pathGuard: PathGuard
    public let journal: ActionJournal
    /// Onde ficam as cópias dos arquivos fora do git de worktrees removidos.
    public let backupRoot: URL
    /// Memória local: guarda o que a pessoa aceita e desfaz, e avisa o observador do que é obra do próprio Borracha.
    public let memory: MemoryStore?

    public static var defaultBackupRoot: URL {
        URL.applicationSupportDirectory.appending(path: "Borracha/backups", directoryHint: .isDirectory)
    }

    public init(pathGuard: PathGuard = PathGuard(), journal: ActionJournal = ActionJournal(),
                backupRoot: URL = ActionExecutor.defaultBackupRoot, memory: MemoryStore? = nil) {
        self.pathGuard = pathGuard
        self.journal = journal
        self.backupRoot = backupRoot
        self.memory = memory
    }

    /// Registra na memória uma ação aceita (ou desfeita). Só tipo de arquivo e pasta, nunca o nome.
    private func remember(_ kind: String, _ entry: JournalEntry) async {
        guard let memory else { return }
        let fileAction: Bool
        let label: String
        switch entry.kind {
        case .move: (fileAction, label) = (true, "arquivar")
        case .trash: (fileAction, label) = (true, "lixo")
        case .rename: (fileAction, label) = (true, "renomear")
        case .worktreeRemove: (fileAction, label) = (false, "worktree")
        case .command: (fileAction, label) = (false, "comando")
        case .terminate: (fileAction, label) = (false, "processo")
        }
        await memory.record(NewMemoryEvent(
            source: .borracha, kind: kind,
            ext: fileAction ? entry.source.pathExtension.lowercased() : "",
            folder: fileAction ? DevFormat.tilde(PathGuard.canonical(entry.source.deletingLastPathComponent()), home: pathGuard.home) : "",
            sizeBand: MemoryObserver.sizeBand(entry.bytes), detail: label))
    }

    /// Move `source` para dentro da pasta `directory`, criando-a se preciso.
    /// Se o nome já existir lá, acrescenta " 2", " 3"…
    @discardableResult
    public func move(_ source: URL, into directory: URL, automaticTag: String? = nil) async throws -> JournalEntry {
        try pathGuard.check(source)
        let target = Self.uniqueURL(for: source.lastPathComponent, in: directory)
        try pathGuard.check(target)
        let bytes = Self.size(of: source)

        await memory?.markSelfInflicted([source, target])
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: source, to: target)

        let entry = JournalEntry(id: UUID(), date: .now, kind: .move, source: source,
                                 destination: target, bytes: bytes, detail: automaticTag)
        try await journal.append(entry)
        await remember(automaticTag == nil ? "accepted" : "auto", entry)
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

        await memory?.markSelfInflicted([source, target])
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: source, to: target)

        let entry = JournalEntry(id: UUID(), date: .now, kind: .rename, source: source,
                                 destination: target, bytes: bytes)
        try await journal.append(entry)
        await remember("accepted", entry)
        return entry
    }

    @discardableResult
    public func trash(_ source: URL, automaticTag: String? = nil) async throws -> JournalEntry {
        try pathGuard.check(source)
        let bytes = Self.size(of: source)

        await memory?.markSelfInflicted([source])
        var resulting: NSURL?
        try FileManager.default.trashItem(at: source, resultingItemURL: &resulting)
        if let trashed = resulting as URL? { await memory?.markSelfInflicted([trashed]) }

        let entry = JournalEntry(id: UUID(), date: .now, kind: .trash, source: source,
                                 destination: (resulting as URL?) ?? source, bytes: bytes, detail: automaticTag)
        try await journal.append(entry)
        await remember(automaticTag == nil ? "accepted" : "auto", entry)
        return entry
    }

    /// `git worktree remove` sem `--force`: o git recusa se houver alterações.
    /// O branch não é apagado, então dá para recriar o worktree depois.
    @discardableResult
    public func removeWorktree(repo: URL, path: URL, ref: String, isBranch: Bool) async throws -> JournalEntry {
        try pathGuard.check(path)
        let bytes = Self.size(of: path)
        let git = try Shell.require("git")

        // `git worktree remove` apaga também o que o git ignora (ex.: .env). Guarda uma cópia
        // do que não se recria sozinho; se não couber, não remove nada.
        let id = UUID()
        let inventory = await WorktreeBackup.inventory(of: path)
        var backup: URL?
        if !inventory.isEmpty {
            guard inventory.fitsBackup else { throw ExecutorError.backupTooLarge(inventory.summary) }
            let folder = backupRoot.appending(path: id.uuidString, directoryHint: .isDirectory)
            do {
                try WorktreeBackup.copy(inventory.entries, from: path, to: folder)
            } catch {
                try? FileManager.default.removeItem(at: folder)
                throw ExecutorError.commandFailed(String(localized: "Não foi possível guardar a cópia de segurança: \(error.localizedDescription)"))
            }
            backup = folder
        }

        let r = try await Shell.run(git, ["-C", repo.path, "worktree", "remove", path.path])
        guard r.ok else {
            if let backup { try? FileManager.default.removeItem(at: backup) }
            throw ExecutorError.commandFailed(r.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        var detail = "git worktree remove · \(isBranch ? ref : String(ref.prefix(8)))"
        if !inventory.isEmpty { detail += " · guardou \(inventory.summary)" }
        let entry = JournalEntry(id: id, date: .now, kind: .worktreeRemove, source: path,
                                 destination: repo, bytes: bytes, gitRef: ref, gitRefIsBranch: isBranch,
                                 detail: detail, backupPath: backup)
        try await journal.append(entry)
        await remember("accepted", entry)
        return entry
    }

    /// Roda um comando de uma ferramenta permitida (simctl, docker prune, git prune).
    @discardableResult
    public func runCommand(tool: String, arguments: [String], bytes: Int64 = 0) async throws -> JournalEntry {
        guard Self.allowedTools.contains(tool) else { throw ExecutorError.toolNotAllowed(tool) }
        let executable = try Shell.require(tool)
        let r = try await Shell.run(executable, arguments, timeout: 600)
        guard r.ok else { throw ExecutorError.commandFailed(r.stderr.trimmingCharacters(in: .whitespacesAndNewlines)) }

        let entry = JournalEntry(id: UUID(), date: .now, kind: .command, source: executable,
                                 destination: executable, bytes: bytes,
                                 detail: ([tool] + arguments).joined(separator: " "))
        try await journal.append(entry)
        await remember("accepted", entry)
        return entry
    }

    /// Pede (SIGTERM) para um processo do usuário encerrar.
    @discardableResult
    public func terminate(pid: Int32, name: String, memoryBytes: Int64 = 0) async throws -> JournalEntry {
        guard pid > 1, pid != getpid() else { throw ExecutorError.protectedProcess(pid) }
        guard kill(pid, SIGTERM) == 0 else {
            throw ExecutorError.commandFailed(String(cString: strerror(errno)))
        }
        let url = URL(filePath: "/dev/null")
        let entry = JournalEntry(id: UUID(), date: .now, kind: .terminate, source: url,
                                 destination: url, bytes: memoryBytes, detail: "\(name) (pid \(pid))")
        try await journal.append(entry)
        await remember("accepted", entry)
        return entry
    }

    /// Desfaz uma ação, se ela for reversível.
    public func undo(_ entry: JournalEntry) async throws {
        guard !entry.isUndone else { throw ExecutorError.alreadyUndone }
        await memory?.markSelfInflicted([entry.source, entry.destination])
        switch entry.kind {
        case .move, .trash, .rename: try await undoFileMove(entry)
        case .worktreeRemove: try await undoWorktreeRemove(entry)
        case .command, .terminate: throw ExecutorError.notUndoable
        }
        // Desfazer é o sinal mais forte de que a sugestão não servia.
        await remember("undone", entry)
    }

    private func undoWorktreeRemove(_ entry: JournalEntry) async throws {
        guard let ref = entry.gitRef else { throw ExecutorError.notUndoable }
        guard !FileManager.default.fileExists(atPath: entry.source.path) else {
            throw ExecutorError.originalOccupied(entry.source.path)
        }
        try pathGuard.check(entry.source)
        let git = try Shell.require("git")
        var args = ["-C", entry.destination.path, "worktree", "add"]
        if entry.gitRefIsBranch != true { args.append("--detach") }
        args += [entry.source.path, ref]
        let r = try await Shell.run(git, args)
        guard r.ok else { throw ExecutorError.commandFailed(r.stderr.trimmingCharacters(in: .whitespacesAndNewlines)) }

        // Devolve os arquivos fora do git (ex.: .env); a cópia só é apagada depois de tudo voltar.
        if let backup = entry.backupPath, FileManager.default.fileExists(atPath: backup.path) {
            try WorktreeBackup.copy(WorktreeBackup.entries(in: backup), from: backup, to: entry.source)
            try? FileManager.default.removeItem(at: backup)
        }
        try await journal.markUndone(entry.id)
    }

    /// Devolve o item ao lugar original.
    private func undoFileMove(_ entry: JournalEntry) async throws {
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
