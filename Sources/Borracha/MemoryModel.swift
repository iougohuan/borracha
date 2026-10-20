import AppKit
import BorrachaCore

/// Estado da tela Memória e o ciclo de vida do aprendizado (observador de pastas e uso de apps).
@MainActor
@Observable
final class MemoryModel {
    private(set) var isAvailable: Bool
    private(set) var isPaused = false
    private(set) var enabled: [MemorySource: Bool] = Dictionary(uniqueKeysWithValues: MemorySource.allCases.map { ($0, true) })
    private(set) var noticeAcknowledged = true
    private(set) var counts: [MemorySource: Int] = [:]
    private(set) var events: [MemoryEvent] = []
    private(set) var rules: [MemoryRule] = []
    private(set) var autoRules: [AutoRule] = []
    private(set) var mutedTopics: Set<String> = []
    private(set) var topApps: [AppUsageDay] = []
    private(set) var watched: [URL] = []
    private(set) var databaseBytes: Int64 = 0
    private(set) var loaded = false
    var lastError: String?

    @ObservationIgnored let store: MemoryStore?
    @ObservationIgnored private var observer: MemoryObserver?
    @ObservationIgnored private var tracker: AppUsageTracker?

    init(store: MemoryStore?) {
        self.store = store
        isAvailable = store != nil
    }

    var totalEvents: Int { counts.values.reduce(0, +) }
    var isLearning: Bool { isAvailable && !isPaused && enabled.values.contains(true) }

    /// Liga o aprendizado (ligado por padrão; a pessoa vê o aviso e pode desligar a qualquer momento).
    func start() {
        guard let store else { return }
        Task {
            await load()
            let folders = (try? await store.watchedFolders()) ?? []
            let observer = MemoryObserver(store: store, roots: folders)
            self.observer = observer
            await observer.start()
            let tracker = AppUsageTracker(store: store)
            self.tracker = tracker
            tracker.start()
        }
    }

    /// Relê o que a tela mostra. As regras são recalculadas a cada leitura.
    func refresh() async {
        guard let store else { return }
        try? await store.deriveRules()
        await load()
    }

