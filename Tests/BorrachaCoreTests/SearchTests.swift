import Foundation
import Testing
@testable import BorrachaCore

private let calendar: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
    c.firstWeekday = 2
    return c
}()
// Quarta-feira, 21/10/2026, 15:00.
private let now = calendar.date(from: DateComponents(year: 2026, month: 10, day: 21, hour: 15))!

private func day(_ y: Int, _ m: Int, _ d: Int) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12))! }

@Suite struct QueryParserTests {
    func parse(_ text: String) -> ParsedQuery { QueryParser.parse(text, now: now, calendar: calendar) }

    @Test func extractsTermsAndDropsFillerWords() {
        let q = parse("Onde está aquele PDF da fatura do cartão?")
        #expect(q.terms == ["fatura", "cartao"])
        #expect(q.extensions == ["pdf"])
    }

    @Test func understandsRelativeDates() {
        #expect(parse("fotos de ontem").dateRange == day(2026, 10, 20).startOfDay(calendar)..<day(2026, 10, 21).startOfDay(calendar))
        #expect(parse("planilha da semana passada").dateRange?.lowerBound == day(2026, 10, 12).startOfDay(calendar))
        #expect(parse("planilha da semana passada").dateRange?.upperBound == day(2026, 10, 19).startOfDay(calendar))
        #expect(parse("contrato do mês passado").dateRange?.lowerBound == day(2026, 9, 1).startOfDay(calendar))
        #expect(parse("recibo em 2025").dateRange?.lowerBound == day(2025, 1, 1).startOfDay(calendar))
        #expect(parse("últimos 3 dias").dateRange?.lowerBound == calendar.date(byAdding: .day, value: -3, to: now))
    }

    @Test func monthNamesPointToTheMostRecentOccurrence() {
        #expect(parse("fatura de setembro").dateRange?.lowerBound == day(2026, 9, 1).startOfDay(calendar))
        // dezembro ainda não chegou em 2026: é o do ano passado
        #expect(parse("viagem de dezembro").dateRange?.lowerBound == day(2025, 12, 1).startOfDay(calendar))
    }

    @Test func understandsKinds() {
        #expect(parse("meus prints de ontem").kinds == [.screenshot])
        #expect(parse("fotos").kinds == [.image, .screenshot])
        #expect(parse("planilha de gastos").extensions.contains("xlsx") && parse("planilha de gastos").terms == ["gastos"])
        #expect(parse("vídeos").kinds == [.video])
        #expect(parse("documentos de contrato").kinds == [.document])
        #expect(parse("contrato pdf").kinds.isEmpty)
    }

    @Test func emptyAndFilterOnlyQueries() {
        #expect(parse("   ").isEmpty)
        #expect(!parse("pdfs da semana passada").isEmpty && parse("pdfs da semana passada").terms.isEmpty)
    }
}

private extension Date {
    func startOfDay(_ calendar: Calendar) -> Date { calendar.startOfDay(for: self) }
}

@Suite struct SearchIndexTests {
    func makeIndex(_ sb: Sandbox) throws -> SearchIndex { try SearchIndex(url: sb.home.appending(path: "index.sqlite")) }

    func doc(_ name: String, folder: String = "~/Downloads", kind: FileKind = .document, modified: Date = day(2026, 10, 15),
             label: String? = nil, content: String? = nil) -> IndexedDocument {
        let ext = (name as NSString).pathExtension
        return IndexedDocument(path: "/h/\(folder.dropFirst(2))/\(name)", name: name, folder: folder, ext: ext, kind: kind,
                               bytes: 1_000, modified: modified, label: label, content: content,
                               vector: LocalEmbedder.vector(for: [name, label, content].compactMap { $0 }.joined(separator: ". ")))
    }

