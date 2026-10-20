import AppKit
import CoreText
import Foundation
import Testing
@testable import BorrachaCore

private func record(_ url: URL, kind: FileKind = .document, created: Date? = nil) -> FileRecord {
    let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
    return FileRecord(url: url, bytes: Int64(size), created: created, modified: created, lastUsed: nil, kind: kind)
}

@Suite struct DuplicateFinderTests {
    @Test func findsIdenticalFilesAndKeepsTheBestOne() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let old = Date(timeIntervalSince1970: 1_600_000_000), new = Date(timeIntervalSince1970: 1_700_000_000)
        let original = try sb.file("Documents/relatorio.bin", bytes: 20_000, modified: old)
        let copy = try sb.file("Downloads/relatorio.bin", bytes: 20_000, modified: new)
        let other = try sb.file("Documents/outro.bin", bytes: 20_001, modified: old)
        let groups = await DuplicateFinder.find(in: [original, copy, other].map { record($0, created: nil) })
        #expect(groups.count == 1)
        #expect(groups[0].keep.url == original)
        #expect(groups[0].extras.map(\.url) == [copy])
        #expect(groups[0].reclaimableBytes == groups[0].extras[0].bytes)
    }

    @Test func sameSizeDifferentContentIsNotADuplicate() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let a = try sb.file("Documents/a.bin", bytes: 10_000)
        let b = sb.home.appending(path: "Documents/b.bin")
        try Data(repeating: 0x42, count: 10_000).write(to: b)
        // difere só no fim, depois dos primeiros 64 KB não importa aqui: diferença logo no começo
        let groups = await DuplicateFinder.find(in: [a, b].map { record($0) })
        #expect(groups.isEmpty)
    }

    @Test func differenceAfterTheFirstBlockIsStillCaught() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        var one = Data(repeating: 0x41, count: 100_000), two = one
        two[99_999] = 0x42
        let a = sb.home.appending(path: "Documents/a.bin"), b = sb.home.appending(path: "Documents/b.bin")
        try one.write(to: a); try two.write(to: b)
        one[0] = 0x41
        let groups = await DuplicateFinder.find(in: [a, b].map { record($0) })
        #expect(groups.isEmpty)
    }

    @Test func copyLookingNamesLose() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let date = Date(timeIntervalSince1970: 1_600_000_000)
        let a = try sb.file("Documents/foto copy.bin", bytes: 9_000, modified: date)
        let b = try sb.file("Documents/foto.bin", bytes: 9_000, modified: date)
        let groups = await DuplicateFinder.find(in: [a, b].map { record($0) })
        #expect(groups.first?.keep.url == b)
    }

    @Test func copiesInsideProjectsAreLeftAlone() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        try FileManager.default.createDirectory(at: sb.home.appending(path: "Documents/app/.git"), withIntermediateDirectories: true)
        let a = try sb.file("Documents/app/media/clip.bin", bytes: 9_000)
        let b = try sb.file("Documents/app/assets/clip.bin", bytes: 9_000)
        let c = try sb.file("Documents/solto.bin", bytes: 9_000)
        let d = try sb.file("Downloads/solto.bin", bytes: 9_000)
        let groups = await DuplicateFinder.find(in: [a, b, c, d].map { record($0) })
        #expect(groups.count == 1)
        #expect(Set(groups[0].files.map(\.url)) == [c, d])
    }

    @Test func tinyFilesAreIgnored() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let a = try sb.file("Documents/a", bytes: 100), b = try sb.file("Documents/b", bytes: 100)
        #expect(await DuplicateFinder.find(in: [a, b].map { record($0) }).isEmpty)
    }
}

@Suite struct InstallerFinderTests {
    @Test func matchesInstallersOfInstalledApps() throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let dmg1 = try sb.file("Downloads/Visual-Studio-Code-1.95.2-arm64.dmg")
        let dmg2 = try sb.file("Downloads/Docker.dmg")
        let dmg3 = try sb.file("Downloads/Figma.dmg")
        let pdf = try sb.file("Downloads/Docker notes.pdf")
        let records = [dmg1, dmg2, dmg3].map { record($0, kind: .installer) } + [record(pdf)]
        let found = InstallerFinder.find(in: records, installedApps: ["Visual Studio Code", "Docker", "Slack"])
        #expect(Set(found.map(\.appName)) == ["Visual Studio Code", "Docker"])
        #expect(!found.contains { $0.record.url == dmg3 })
    }

    @Test func readsInstalledAppNamesFromFolders() throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let apps = sb.home.appending(path: "Applications")
        try FileManager.default.createDirectory(at: apps.appending(path: "Foo.app"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: apps.appending(path: "Bar"), withIntermediateDirectories: true)
        #expect(InstallerFinder.installedAppNames(applicationFolders: [apps]) == ["Foo"])
    }
}

