import Foundation
import Testing
@testable import BorrachaCore

private func rec(_ url: URL, kind: FileKind = .document, ageDays: Double, now: Date, bytes: Int64 = 2_000_000) -> FileRecord {
    let date = now.addingTimeInterval(-ageDays * 86_400)
    return FileRecord(url: url, bytes: bytes, created: date, modified: date, lastUsed: nil, kind: kind)
}

private func rule(_ key: String, kind: String, text: String, evidence: Int = 6, enabled: Bool = true) -> MemoryRule {
    MemoryRule(id: Int64(abs(key.hashValue % 10_000)), key: key, kind: kind, text: text, evidence: evidence,
               confidence: 0.6, enabled: enabled, updated: .now)
}

private let home = URL(filePath: "/Users/t")
private let now = Date(timeIntervalSince1970: 1_800_000_000)

@Suite struct AutoPolicyTests {
    @Test func movesOnlyFromDownloadsAndDesktopAfterTheFileSettles() {
        let r = AutoRule(id: "save:pdf", ext: "pdf", action: .move("~/Documents/Financeiro"))
        let ok = rec(home.appending(path: "Downloads/a.pdf"), ageDays: 1, now: now)
        let fresh = FileRecord(url: home.appending(path: "Downloads/novo.pdf"), bytes: 10, created: now.addingTimeInterval(-60),
                               modified: now.addingTimeInterval(-60), lastUsed: nil, kind: .document)
        let elsewhere = rec(home.appending(path: "Documents/b.pdf"), ageDays: 5, now: now)
        let sub = rec(home.appending(path: "Downloads/projeto/c.pdf"), ageDays: 5, now: now)
        let wrongExt = rec(home.appending(path: "Downloads/d.png"), ageDays: 5, now: now)
        let got = AutoPolicy.matches(r, in: [ok, fresh, elsewhere, sub, wrongExt], now: now, home: home)
        #expect(got.map(\.url.lastPathComponent) == ["a.pdf"])
    }

    @Test func trashRulesOnlyForDisposableTypesAndOldFiles() {
        let dmg = AutoRule(id: "trash:dmg", ext: "dmg", action: .trash)
        let old = rec(home.appending(path: "Downloads/x.dmg"), ageDays: 20, now: now)
        let recent = rec(home.appending(path: "Downloads/y.dmg"), ageDays: 3, now: now)
        #expect(AutoPolicy.matches(dmg, in: [old, recent], now: now, home: home).map(\.url.lastPathComponent) == ["x.dmg"])
        let pdf = AutoRule(id: "trash:pdf", ext: "pdf", action: .trash)
        #expect(AutoPolicy.matches(pdf, in: [rec(home.appending(path: "Downloads/z.pdf"), ageDays: 90, now: now)],
                                   now: now, home: home).isEmpty, "PDF nunca vai para o Lixo sozinho")
    }

    @Test func disabledRulesAndPartialDownloadsDoNothing() {
        var r = AutoRule(id: "save:pdf", ext: "pdf", action: .move("~/Documents/X"), enabled: false)
        let file = rec(home.appending(path: "Downloads/a.pdf"), ageDays: 2, now: now)
        #expect(AutoPolicy.matches(r, in: [file], now: now, home: home).isEmpty)
        r.enabled = true
        let part = AutoRule(id: "save:crdownload", ext: "crdownload", action: .move("~/Documents/X"))
        #expect(AutoPolicy.matches(part, in: [rec(home.appending(path: "Downloads/a.crdownload"), ageDays: 2, now: now)],
                                   now: now, home: home).isEmpty)
    }
}

@Suite struct SuggestionEngineTests {
    let saveRule = rule("save:pdf", kind: "salva", text: "Arquivos .pdf costumam ir para ~/Documents/Financeiro")
    let trashRule = rule("trash:dmg", kind: "apaga", text: "Você costuma mandar arquivos .dmg para o Lixo")

    @Test func ruleDestinationAndExtensionAreParsed() {
        #expect(saveRule.destination == "~/Documents/Financeiro" && saveRule.fileExtension == "pdf")
        #expect(trashRule.destination == nil && trashRule.fileExtension == "dmg")
    }

    @Test func suggestsMovingLooseFilesTheWayThePersonUsuallyDoes() throws {
        let pdf = rec(home.appending(path: "Downloads/fatura.pdf"), ageDays: 3, now: now)
        let tooNew = rec(home.appending(path: "Downloads/hoje.pdf"), ageDays: 0.2, now: now)
        let list = SuggestionEngine.make(rules: [saveRule], records: [pdf, tooNew], now: now, home: home)
        let s = try #require(list.first)
        #expect(list.count == 1 && s.records == [pdf] && s.action == .move("~/Documents/Financeiro"))
        #expect(s.basis.contains("6 vezes") && s.canAutomate)
        #expect(s.autoRule?.id == "save:pdf" && s.autoRule?.action == .move("~/Documents/Financeiro"))
    }

