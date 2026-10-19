import Foundation
import Testing
@testable import BorrachaCore

private func makeStore(_ sb: Sandbox) throws -> MemoryStore {
    try MemoryStore(url: sb.home.appending(path: "memory.sqlite"))
}

private func waitFor(timeout: Double = 12, _ condition: () async -> Bool) async -> Bool {
    let end = Date.now.addingTimeInterval(timeout)
    while Date.now < end {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(250))
    }
    return await condition()
}

@Suite struct MemoryStoreTests {
    @Test func recordsAndRespectsSourcesAndPause() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let store = try makeStore(sb)

        #expect(await store.record(NewMemoryEvent(source: .folders, kind: "created", ext: "pdf", folder: "~/Downloads", origin: "banco.com")))
        #expect(try await store.events().count == 1)
        let event = try #require(try await store.events().first)
        #expect(event.ext == "pdf" && event.origin == "banco.com" && event.source == .folders)

        try await store.setEnabled(.folders, false)
        #expect(await !store.record(NewMemoryEvent(source: .folders, kind: "created", ext: "png")))
        #expect(await store.record(NewMemoryEvent(source: .trash, kind: "trashed", ext: "dmg")))

        try await store.setPaused(true)
        #expect(await !store.record(NewMemoryEvent(source: .trash, kind: "trashed", ext: "dmg")))
        try await store.setPaused(false)
        #expect(try await store.eventCounts() == [.folders: 1, .trash: 1])
    }

    @Test func oldEventsExpireButRulesStay() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let url = sb.home.appending(path: "memory.sqlite")
        var store: MemoryStore? = try MemoryStore(url: url)
        let old = Date.now.addingTimeInterval(-Double(MemoryStore.eventRetentionDays + 5) * 86_400)
        await store?.record(NewMemoryEvent(date: old, source: .trash, kind: "trashed", ext: "zip"))
        await store?.record(NewMemoryEvent(source: .trash, kind: "trashed", ext: "dmg"))
        try await store?.upsertRule(key: "k", kind: "apaga", text: "x", evidence: 3, confidence: 0.3)
        store = nil

        let reopened = try MemoryStore(url: url) // abrir expira o que passou de 90 dias
        #expect(try await reopened.events().map(\.ext) == ["dmg"])
        #expect(try await reopened.rules().count == 1)
    }

    @Test func derivesReadableRulesAndKeepsUserChoices() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let store = try makeStore(sb)
        for _ in 0..<4 {
            await store.record(NewMemoryEvent(source: .folders, kind: "moved", ext: "pdf", folder: "~/Downloads", toFolder: "~/Documents/Financeiro"))
        }
        await store.record(NewMemoryEvent(source: .folders, kind: "moved", ext: "png", folder: "~/Downloads", toFolder: "~/Pictures")) // só 1: não vira regra
        for _ in 0..<3 { await store.record(NewMemoryEvent(source: .trash, kind: "trashed", ext: "dmg", folder: "~/Downloads")) }
        for _ in 0..<2 { await store.record(NewMemoryEvent(source: .borracha, kind: "ignored", detail: "Xcode DeviceSupport")) }

        try await store.deriveRules()
        let rules = try await store.rules()
        let texts = rules.map(\.text)
        #expect(texts.contains("Arquivos .pdf costumam ir para ~/Documents/Financeiro"))
        #expect(texts.contains("Você costuma mandar arquivos .dmg para o Lixo"))
        #expect(texts.contains("Você costuma ignorar sugestões sobre Xcode DeviceSupport"))
        #expect(!texts.contains { $0.contains(".png") })
        #expect(rules.first { $0.key == "save:pdf" }?.evidence == 4)

        // Rodar de novo não duplica, e uma regra desligada continua desligada.
        let pdf = try #require(rules.first { $0.key == "save:pdf" })
        try await store.setRuleEnabled(pdf.id, false)
        try await store.deriveRules()
        let again = try await store.rules()
        #expect(again.count == rules.count)
        #expect(again.first { $0.key == "save:pdf" }?.enabled == false)
    }

    @Test func weekdayHabitNeedsAMajority() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let store = try makeStore(sb)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        // 2026-10-16 é uma sexta-feira.
        let friday = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 16, hour: 10)))
        for week in 0..<4 {
            await store.record(NewMemoryEvent(date: friday.addingTimeInterval(Double(-week) * 7 * 86_400), source: .borracha, kind: "accepted"))
        }
        try await store.deriveRules(calendar: calendar)
        #expect(try await store.rules().contains { $0.text == "Você costuma limpar na sexta" })
    }

    @Test func appUsageAddsUpPerDay() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let store = try makeStore(sb)
        let today = MemoryStore.dayString(.now)
        try await store.addAppUsage(app: "Xcode", seconds: 600, day: today)
        try await store.addAppUsage(app: "Xcode", seconds: 300, day: today)
        try await store.addAppUsage(app: "Arc", seconds: 100, day: today)
        let top = try await store.topApps()
        #expect(top == [AppUsageDay(app: "Xcode", seconds: 900), AppUsageDay(app: "Arc", seconds: 100)])
        try await store.setEnabled(.apps, false)
        try await store.addAppUsage(app: "Arc", seconds: 999, day: today)
        #expect(try await store.topApps().last?.seconds == 100)
    }

    @Test func exportImportAndForget() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let store = try makeStore(sb)
        await store.record(NewMemoryEvent(source: .folders, kind: "moved", ext: "pdf", folder: "~/Downloads", toFolder: "~/Documents/X"))
        try await store.upsertRule(key: "save:pdf", kind: "salva", text: "Arquivos .pdf costumam ir para ~/Documents/X", evidence: 5, confidence: 0.5)
        try await store.addAppUsage(app: "Xcode", seconds: 60, day: MemoryStore.dayString(.now))

        let export = try await store.exportJSON()
        let text = String(decoding: export, as: UTF8.self)
        #expect(text.contains("\"app\" : \"Borracha\"") && text.contains("~/Documents/X"))
        #expect(!text.contains(sb.home.path), "a exportação não pode vazar caminhos reais")

        try await store.forgetAll()
        #expect(try await store.events().isEmpty)
        #expect(try await store.rules().isEmpty)
        #expect(try await store.topApps().isEmpty)

        let other = try MemoryStore(url: sb.home.appending(path: "other.sqlite"))
        #expect(try await other.importJSON(export) == 3)
        #expect(try await other.events().count == 1)
        #expect(try await other.rules().count == 1)
        await #expect(throws: MemoryError.invalidExport) { try await other.importJSON(Data("{}".utf8)) }
    }
}