@Suite struct ContentClassifierTests {
    @Test func classifiesByNameAndByContent() {
        let invoice = ContentClassifier.classify(name: "fatura-nubank-outubro.pdf", snippet: "Vencimento 10/11 Total a pagar R$ 400")
        #expect(invoice?.category == .invoice)
        let contract = ContentClassifier.classify(name: "scan0001.pdf", snippet: "CONTRATO de locação. Cláusula primeira: o contratante")
        #expect(contract?.category == .contract)
        #expect(contract?.isSensitive == true)
    }

    @Test func doesNotGuessWithWeakEvidence() {
        #expect(ContentClassifier.classify(name: "IMG_2031.jpg", snippet: "um gato no sofá") == nil)
        #expect(ContentClassifier.classify(name: "notas.txt", snippet: "reserva") == nil)
    }

    @Test func personalDocumentsAreSensitive() throws {
        let id = try #require(ContentClassifier.classify(name: "passaporte.pdf", snippet: nil))
        #expect(id.category == .identity && id.isSensitive)
        let manual = try #require(ContentClassifier.classify(name: "manual-da-tv.pdf", snippet: nil))
        #expect(!manual.isSensitive)
    }

    @Test func themedArchiveFolderPutsTopicBeforeTime() throws {
        let archive = TimeArchive(root: URL(filePath: "/tmp/Arquivo"))
        let rec = FileRecord(url: URL(filePath: "/tmp/x.pdf"), bytes: 1, created: Date(timeIntervalSince1970: 1_760_000_000),
                             modified: nil, lastUsed: nil, kind: .document)
        let label = try #require(ContentClassifier.classify(name: "fatura.pdf", snippet: nil))
        #expect(archive.folder(for: rec, label: label).path == "/tmp/Arquivo/Faturas e recibos/2025/10 Outubro")
    }
}

@Suite struct ContentReaderTests {
    struct FakeOCR: TextRecognizer {
        func recognize(_ url: URL) throws -> OCRResult { OCRResult(lines: ["Fatura", "Total   a pagar"]) }
    }

    @Test func readsTextImagesAndSkipsOthers() throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let txt = sb.home.appending(path: "Documents/nota.txt")
        try "Recibo\n\n de pagamento".write(to: txt, atomically: true, encoding: .utf8)
        let png = try sb.file("Documents/foto.png"), zip = try sb.file("Documents/a.zip")
        let reader = ContentReader(recognizer: FakeOCR())
        #expect(reader.read(record(txt))?.text == "Recibo de pagamento")
        #expect(reader.read(record(png, kind: .image))?.text == "Fatura Total a pagar")
        #expect(reader.read(record(zip, kind: .archive)) == nil)
    }

    @Test func readsPDFText() throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let url = sb.home.appending(path: "Documents/x.pdf")
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 300, height: 300)
        let ctx = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        ctx.beginPDFPage(nil)
        let attr = NSAttributedString(string: "Contrato de locação", attributes: [.font: NSFont.systemFont(ofSize: 18)])
        let line = CTLineCreateWithAttributedString(attr)
        ctx.textPosition = CGPoint(x: 20, y: 150)
        CTLineDraw(line, ctx)
        ctx.endPDFPage(); ctx.closePDF()
        try (data as Data).write(to: url)
        let snippet = ContentReader(recognizer: FakeOCR()).read(record(url))
        #expect(snippet?.source == .pdf)
        #expect(snippet?.text.contains("Contrato") == true)
    }
}

@Suite struct ContentAssistantTests {
    func server(_ snapshot: AssistantSnapshot) throws -> (MCPServer, Sandbox) {
        let sb = try Sandbox()
        let url = sb.home.appending(path: "state.json")
        try snapshot.write(to: url)
        return (MCPServer(snapshotURL: url), sb)
    }