    @Test func trashSuggestionsNeedDisposableTypesAndEvidence() {
        let dmg = rec(home.appending(path: "Downloads/app.dmg"), ageDays: 30, now: now)
        #expect(SuggestionEngine.make(rules: [trashRule], records: [dmg], now: now, home: home).count == 1)
        let weak = rule("trash:dmg", kind: "apaga", text: "x", evidence: 2)
        #expect(SuggestionEngine.make(rules: [weak], records: [dmg], now: now, home: home).isEmpty)
        let pdfTrash = rule("trash:pdf", kind: "apaga", text: "x")
        let pdf = rec(home.appending(path: "Downloads/a.pdf"), ageDays: 90, now: now)
        #expect(SuggestionEngine.make(rules: [pdfTrash], records: [pdf], now: now, home: home).isEmpty)
    }

    @Test func installersAndDuplicatesAreSuggestedWithoutAnyRule() {
        let inst = InstalledInstaller(record: rec(home.appending(path: "Downloads/Docker.dmg"), kind: .installer, ageDays: 5, now: now), appName: "Docker")
        let keep = rec(home.appending(path: "Documents/v.mp4"), ageDays: 50, now: now, bytes: 30_000_000)
        let extra = rec(home.appending(path: "Downloads/v.mp4"), ageDays: 10, now: now, bytes: 30_000_000)
        let small = DuplicateGroup(keep: keep, extras: [rec(home.appending(path: "Downloads/s.png"), ageDays: 1, now: now, bytes: 1_000)])
        let list = SuggestionEngine.make(rules: [], records: [], installers: [inst],
                                         duplicates: [DuplicateGroup(keep: keep, extras: [extra]), small], now: now, home: home)
        #expect(Set(list.map(\.id)) == ["installers", "duplicates"])
        #expect(list.allSatisfy { !$0.canAutomate }, "sem regra aprendida não vira automático")
        let onlySmall = SuggestionEngine.make(rules: [], records: [], duplicates: [small], now: now, home: home)
        #expect(onlySmall.isEmpty, "poucas cópias pequenas não valem uma sugestão")
    }

    @Test func mutedTopicsIgnoredRulesAndAutomatedRulesAreSkipped() {
        let pdf = rec(home.appending(path: "Downloads/fatura.pdf"), ageDays: 3, now: now)
        let inst = InstalledInstaller(record: rec(home.appending(path: "Downloads/Docker.dmg"), kind: .installer, ageDays: 5, now: now), appName: "Docker")
        #expect(SuggestionEngine.make(rules: [saveRule], records: [pdf], muted: ["Arquivos .pdf"], now: now, home: home).isEmpty)
        let ignore = rule("ignore:Instaladores", kind: "ignora", text: "x", evidence: 3)
        #expect(SuggestionEngine.make(rules: [ignore], records: [], installers: [inst], now: now, home: home).isEmpty)
        let auto = AutoRule(id: "save:pdf", ext: "pdf", action: .move("~/Documents/Financeiro"))
        #expect(SuggestionEngine.make(rules: [saveRule], records: [pdf], autoRules: [auto], now: now, home: home).isEmpty)
        let off = rule("save:pdf", kind: "salva", text: saveRule.text, enabled: false)
        #expect(SuggestionEngine.make(rules: [off], records: [pdf], now: now, home: home).isEmpty)
    }
}

@Suite struct AutoRuleStorageTests {
    @Test func autoRulesAndMutedTopicsPersistAndForgetAllClearsThem() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let store = try MemoryStore(url: sb.home.appending(path: "memory.sqlite"))
        try await store.setAutoRules([AutoRule(id: "save:pdf", ext: "pdf", action: .move("~/Documents/X"))])
        try await store.setMutedTopics(["Repetidos"])
        #expect(try await store.autoRules().first?.action == .move("~/Documents/X"))
        #expect(try await store.mutedTopics() == ["Repetidos"])
        try await store.forgetAll()
        #expect(try await store.autoRules().isEmpty)
        #expect(try await store.mutedTopics().isEmpty)
    }

    @Test func automaticActionsAreTaggedInTheJournalAndDoNotCountAsAcceptance() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let store = try MemoryStore(url: sb.home.appending(path: "memory.sqlite"))
        let journal = ActionJournal(fileURL: sb.home.appending(path: "journal.json"))
        let executor = ActionExecutor(pathGuard: PathGuard(home: sb.home), journal: journal, memory: store)
        let file = try sb.file("Downloads/a.pdf")
        let entry = try await executor.move(file, into: sb.home.appending(path: "Documents/Financeiro"), automaticTag: "auto:save:pdf")
        #expect(entry.automaticRuleID == "save:pdf")
        let manual = try sb.file("Downloads/b.pdf")
        _ = try await executor.move(manual, into: sb.home.appending(path: "Documents/Financeiro"))
        let kinds = try await store.events(limit: 10, source: .borracha).map(\.kind)
        #expect(kinds.contains("auto") && kinds.contains("accepted"))
        let undone = try await journal.entries().first { $0.id == entry.id }
        #expect(undone?.automaticRuleID == "save:pdf")
    }
}
