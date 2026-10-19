import CoreServices
import Foundation

/// Observa as pastas escolhidas e o Lixo (FSEvents) e registra no `MemoryStore` o que a pessoa faz:
/// arquivos que aparecem, mudam de pasta, vão para o Lixo ou saem. Acompanha o mesmo arquivo pelo
/// identificador dele no disco (inode), então não precisa guardar nomes. Só metadados vão para o banco.
public actor MemoryObserver {
    struct Facts {
        var inode: UInt64
        var ext: String
        var bytes: Int64
        var origin: String
        /// Só na memória do processo, para achar o arquivo depois de ele sair. Nunca é gravado.
        var name: String
    }

    private let store: MemoryStore
    private let home: URL
    private let trashDir: URL
    private var roots: [URL]
    /// Espera antes de decidir o destino de um arquivo que sumiu.
    private let settleDelay: Duration
    private var known: [String: Facts] = [:]
    private var stream: FSEventStreamRef?
    private var bridge: Unmanaged<Bridge>?
    private var batch = Set<String>()
    private var flush: Task<Void, Never>?

    private final class Bridge {
        let handler: @Sendable ([String]) -> Void
        init(_ handler: @escaping @Sendable ([String]) -> Void) { self.handler = handler }
    }

    public static let indexLimit = 60_000

    public init(store: MemoryStore, roots: [URL], trashDir: URL? = nil,
                home: URL = FileManager.default.homeDirectoryForCurrentUser,
                settleDelay: Duration = .seconds(4)) {
        // O FSEvents informa caminhos reais (ex.: /private/var em vez de /var): tudo é comparado canonicalizado.
        self.store = store
        self.home = PathGuard.canonical(home)
        self.trashDir = PathGuard.canonical(trashDir ?? home.appending(path: ".Trash", directoryHint: .isDirectory))
        self.roots = roots.map(PathGuard.canonical)
        self.settleDelay = settleDelay
    }

    // MARK: Ciclo de vida

    public func start() {
        guard stream == nil else { return }
        startStream()
        Task { await index() }
    }

    public func stop() {
        flush?.cancel()
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
        stream = nil
        bridge?.release()
        bridge = nil
    }

    /// Troca as pastas observadas (a pessoa adicionou ou removeu uma).
    public func setRoots(_ new: [URL]) {
        let running = stream != nil
        stop()
        roots = new.map(PathGuard.canonical)
        known = [:]
        if running { start() }
    }

    private func startStream() {
        let paths = (roots + [trashDir]).map(\.path) as CFArray
        let box = Unmanaged.passRetained(Bridge { [weak self] paths in
            guard let self else { return }
            Task { await self.receive(paths) }
        })
        bridge = box
        var context = FSEventStreamContext(version: 0, info: box.toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, eventPaths, _, _ in
            guard let info else { return }
            let bridge = Unmanaged<Bridge>.fromOpaque(info).takeUnretainedValue()
            let array = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as? [String] ?? []
            bridge.handler(Array(array.prefix(count)))
        }
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)
        guard let created = FSEventStreamCreate(kCFAllocatorDefault, callback, &context, paths,
                                                FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.5, flags) else {
            box.release()
            bridge = nil
            return
        }
        FSEventStreamSetDispatchQueue(created, DispatchQueue(label: "borracha.memory.fsevents", qos: .utility))
        FSEventStreamStart(created)
        stream = created
    }

    // MARK: Índice inicial

    /// Conhece os arquivos que já existem, para reconhecer um arquivo que sai ou muda de pasta.
    private func index() {
        var count = 0
        for root in roots {
            guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil,
                                                         options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            while let url = e.nextObject() as? URL, count < Self.indexLimit {
                guard let facts = Self.facts(of: url.path) else { continue }
                known[url.path] = facts
                count += 1
            }
        }
    }

    // MARK: Eventos

    private func receive(_ paths: [String]) {
        for p in paths where !Self.shouldIgnore(p) { batch.insert(p) }
        flush?.cancel()
        flush = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            await self?.process()
        }
    }

    /// Arquivos temporários de download e coisas ocultas não dizem nada sobre hábito.
    static func shouldIgnore(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        if name.hasPrefix(".") || name.hasPrefix("~$") || name.hasSuffix("~") { return true }
        let ext = (name as NSString).pathExtension.lowercased()
        return ["crdownload", "download", "part", "tmp", "partial", "opdownload"].contains(ext)
    }

    private func process() async {
        let paths = batch
        batch = []
        guard !paths.isEmpty else { return }
        let trashPath = trashDir.path
        let trashInodes = Self.inodes(in: trashDir)

        var appeared: [(String, Facts)] = []
        var disappeared: [(String, Facts)] = []
        for path in paths where !path.hasPrefix(trashPath) {
            // Ações do próprio Borracha não são hábito da pessoa: só atualiza o que se conhece.
            if await store.isSelfInflicted(path) { known[path] = Self.facts(of: path); continue }
            if let facts = Self.facts(of: path) {
                if let old = known[path], old.inode == facts.inode {
                    if old.origin.isEmpty, !facts.origin.isEmpty { known[path]?.origin = facts.origin } // o navegador grava a origem depois
                    continue
                }
                appeared.append((path, facts))
            } else if let old = known[path] {
                disappeared.append((path, old))
            }
        }

        // Arquivo que sumiu de um lugar e apareceu em outro, com o mesmo inode, mudou de pasta.
        for (path, facts) in appeared {
            known[path] = facts
            if let match = disappeared.firstIndex(where: { $0.1.inode == facts.inode }) {
                let from = disappeared.remove(at: match)
                known[from.0] = nil
                await record(source: .folders, kind: "moved", facts: facts, from: from.0, to: path)
            } else {
                await record(source: .folders, kind: "created", facts: facts, from: path, to: "")
            }
        }

        // Quem sumiu e não apareceu em nenhuma pasta observada foi para o Lixo ou saiu para outro lugar.
        for (path, facts) in disappeared {
            known[path] = nil
            if trashInodes.contains(facts.inode) {
                await record(source: .trash, kind: "trashed", facts: facts, from: path, to: "")
            } else {
                Task { await self.resolveLeft(path: path, facts: facts) }
            }
        }

        // Itens que chegaram ao Lixo vindos de fora das pastas observadas: sem origem conhecida.
        let handled = Set(disappeared.map(\.1.inode))
        for path in paths where path.hasPrefix(trashPath) {
            guard let facts = Self.facts(of: path), !handled.contains(facts.inode),
                  !known.values.contains(where: { $0.inode == facts.inode }) else { continue }
            await record(source: .trash, kind: "trashed", facts: facts, from: "", to: "")
        }
    }

    /// Depois de um tempo, procura onde o arquivo foi parar: Lixo, outra pasta (pelo Spotlight) ou sumiu.
    private func resolveLeft(path: String, facts: Facts) async {
        try? await Task.sleep(for: settleDelay)
        if Self.inodes(in: trashDir).contains(facts.inode) {
            await record(source: .trash, kind: "trashed", facts: facts, from: path, to: "")
            return
        }
        if let found = await Self.locate(name: facts.name, inode: facts.inode, in: home) {
            await record(source: .folders, kind: "moved", facts: facts, from: path, to: found)
        } else {
            await record(source: .folders, kind: "left", facts: facts, from: path, to: "")
        }
    }

    private func record(source: MemorySource, kind: String, facts: Facts, from: String, to: String) async {
        func folder(_ path: String) -> String {
            path.isEmpty ? "" : DevFormat.tilde(URL(filePath: path).deletingLastPathComponent(), home: home)
        }
        await store.record(NewMemoryEvent(source: source, kind: kind, ext: facts.ext, folder: folder(from),
                                          toFolder: folder(to), origin: facts.origin,
                                          sizeBand: MemoryObserver.sizeBand(facts.bytes)))
    }

    // MARK: Leituras do disco

    static func facts(of path: String) -> Facts? {
        var st = stat()
        guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return nil }
        let name = (path as NSString).lastPathComponent
        return Facts(inode: UInt64(st.st_ino), ext: (name as NSString).pathExtension.lowercased(),
                     bytes: Int64(st.st_size), origin: origin(of: path), name: name)
    }

    static func inodes(in directory: URL) -> Set<UInt64> {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return Set(names.compactMap { name in
            var st = stat()
            return lstat(directory.appending(path: name).path, &st) == 0 ? UInt64(st.st_ino) : nil
        })
    }

    /// Domínio de onde o arquivo foi baixado (`kMDItemWhereFroms`), sem o "www.".
    static func origin(of path: String) -> String {
        let attribute = "com.apple.metadata:kMDItemWhereFroms"
        let size = getxattr(path, attribute, nil, 0, 0, XATTR_NOFOLLOW)
        guard size > 0 else { return "" }
        var data = Data(count: size)
        let read = data.withUnsafeMutableBytes { getxattr(path, attribute, $0.baseAddress, size, 0, XATTR_NOFOLLOW) }
        guard read > 0, let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String] else { return "" }
        for text in list {
            if let host = URL(string: text)?.host, text.hasPrefix("http") {
                return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
            }
        }
        return ""
    }

    /// Acha o arquivo pelo nome no Spotlight e confirma que é o mesmo pelo inode.
    static func locate(name: String, inode: UInt64, in home: URL) async -> String? {
        guard let mdfind = Shell.which("mdfind"),
              let result = try? await Shell.run(mdfind, ["-onlyin", home.path, "-name", name], timeout: 10), result.ok else { return nil }
        return result.stdout.split(separator: "\n").map(String.init).first { path in
            var st = stat()
            return lstat(path, &st) == 0 && UInt64(st.st_ino) == inode
        }
    }

    public static func sizeBand(_ bytes: Int64) -> String {
        switch bytes {
        case ..<100_000: "<100 KB"
        case ..<1_000_000: "<1 MB"
        case ..<10_000_000: "<10 MB"
        case ..<100_000_000: "<100 MB"
        case ..<1_000_000_000: "<1 GB"
        default: "≥1 GB"
        }
    }
}