    var snapshot: AssistantSnapshot {
        AssistantSnapshot(
            acessoTotalAoDisco: true, diasParaParado: 90,
            duplicatas: [.init(id: "/h/Downloads/a (1).pdf", nome: "a (1).pdf", pasta: "~/Downloads", bytes: 9_000_000, igualA: "~/Documents/a.pdf")],
            instaladores: [.init(id: "/h/Downloads/Docker.dmg", nome: "Docker.dmg", pasta: "~/Downloads", bytes: 600_000_000, appInstalado: "Docker")])
    }

    @Test func listsDuplicatesAndInstallers() throws {
        let (server, sb) = try server(snapshot); defer { sb.cleanUp() }
        let dup = server.callTool("listar_duplicatas", [:])
        #expect(dup.text.contains("igualA") && dup.text.contains("~/Documents/a.pdf") && !dup.isError)
        let inst = server.callTool("listar_instaladores", [:])
        #expect(inst.text.contains("Docker"))
        #expect(server.callTool("resumo", [:]).text.contains("duplicatas"))
        #expect(server.callTool("detalhes_item", ["id": "/h/Downloads/Docker.dmg"]).text.contains("appInstalado"))
    }

    @Test func oldSnapshotsWithoutTheNewFieldsStillWork() throws {
        let (server, sb) = try server(AssistantSnapshot(acessoTotalAoDisco: true, diasParaParado: 90)); defer { sb.cleanUp() }
        let dup = server.callTool("listar_duplicatas", [:])
        #expect(dup.isError && dup.text.contains("Sem leitura"), "nil quer dizer que ainda não foi lido, não que não há duplicatas")
        #expect(server.callTool("resumo", [:]).text.contains("duplicatas"))
    }

    @Test func plansMayUseDuplicateCopiesAndInstallers() throws {
        let (server, sb) = try server(snapshot); defer { sb.cleanUp() }
        let ok = server.callTool("propor_plano", ["titulo": "x", "itens": [["id": "/h/Downloads/a (1).pdf"], ["id": "/h/Downloads/Docker.dmg"]]])
        #expect(!ok.isError)
        let bad = server.callTool("propor_plano", ["titulo": "x", "itens": [["id": "~/Documents/a.pdf"]]])
        #expect(bad.isError, "o arquivo que fica (igualA) não é um id válido")
    }
}

/// Diagnóstico nos arquivos reais (só leitura): BORRACHA_REAL_SCAN=1 swift test --filter RealContent
@Suite(.enabled(if: ProcessInfo.processInfo.environment["BORRACHA_REAL_SCAN"] != nil))
struct RealContent {
    @Test func duplicatesInstallersAndLabelsOnThisMac() async throws {
        let report = try await Scanner.scan(ScanOptions(roots: ScanOptions.defaultRoots()))
        let start = Date()
        let groups = await DuplicateFinder.find(in: report.records)
        print("ARQUIVOS:", report.records.count, "· DUPLICATAS:", groups.count, "grupos,",
              groups.reduce(0) { $0 + $1.reclaimableBytes } / 1_000_000, "MB",
              String(format: "· %.1f s", Date().timeIntervalSince(start)))
        for g in groups.prefix(5) {
            print("  fica:", g.keep.url.lastPathComponent, "| extras:", g.extras.map { $0.url.deletingLastPathComponent().lastPathComponent + "/" + $0.url.lastPathComponent })
        }
        let installers = InstallerFinder.find(in: report.records, installedApps: InstallerFinder.installedAppNames())
        print("INSTALADORES:", installers.map { "\($0.record.url.lastPathComponent)→\($0.appName)" })
        let reader = ContentReader()
        var counts: [String: Int] = [:], unlabeled = 0, sample = 0
        for r in report.records where [.document, .image, .other].contains(r.kind) && sample < 150 {
            sample += 1
            if let l = ContentClassifier.classify(name: r.url.lastPathComponent, snippet: reader.read(r)?.text) {
                counts[l.category.rawValue, default: 0] += 1
            } else { unlabeled += 1 }
        }
        print("CLASSIFICAÇÃO (\(sample) arquivos):", counts, "sem rótulo:", unlabeled)
    }
}
