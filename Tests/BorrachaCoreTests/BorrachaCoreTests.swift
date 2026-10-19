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

// MARK: - Fase 1: prints

private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 10) throws -> Date {
    try #require(Calendar.current.date(from: DateComponents(year: y, month: m, day: d, hour: h)))
}

private func screenshot(_ name: String, date: Date) -> FileRecord {
    FileRecord(url: URL(filePath: "/tmp/\(name)"), bytes: 1000, created: date,
               modified: date, lastUsed: nil, kind: .screenshot)
}

@Suite struct ScreenshotNamerTests {
    @Test func buildsNameFromThemeAndSnippet() throws {
        let ocr = OCRResult(lines: ["Figma  File  Edit  View", "Checkout Pay-in-4", "Continuar"])
        let name = ScreenshotNamer.suggestedName(date: try day(2026, 10, 19), ocr: ocr)
        #expect(name == "2026-10-19 Figma - Checkout Pay-in-4.png")
        let titled = OCRResult(lines: ["Figma — Checkout Pay-in-4", "prototype"])
        #expect(ScreenshotNamer.suggestedName(date: try day(2026, 10, 19), ocr: titled)
            == "2026-10-19 Figma - Checkout Pay-in-4.png")
    }

    @Test func fallsBackWithoutOCR() throws {
        #expect(ScreenshotNamer.suggestedName(date: try day(2026, 1, 2), ocr: nil) == "2026-01-02 Print.png")
        let onlyTheme = OCRResult(lines: ["$ npm run build", "zsh: command not found"])
        #expect(ScreenshotNamer.suggestedName(date: try day(2026, 1, 2), ocr: onlyTheme)
            .hasPrefix("2026-01-02 Terminal"))
    }

    @Test func sanitizesAndLimitsLength() throws {
        let ocr = OCRResult(lines: [".Relatório: vendas/2026 <final> \"v2\" | revisão completa do time"])
        let name = ScreenshotNamer.suggestedName(date: try day(2026, 3, 9), ocr: ocr, fileExtension: "PNG")
        #expect(!name.contains("/") && !name.contains(":") && !name.contains("\""))
        #expect(!name.contains("  "))
        #expect(name.hasSuffix(".png"))
        #expect(name.count <= ScreenshotNamer.maxLength)

        let long = OCRResult(lines: [Array(repeating: "palavra", count: 40).joined(separator: " ")])
        let longName = ScreenshotNamer.suggestedName(date: try day(2026, 3, 9), ocr: long)
        #expect(longName.count <= ScreenshotNamer.maxLength)
        #expect(!longName.contains(" .png")) // cortou numa palavra inteira
        #expect(ScreenshotNamer.sanitize("..oculto") == "oculto")
    }

    @Test func detectsThemesByWord() {
        #expect(ScreenshotTheme.detect(in: "Comprovante de transferência Pix R$ 120,00") == "Comprovante")
        #expect(ScreenshotTheme.detect(in: "Supabase error: relation does not exist") != nil)
        #expect(ScreenshotTheme.detect(in: "type a digit here") == nil) // "git " dentro de "digit "
    }
}

@Suite struct ScreenshotGrouperTests {
    @Test func groupsByDayAndTheme() throws {
        let figma = OCRResult(lines: ["Figma prototype", "Tela de login"])
        let pix = OCRResult(lines: ["Comprovante Pix"])
        let s = [
            ScreenshotSuggestion(record: screenshot("a.png", date: try day(2026, 10, 19, 9)), ocr: figma),
            ScreenshotSuggestion(record: screenshot("b.png", date: try day(2026, 10, 19, 15)), ocr: figma),
            ScreenshotSuggestion(record: screenshot("c.png", date: try day(2026, 10, 19, 11)), ocr: nil),
            ScreenshotSuggestion(record: screenshot("d.png", date: try day(2026, 10, 19, 12)), ocr: pix),
            ScreenshotSuggestion(record: screenshot("e.png", date: try day(2026, 10, 18)), ocr: figma),
        ]
        let groups = ScreenshotGrouper.group(s)
        #expect(groups.map(\.theme) == ["Comprovante", "Figma", "Print", "Figma"])
        #expect(groups[1].items.map(\.record.url.lastPathComponent) == ["a.png", "b.png"])
        #expect(groups.last?.items.count == 1)
        #expect(groups[1].bytes == 2000)
    }
}