@Suite struct MemoryObserverTests {
    /// Home de mentira com Downloads, Documents e um Lixo, e um observador de verdade (FSEvents).
    func setUp(_ sb: Sandbox) async throws -> (MemoryStore, MemoryObserver, trash: URL) {
        let store = try makeStore(sb)
        let trash = sb.home.appending(path: ".Trash", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        let observer = MemoryObserver(store: store,
                                      roots: [sb.home.appending(path: "Downloads"), sb.home.appending(path: "Documents")],
                                      trashDir: trash, home: sb.home, settleDelay: .milliseconds(300))
        await observer.start()
        try await Task.sleep(for: .seconds(1.5)) // o índice inicial e o stream precisam estar de pé
        return (store, observer, trash)
    }

    @Test func seesSavesMovesTrashAndDepartures() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let (store, observer, trash) = try await setUp(sb)
        defer { Task { await observer.stop() } }

        // 1. Um arquivo novo em Downloads.
        let file = try sb.file("Downloads/extrato.pdf", bytes: 5_000)
        #expect(await waitFor { (try? await store.events().contains { $0.kind == "created" && $0.ext == "pdf" && $0.folder == "~/Downloads" }) == true })

        // 2. Movido para outra pasta observada.
        let dest = sb.home.appending(path: "Documents/Financeiro")
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let moved = dest.appending(path: "extrato.pdf")
        try FileManager.default.moveItem(at: file, to: moved)
        #expect(await waitFor { (try? await store.events().contains {
            $0.kind == "moved" && $0.folder == "~/Downloads" && $0.toFolder == "~/Documents/Financeiro" && $0.ext == "pdf"
        }) == true })

        // 3. Outro arquivo vai para o Lixo.
        let installer = try sb.file("Downloads/app.dmg", bytes: 8_000)
        #expect(await waitFor { (try? await store.events().contains { $0.kind == "created" && $0.ext == "dmg" }) == true })
        try FileManager.default.moveItem(at: installer, to: trash.appending(path: "app.dmg"))
        #expect(await waitFor { (try? await store.events().contains { $0.kind == "trashed" && $0.ext == "dmg" && $0.folder == "~/Downloads" }) == true })

        // 4. Um terceiro sai para uma pasta que não é observada (e o Spotlight não acha na pasta temporária).
        let zip = try sb.file("Downloads/dados.zip", bytes: 3_000)
        #expect(await waitFor { (try? await store.events().contains { $0.kind == "created" && $0.ext == "zip" }) == true })
        let elsewhere = sb.home.appending(path: "Projetos")
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: zip, to: elsewhere.appending(path: "dados.zip"))
        #expect(await waitFor(timeout: 20) { (try? await store.events().contains {
            ($0.kind == "left" || $0.kind == "moved") && $0.ext == "zip" && $0.folder == "~/Downloads"
        }) == true })

        // O nome do arquivo nunca vai para o banco.
        let everything = try await store.events().map { "\($0.ext)\($0.folder)\($0.toFolder)\($0.origin)\($0.detail)" }.joined()
        #expect(!everything.contains("extrato") && !everything.contains("dados"))
    }

    @Test func ignoresTemporaryFilesAndSelfInflictedChanges() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let (store, observer, _) = try await setUp(sb)
        defer { Task { await observer.stop() } }

        try sb.file("Downloads/video.mp4.crdownload", bytes: 2_000)
        try sb.file("Downloads/.hidden.txt", bytes: 100)
        let own = sb.home.appending(path: "Downloads/feito-pelo-borracha.txt")
        await store.markSelfInflicted([own])
        try Data("x".utf8).write(to: own)
        try sb.file("Downloads/normal.txt", bytes: 200)

        #expect(await waitFor { (try? await store.events().contains { $0.ext == "txt" }) == true })
        try await Task.sleep(for: .seconds(1.5))
        let events = try await store.events()
        #expect(events.filter { $0.kind == "created" }.count == 1, "só normal.txt conta: \(events.map(\.ext))")
        #expect(!events.contains { $0.ext == "crdownload" })
    }

    @Test func pausedMemoryRecordsNothing() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let (store, observer, _) = try await setUp(sb)
        defer { Task { await observer.stop() } }
        try await store.setPaused(true)
        try sb.file("Downloads/pausado.pdf", bytes: 1_000)
        try await Task.sleep(for: .seconds(2.5))
        #expect(try await store.events().isEmpty)
    }

    @Test func sizeBands() {
        #expect(MemoryObserver.sizeBand(50_000) == "<100 KB")
        #expect(MemoryObserver.sizeBand(5_000_000) == "<10 MB")
        #expect(MemoryObserver.sizeBand(2_000_000_000) == "≥1 GB")
    }
}


