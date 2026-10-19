import Foundation
import Testing
@testable import BorrachaCore

/// Cria uma "home" falsa em um diretório temporário para os testes nunca
/// tocarem nos arquivos reais.
struct Sandbox {
    let home: URL

    init() throws {
        home = FileManager.default.temporaryDirectory
            .appending(path: "borracha-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
            .resolvingSymlinksInPath()
        for dir in ["Desktop", "Downloads", "Documents", "Library/Containers/app"] {
            try FileManager.default.createDirectory(at: home.appending(path: dir), withIntermediateDirectories: true)
        }
    }

    @discardableResult
    func file(_ path: String, bytes: Int = 4096, modified: Date? = nil) throws -> URL {
        let url = home.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: bytes).write(to: url)
        if let modified {
            try FileManager.default.setAttributes([.modificationDate: modified, .creationDate: modified],
                                                  ofItemAtPath: url.path)
        }
        return url
    }

    func cleanUp() { try? FileManager.default.removeItem(at: home) }
}

@Suite struct PathGuardTests {
    @Test func blocksDangerousPaths() throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let guard_ = PathGuard(home: sb.home)

        #expect(throws: PathGuard.Violation.homeItself) { try guard_.check(sb.home) }
        #expect(throws: PathGuard.Violation.topLevelFolder("Downloads")) {
            try guard_.check(sb.home.appending(path: "Downloads"))
        }
        #expect(throws: PathGuard.Violation.self) { try guard_.check(URL(filePath: "/System/Library")) }
        #expect(throws: PathGuard.Violation.self) {
            try guard_.check(sb.home.appending(path: "Library/Containers/app/data.db"))
        }
        // Tentativa de escapar com ".."
        #expect(throws: PathGuard.Violation.self) {
            try guard_.check(sb.home.appending(path: "Downloads/../../etc/passwd"))
        }
    }

    @Test func allowsRegularFiles() throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let guard_ = PathGuard(home: sb.home)
        #expect(guard_.isAllowed(sb.home.appending(path: "Downloads/foto.png")))
        #expect(guard_.isAllowed(sb.home.appending(path: "Arquivo/2026/10 Outubro/foto.png")))
    }
}

@Suite struct ScannerTests {
    @Test func findsFilesAndSkipsProtectedFolders() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        try sb.file("Downloads/grande.zip", bytes: 200_000)
        try sb.file("Desktop/nota.txt")
        try sb.file("Downloads/projeto/node_modules/lib.js")

        let report = try await Scanner.scan(ScanOptions(
            roots: ScanOptions.defaultRoots(home: sb.home), readSpotlightMetadata: false
        ))
        let names = Set(report.records.map(\.url.lastPathComponent))
        #expect(names.contains("grande.zip"))
        #expect(names.contains("nota.txt"))
        #expect(!names.contains("lib.js"))
        #expect(report.records.first?.url.lastPathComponent == "grande.zip") // ordenado por tamanho
        #expect(report.byKind[.archive]?.count == 1)
    }

    @Test func detectsStaleFiles() throws {
        let old = Date.now.addingTimeInterval(-200 * 86_400)
        let record = FileRecord(url: URL(filePath: "/tmp/x"), bytes: 1, created: old,
                                modified: old, lastUsed: nil, kind: .other)
        #expect(record.isStale(olderThan: 90))
        #expect(!record.isStale(olderThan: 365))
    }
}

@Suite struct ExecutorTests {
    @Test func moveIsJournaledAndUndoable() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let source = try sb.file("Downloads/relatorio.pdf")
        let journal = ActionJournal(fileURL: sb.home.appending(path: "journal.json"))
        let executor = ActionExecutor(pathGuard: PathGuard(home: sb.home), journal: journal)
        let archive = TimeArchive(root: sb.home.appending(path: "Arquivo"))
        let date = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 9)))

        let entry = try await executor.move(source, into: archive.folder(for: date))
        #expect(entry.destination.path.hasSuffix("Arquivo/2026/03 Março/relatorio.pdf"))
        #expect(!FileManager.default.fileExists(atPath: source.path))

        // O diário sobrevive a uma nova instância (persistido em disco).
        let reloaded = try await ActionJournal(fileURL: sb.home.appending(path: "journal.json")).entries()
        #expect(reloaded.map(\.id) == [entry.id])

        try await executor.undo(entry)
        #expect(FileManager.default.fileExists(atPath: source.path))
        #expect(try await journal.entries().first?.isUndone == true)
        await #expect(throws: ActionExecutor.ExecutorError.alreadyUndone) {
            try await executor.undo(try await journal.entries()[0])
        }
    }

    @Test func moveKeepsBothFilesOnNameClash() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let a = try sb.file("Downloads/print.png")
        let b = try sb.file("Desktop/print.png")
        let executor = ActionExecutor(pathGuard: PathGuard(home: sb.home),
                                      journal: ActionJournal(fileURL: sb.home.appending(path: "j.json")))
        let dest = sb.home.appending(path: "Arquivo/2026")
        try await executor.move(a, into: dest)
        let second = try await executor.move(b, into: dest)
        #expect(second.destination.lastPathComponent == "print 2.png")
    }

    @Test func refusesProtectedPaths() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let executor = ActionExecutor(pathGuard: PathGuard(home: sb.home),
                                      journal: ActionJournal(fileURL: sb.home.appending(path: "j.json")))
        await #expect(throws: PathGuard.Violation.self) {
            try await executor.trash(sb.home.appending(path: "Downloads"))
        }
        await #expect(throws: PathGuard.Violation.self) {
            try await executor.move(sb.home.appending(path: "Desktop/x"), into: URL(filePath: "/tmp"))
        }
    }
}