@Suite struct RenameTests {
    @Test func renameIsJournaledAndUndoable() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let source = try sb.file("Desktop/Captura de Tela 2026-10-19 às 10.31.22.png")
        try sb.file("Desktop/2026-10-19 Figma.png") // nome já ocupado
        let journal = ActionJournal(fileURL: sb.home.appending(path: "journal.json"))
        let executor = ActionExecutor(pathGuard: PathGuard(home: sb.home), journal: journal)

        let entry = try await executor.rename(source, to: "2026-10-19 Figma.png")
        #expect(entry.kind == .rename)
        #expect(entry.destination.lastPathComponent == "2026-10-19 Figma 2.png")
        #expect(entry.destination.deletingLastPathComponent() == source.deletingLastPathComponent())
        #expect(!FileManager.default.fileExists(atPath: source.path))

        try await executor.undo(entry)
        #expect(FileManager.default.fileExists(atPath: source.path))
        #expect(!FileManager.default.fileExists(atPath: entry.destination.path))
        #expect(try await journal.entries().first?.isUndone == true)
    }

    @Test func organizeRenamesIntoArchiveInOneEntry() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let date = try day(2026, 10, 19)
        let source = try sb.file("Desktop/Captura de Tela.png", modified: date)
        let journal = ActionJournal(fileURL: sb.home.appending(path: "journal.json"))
        let executor = ActionExecutor(pathGuard: PathGuard(home: sb.home), journal: journal)
        let archive = TimeArchive(root: sb.home.appending(path: "Arquivo"))

        let entry = try await executor.rename(source, to: "2026-10-19 Figma - Checkout.png",
                                              in: archive.folder(for: date))
        #expect(entry.destination.path.hasSuffix("Arquivo/2026/10 Outubro/2026-10-19 Figma - Checkout.png"))
        #expect(try await journal.entries().count == 1)

        try await executor.undo(entry)
        #expect(FileManager.default.fileExists(atPath: source.path))
    }

    @Test func rejectsBadNames() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let source = try sb.file("Desktop/print.png")
        let executor = ActionExecutor(pathGuard: PathGuard(home: sb.home),
                                      journal: ActionJournal(fileURL: sb.home.appending(path: "j.json")))
        for bad in ["", "../fora.png", "a/b.png", ".oculto.png", "print.png"] {
            await #expect(throws: ActionExecutor.ExecutorError.self) {
                try await executor.rename(source, to: bad)
            }
        }
        #expect(FileManager.default.fileExists(atPath: source.path))
    }
}

@Suite struct OCRCacheTests {
    final class CountingRecognizer: TextRecognizer, @unchecked Sendable {
        private let lock = NSLock()
        private var _calls = 0
        var calls: Int { lock.withLock { _calls } }
        func recognize(_ url: URL) throws -> OCRResult {
            lock.withLock { _calls += 1 }
            return OCRResult(lines: ["Figma prototype"])
        }
    }

    @Test func cachesByPathAndModificationDate() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let date = try day(2026, 10, 19)
        let url = try sb.file("Desktop/print.png", modified: date)
        let cacheURL = sb.home.appending(path: "ocr-cache.json")
        let recognizer = CountingRecognizer()
        let record = FileRecord(url: url, bytes: 1, created: date, modified: date, lastUsed: nil, kind: .screenshot)

        let reader = ScreenshotReader(recognizer: recognizer, cache: OCRCache(fileURL: cacheURL))
        _ = await reader.read([record])
        _ = await reader.read([record])
        #expect(recognizer.calls == 1)

        // Um cache novo lê o JSON do disco.
        let fresh = ScreenshotReader(recognizer: recognizer, cache: OCRCache(fileURL: cacheURL))
        let result = await fresh.read([record])
        #expect(result[url]?.lines == ["Figma prototype"])
        #expect(recognizer.calls == 1)

        // Arquivo modificado: lê de novo.
        let changed = FileRecord(url: url, bytes: 1, created: date, modified: date.addingTimeInterval(60),
                                 lastUsed: nil, kind: .screenshot)
        _ = await fresh.read([changed])
        #expect(recognizer.calls == 2)
    }
}