@Suite struct ExecutorMemoryTests {
    @Test func acceptedAndUndoneActionsAreRememberedWithoutFileNames() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let store = try makeStore(sb)
        let executor = ActionExecutor(pathGuard: PathGuard(home: sb.home),
                                      journal: ActionJournal(fileURL: sb.home.appending(path: "j.json")),
                                      backupRoot: sb.home.appending(path: "backups"), memory: store)
        let secret = try sb.file("Downloads/segredo-do-cliente.pdf", bytes: 3_000)

        let entry = try await executor.move(secret, into: sb.home.appending(path: "Arquivo/2026"))
        try await executor.undo(entry)

        let events = try await store.events()
        #expect(events.map(\.kind) == ["undone", "accepted"])
        #expect(events.allSatisfy { $0.source == .borracha && $0.ext == "pdf" && $0.detail == "arquivar" })
        #expect(events.last?.folder == "~/Downloads")
        let text = events.map { "\($0.ext)\($0.folder)\($0.toFolder)\($0.origin)\($0.detail)" }.joined()
        #expect(!text.contains("segredo") && !text.contains("cliente"), "o nome do arquivo não pode ir para a memória")
    }

    @Test func pausedMemoryAndNoStoreStillLetActionsWork() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let store = try makeStore(sb)
        try await store.setPaused(true)
        let paused = ActionExecutor(pathGuard: PathGuard(home: sb.home),
                                    journal: ActionJournal(fileURL: sb.home.appending(path: "j1.json")), memory: store)
        _ = try await paused.move(try sb.file("Downloads/a.txt"), into: sb.home.appending(path: "Arquivo"))
        #expect(try await store.events().isEmpty)

        let without = ActionExecutor(pathGuard: PathGuard(home: sb.home),
                                     journal: ActionJournal(fileURL: sb.home.appending(path: "j2.json")))
        _ = try await without.move(try sb.file("Downloads/b.txt"), into: sb.home.appending(path: "Arquivo"))
    }

    @Test func trashByTheAppIsNotCountedAsTheUsersHabit() async throws {
        let sb = try Sandbox(); defer { sb.cleanUp() }
        let store = try makeStore(sb)
        let observer = MemoryObserver(store: store, roots: [sb.home.appending(path: "Downloads")],
                                      trashDir: sb.home.appending(path: ".Trash"), home: sb.home, settleDelay: .milliseconds(300))
        try FileManager.default.createDirectory(at: sb.home.appending(path: ".Trash"), withIntermediateDirectories: true)
        let file = try sb.file("Downloads/feito.dmg", bytes: 2_000)
        await observer.start()
        try await Task.sleep(for: .seconds(1.5))
        defer { Task { await observer.stop() } }

        // O arquivo já existia no índice; o Borracha o manda para o Lixo.
        let executor = ActionExecutor(pathGuard: PathGuard(home: sb.home),
                                      journal: ActionJournal(fileURL: sb.home.appending(path: "j.json")), memory: store)
        await store.markSelfInflicted([file])
        var resulting: NSURL?
        try FileManager.default.trashItem(at: file, resultingItemURL: &resulting)
        _ = executor // o trash real vai para ~/.Trash do usuário; aqui só importa a marcação
        try await Task.sleep(for: .seconds(3))
        let events = try await store.events()
        #expect(!events.contains { $0.kind == "trashed" || $0.kind == "left" || $0.kind == "moved" }, "\(events.map(\.kind))")
        if let trashed = resulting as URL? { try? FileManager.default.removeItem(at: trashed) }
    }
}