    @Test func findsByNameWithPrefixAndIgnoringAccents() throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let index = try makeIndex(sb)
        try index.upsert(doc("Fatura Cartão Outubro.pdf"))
        try index.upsert(doc("foto-gato.png", kind: .image))
        #expect(index.search("fatura cartao", now: now).first?.name == "Fatura Cartão Outubro.pdf")
        #expect(index.search("fatu", now: now).first?.name == "Fatura Cartão Outubro.pdf", "prefixo")
        #expect(index.search("CARTÃO", now: now).count >= 1)
    }

    @Test func findsByContentAndShowsWhy() throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let index = try makeIndex(sb)
        try index.upsert(doc("scan0001.pdf", content: "Contrato de locação do apartamento, cláusula primeira"))
        try index.upsert(doc("outro.pdf", content: "receita de bolo de cenoura"))
        let hit = try #require(index.search("locação apartamento", now: now).first)
        #expect(hit.name == "scan0001.pdf" && hit.reasons.contains(.content))
        #expect(hit.snippet?.isEmpty == false)
    }

    @Test func filtersByKindAndDate() throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let index = try makeIndex(sb)
        try index.upsert(doc("relatorio-novo.pdf", modified: day(2026, 10, 15)))
        try index.upsert(doc("relatorio-velho.pdf", modified: day(2025, 3, 1)))
        try index.upsert(doc("relatorio.png", kind: .image, modified: day(2026, 10, 15)))
        #expect(Set(index.search("relatorio pdf", now: now).map(\.name)) == ["relatorio-novo.pdf", "relatorio-velho.pdf"])
        #expect(index.search("relatorio pdf em 2025", now: now).map(\.name) == ["relatorio-velho.pdf"])
        #expect(index.search("relatorio mês passado", now: now).isEmpty)
        #expect(index.search("fotos", now: now).map(\.name) == ["relatorio.png"], "só filtro: lista o tipo")
    }

    @Test func findsBySenseWhenWordsDoNotMatch() throws {
        guard LocalEmbedder.vector(for: "teste de vetor") != nil else { return } // sem modelo no sistema
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let index = try makeIndex(sb)
        try index.upsert(doc("extrato-banco.pdf", label: "Extratos", content: "saldo da conta corrente e movimentações bancárias"))
        try index.upsert(doc("receita-bolo.txt", content: "misture a farinha, os ovos e o açúcar e leve ao forno"))
        let hits = index.search("dinheiro que tenho no banco", now: now)
        #expect(hits.first?.name == "extrato-banco.pdf")
        #expect(hits.first?.reasons.contains(.meaning) == true)
    }

    @Test func upsertReplacesAndPruneRemoves() throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let index = try makeIndex(sb)
        try index.upsert(doc("a.pdf", content: "alfa"))
        try index.upsert(doc("a.pdf", content: "beta"))
        #expect(index.count() == 1)
        #expect(index.search("alfa", now: now).isEmpty && index.search("beta", now: now).count == 1)
        try index.upsert(doc("b.pdf"))
        let removed = try index.prune(keeping: ["/h/Downloads/b.pdf"], under: ["/h/Downloads"])
        #expect(removed == 1 && index.count() == 1)
        try index.clear()
        #expect(index.count() == 0)
    }

    @Test func vectorsRoundTrip() throws {
        guard let v = LocalEmbedder.vector(for: "fatura do cartão de crédito") else { return }
        let back = try #require(TextVector(encoded: v.encoded))
        #expect(back == v && v.similarity(to: back) > 0.99)
    }
}

@Suite struct SearchIndexerTests {
    struct FakeOCR: TextRecognizer {
        func recognize(_ url: URL) throws -> OCRResult { OCRResult(lines: ["Total a pagar", "Fatura"]) }
    }