    private func load() async {
        guard let store else { return }
        do {
            isPaused = try await store.isPaused()
            for source in MemorySource.allCases { enabled[source] = try await store.isEnabled(source) }
            noticeAcknowledged = try await store.noticeAcknowledged()
            counts = try await store.eventCounts()
            events = try await store.events(limit: 14)
            rules = try await store.rules()
            autoRules = try await store.autoRules()
            mutedTopics = try await store.mutedTopics()
            topApps = try await store.topApps()
            watched = try await store.watchedFolders()
            databaseBytes = await store.fileSize()
            loaded = true
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: Ações da pessoa

    func setPaused(_ paused: Bool) { act { try await $0.setPaused(paused) } }
    func setEnabled(_ source: MemorySource, _ on: Bool) { act { try await $0.setEnabled(source, on) } }
    func acknowledgeNotice() { act { try await $0.acknowledgeNotice() } }
    func setRuleEnabled(_ rule: MemoryRule, _ on: Bool) { act { try await $0.setRuleEnabled(rule.id, on) } }
    func deleteRule(_ rule: MemoryRule) { act { try await $0.deleteRule(rule.id) } }
    func forgetAll() { act { try await $0.forgetAll() } }

    func addAutoRule(_ rule: AutoRule) {
        act { store in
            var all = try await store.autoRules().filter { $0.id != rule.id }
            all.append(rule)
            try await store.setAutoRules(all)
        }
    }

    func setAutoRule(_ id: String, enabled: Bool) {
        act { store in
            var all = try await store.autoRules()
            if let i = all.firstIndex(where: { $0.id == id }) { all[i].enabled = enabled }
            try await store.setAutoRules(all)
        }
    }

    func deleteAutoRule(_ id: String) {
        act { store in try await store.setAutoRules(try await store.autoRules().filter { $0.id != id }) }
    }

    func mute(_ topic: String) {
        act { store in try await store.setMutedTopics(try await store.mutedTopics().union([topic])) }
    }

    func unmute(_ topic: String) {
        act { store in try await store.setMutedTopics(try await store.mutedTopics().subtracting([topic])) }
    }

    /// "Desligar o aprendizado" do aviso: pausa tudo e fecha o aviso.
    func turnOff() {
        act { store in
            try await store.setPaused(true)
            try await store.acknowledgeNotice()
        }
    }

    func addWatchedFolder(_ url: URL) {
        guard !watched.contains(url) else { return }
        let new = watched + [url]
        act { try await $0.setWatchedFolders(new) }
        Task { await observer?.setRoots(new) }
    }

    func removeWatchedFolder(_ url: URL) {
        let new = watched.filter { $0 != url }
        act { try await $0.setWatchedFolders(new) }
        Task { await observer?.setRoots(new) }
    }

    func exportData() async -> Data? {
        do { return try await store?.exportJSON() } catch { lastError = error.localizedDescription; return nil }
    }

    func importData(_ data: Data) {
        act { _ = try await $0.importJSON(data) }
    }

    /// Só para `--snapshots --seed-memory`: dados de exemplo num banco temporário, para fotografar a tela.
    func seedForSnapshot() async {
        guard let store else { return }
        let today = MemoryStore.dayString(.now)
        for (key, kind, text, evidence, confidence) in [
            ("save:pdf", "salva", "Arquivos .pdf costumam ir para ~/Documents/Financeiro", 6, 0.6),
            ("trash:dmg", "apaga", "Você costuma mandar arquivos .dmg para o Lixo", 4, 0.4),
            ("ignore:Xcode", "ignora", "Você costuma ignorar sugestões sobre Xcode", 3, 0.5),
            ("habit:weekday", "hábito", "Você costuma limpar na sexta", 5, 0.62),
        ] {
            try? await store.upsertRule(key: key, kind: kind, text: text, evidence: evidence, confidence: confidence)
        }
        for event in [
            NewMemoryEvent(date: .now.addingTimeInterval(-300), source: .folders, kind: "created", ext: "pdf", folder: "~/Downloads", origin: "banco.exemplo.com", sizeBand: "<1 MB"),
            NewMemoryEvent(date: .now.addingTimeInterval(-240), source: .folders, kind: "moved", ext: "pdf", folder: "~/Downloads", toFolder: "~/Documents/Financeiro"),
            NewMemoryEvent(date: .now.addingTimeInterval(-3_600), source: .trash, kind: "trashed", ext: "dmg", folder: "~/Downloads"),
            NewMemoryEvent(date: .now.addingTimeInterval(-7_200), source: .borracha, kind: "accepted", ext: "png", folder: "~/Desktop", detail: "arquivar"),
            NewMemoryEvent(date: .now.addingTimeInterval(-10_800), source: .borracha, kind: "undone", detail: "worktree"),
            NewMemoryEvent(date: .now.addingTimeInterval(-86_400), source: .borracha, kind: "ignored", detail: "Xcode"),
        ] { await store.record(event) }
        for (app, seconds) in [("Xcode", 3 * 3_600.0), ("Arc", 2 * 3_600.0), ("Figma", 4_800.0), ("Claude", 2_400.0)] {
            try? await store.addAppUsage(app: app, seconds: seconds, day: today)
        }
        await load()
    }

    /// Sinais que nascem na interface (ex.: "nunca sugerir").
    func record(_ event: NewMemoryEvent) {
        guard let store else { return }
        Task { await store.record(event) }
    }

    private func act(_ work: @escaping @Sendable (MemoryStore) async throws -> Void) {
        guard let store else { return }
        Task {
            do { try await work(store) } catch { lastError = error.localizedDescription }
            await load()
        }
    }
}