    func record(_ url: URL, kind: FileKind = .document) -> FileRecord {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? Int64) ?? 0
        return FileRecord(url: url, bytes: size, created: attrs?[.creationDate] as? Date,
                          modified: attrs?[.modificationDate] as? Date, lastUsed: nil, kind: kind)
    }

    @Test func indexesContentIncrementallyAndKeepsSensitiveTextOut() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let index = try SearchIndex(url: sb.home.appending(path: "index.sqlite"))
        let note = sb.home.appending(path: "Documents/ideias.txt")
        try "plano de lançamento do aplicativo novo".write(to: note, atomically: true, encoding: .utf8)
        let passport = sb.home.appending(path: "Documents/passaporte.txt")
        try "numero secreto 123456789 passaporte".write(to: passport, atomically: true, encoding: .utf8)
        let shot = try sb.file("Desktop/Captura.png")
        let records = [record(note), record(passport), record(shot, kind: .screenshot)]
        let indexer = SearchIndexer(index: index, reader: ContentReader(recognizer: FakeOCR()))
        let first = try await indexer.run(records: records, roots: [sb.home.appending(path: "Documents"), sb.home.appending(path: "Desktop")], home: sb.home)
        #expect(first.indexed == 3 && first.withContent == 2, "o texto do passaporte não entra")
        #expect(index.search("lançamento", now: now).first?.name == "ideias.txt")
        #expect(index.search("123456789", now: now).isEmpty)
        #expect(index.search("passaporte", now: now).first?.label == "Documentos pessoais")
        #expect(index.search("fatura", now: now).first?.name == "Captura.png", "OCR de print")

        let second = try await indexer.run(records: records, roots: [sb.home.appending(path: "Documents"), sb.home.appending(path: "Desktop")], home: sb.home)
        #expect(second.indexed == 0, "nada mudou")
        try FileManager.default.removeItem(at: note)
        let third = try await indexer.run(records: [records[1], records[2]], roots: [sb.home.appending(path: "Documents"), sb.home.appending(path: "Desktop")], home: sb.home)
        #expect(third.removed == 1 && index.search("lançamento", now: now).isEmpty)
    }
}

@Suite struct SearchToolTests {
    @Test func assistantSearchReturnsMetadataOnly() throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let indexURL = sb.home.appending(path: "index.sqlite")
        let index = try SearchIndex(url: indexURL)
        try index.upsert(IndexedDocument(path: "/h/Documents/contrato.pdf", name: "contrato.pdf", folder: "~/Documents", ext: "pdf",
                                         kind: .document, bytes: 5_000, modified: day(2026, 10, 10), label: "Contratos",
                                         content: "SEGREDO-NO-TEXTO cláusula de locação", vector: nil))
        let server = MCPServer(snapshotURL: sb.home.appending(path: "none.json"), indexURL: indexURL)
        let result = server.callTool("buscar_arquivos", ["consulta": "contrato de locação"])
        #expect(!result.isError && result.text.contains("contrato.pdf") && result.text.contains("Contratos"))
        #expect(!result.text.contains("SEGREDO-NO-TEXTO"), "o texto dos arquivos nunca vai para a IA")
        #expect(server.callTool("buscar_arquivos", ["consulta": "zzzz inexistente"]).text.contains("Nenhum arquivo"))
        #expect(server.callTool("buscar_arquivos", [:]).isError)
        let empty = MCPServer(snapshotURL: sb.home.appending(path: "none.json"), indexURL: sb.home.appending(path: "vazio.sqlite"))
        #expect(empty.callTool("buscar_arquivos", ["consulta": "x"]).isError)
    }
}

/// Diagnóstico nos arquivos reais (só leitura; índice em pasta temporária): BORRACHA_REAL_SCAN=1 swift test --filter RealSearch
@Suite(.enabled(if: ProcessInfo.processInfo.environment["BORRACHA_REAL_SCAN"] != nil))
struct RealSearch {
    @Test func indexesAndSearchesThisMac() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let index = try SearchIndex(url: sb.home.appending(path: "index.sqlite"))
        let roots = ScanOptions.defaultRoots()
        let report = try await Scanner.scan(ScanOptions(roots: roots, readSpotlightMetadata: false))
        let start = Date()
        let result = try await SearchIndexer(index: index).run(records: report.records, roots: roots)
        print("INDEXOU:", result, String(format: "em %.1f s", Date().timeIntervalSince(start)), "· tamanho:", index.fileSize() / 1_000_000, "MB")
        for question in ["fatura", "pdfs da semana passada", "print de ontem", "contrato", "dinheiro do banco", "currículo", "instalador do chatgpt"] {
            let t = Date()
            let hits = index.search(question)
            print("BUSCA \"\(question)\" (\(hits.count), \(String(format: "%.0f", Date().timeIntervalSince(t) * 1000)) ms):",
                  hits.prefix(3).map { "\($0.name) [\($0.reasons.map(\.rawValue).joined(separator: "+"))]" })
        }
    }
}
