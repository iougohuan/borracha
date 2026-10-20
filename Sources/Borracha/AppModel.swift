import AppKit
import BorrachaCore
import Observation

@MainActor
@Observable
final class AppModel {
    private(set) var fullDiskAccess: FullDiskAccess.Status = .unknown
    private(set) var report: ScanReport?
    private(set) var isScanning = false
    private(set) var filesSeen = 0
    private(set) var journal: [JournalEntry] = []
    var lastError: String?

    /// Seção aberta na janela principal (a command bar e o menu bar também mudam).
    var section: SidebarItem = .overview
    /// Atalho global que abre a command bar (⌥⌘B, ou ⌃⌥Espaço se estiver ocupado).
    var hotKeyLabel = "⌥⌘ B"

    /// Arquivos sem uso há mais que isso aparecem como "parados".
    var staleDays = 90

    /// Prints com nome e tema sugeridos, sem os que o usuário ignorou.
    private(set) var screenshots: [ScreenshotSuggestion] = []
    private(set) var isReadingScreenshots = false
    private(set) var screenshotsRead = 0
    private(set) var screenshotsToRead = 0
    private var ignoredScreenshots: Set<String> =
        Set(UserDefaults.standard.stringArray(forKey: "ignoredScreenshots") ?? [])

    /// Cópias idênticas e instaladores de apps já instalados, achados depois de cada varredura.
    private(set) var duplicates: [DuplicateGroup] = []
    private(set) var installers: [InstalledInstaller] = []
    private(set) var isAnalyzing = false
    /// O que cada arquivo parece ser (só quando a pessoa pede "Analisar conteúdo"). Fica na memória do app.
    private(set) var labels: [FileRecord.ID: ContentLabel] = [:]
    private(set) var isClassifying = false
    private(set) var classified = 0
    private(set) var classifyTotal = 0
    /// Sugestões vindas do que o Borracha aprendeu (nada roda sem aceitar).
    private(set) var suggestions: [Suggestion] = []
    /// Recado curto para a pessoa (ex.: "Desliguei a regra automática").
    var notice: String?
    /// Leitura leve de Downloads e Desktop (sem subpastas), para sugerir sem precisar de uma varredura completa.
    private var looseRecords: [FileRecord] = []
    private var dismissedSuggestions: Set<String> = []
    private var autoTask: Task<Void, Never>?
    private var analyzeTask: Task<Void, Never>?
    private var classifyTask: Task<Void, Never>?

    let memoryStore: MemoryStore?
    let executor: ActionExecutor
    let archive = TimeArchive()
    let screenshotReader = ScreenshotReader()
    let dev: DevModel
    let memory: MemoryModel
    let assistant = AssistantModel()
    let monitor = MacMonitor()
    let search = SearchModel()
    private var scanTask: Task<Void, Never>?
    private var ocrTask: Task<Void, Never>?

    init() {
        memoryStore = try? MemoryStore()
        executor = ActionExecutor(memory: memoryStore)
        dev = DevModel(executor: executor, memory: memoryStore)
        memory = MemoryModel(store: memoryStore)
        assistant.attach(self)
        dev.onFinish = { [weak self] in await self?.reloadJournal() }
        dev.onError = { [weak self] in self?.lastError = $0 }
        refreshFullDiskAccess()
        Task { await reloadJournal() }
        memory.start()
        startAutoRules()
    }

    // MARK: Permissões

    func refreshFullDiskAccess() {
        fullDiskAccess = FullDiskAccess.status()
    }

    func openFullDiskAccessSettings() {
        NSWorkspace.shared.open(FullDiskAccess.settingsURL)
    }

    // MARK: Varredura

    var staleRecords: [FileRecord] {
        report?.records.filter { $0.isStale(olderThan: staleDays) } ?? []
    }

    func startScan() {
        guard !isScanning else { return }
        isScanning = true
        filesSeen = 0
        lastError = nil
        scanTask = Task {
            defer { isScanning = false }
            do {
                report = try await Scanner.scan(ScanOptions(roots: ScanOptions.defaultRoots())) { count in
                    Task { @MainActor in self.filesSeen = count }
                }
                readScreenshots()
                analyzeFiles()
                if let records = report?.records { search.reindex(records: records, roots: ScanOptions.defaultRoots()) }
            } catch is CancellationError {
                // usuário cancelou
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    var isBusy: Bool { isScanning || dev.isScanning }

    /// Arquivos e modo dev ao mesmo tempo.
    func scanAll() {
        startScan()
        dev.scan()
    }

    func cancelScan() {
        scanTask?.cancel()
        ocrTask?.cancel()
        analyzeTask?.cancel()
        classifyTask?.cancel()
    }

    // MARK: Duplicatas, instaladores e conteúdo

    var duplicateBytes: Int64 { duplicates.reduce(0) { $0 + $1.reclaimableBytes } }
    var installerBytes: Int64 { installers.reduce(0) { $0 + $1.record.bytes } }

    /// Registros que um plano do Assistente pode usar: parados, cópias extras e instaladores.
    var planFileRecords: [FileRecord] {
        staleRecords + duplicates.flatMap(\.extras) + installers.map(\.record)
    }

    func analyzeFiles() {
        analyzeTask?.cancel()
        let records = report?.records ?? []
        isAnalyzing = true
        analyzeTask = Task {
            defer { isAnalyzing = false }
            let groups = await DuplicateFinder.find(in: records)
            guard !Task.isCancelled else { return }
            duplicates = groups
            installers = InstallerFinder.find(in: records, installedApps: InstallerFinder.installedAppNames())
            await refreshSuggestions()
        }
    }

    /// Lê o começo de PDFs, textos e imagens (no Mac, sem enviar nada) e diz o que cada um parece ser.
    func classifyContent() {
        classifyTask?.cancel()
        let candidates = (report?.records ?? [])
            .filter { [.document, .image, .other].contains($0.kind) }
            .sorted { ($0.lastTouched ?? .distantPast) > ($1.lastTouched ?? .distantPast) }
            .prefix(400)
        let records = Array(candidates)
        classified = 0
        classifyTotal = records.count
        isClassifying = true
        let reader = ContentReader()
        classifyTask = Task {
            defer { isClassifying = false }
            var found: [FileRecord.ID: ContentLabel] = [:]
            for record in records {
                if Task.isCancelled { break }
                let label = await Task.detached(priority: .utility) {
                    ContentClassifier.classify(name: record.url.lastPathComponent,
                                               snippet: reader.read(record)?.text)
                }.value
                if let label { found[record.id] = label }
                classified += 1
            }
            labels = found
        }
    }

    /// Move os arquivos para `~/Arquivo/<tema>/<ano>/<mês>/`.
    func organizeByContent(_ records: [FileRecord]) async {
        for record in records {
            guard let label = labels[record.id] else { continue }
            await perform { try await self.executor.move(record.url, into: self.archive.folder(for: record, label: label)) }
        }
        dropFromReport(records)
        let gone = Set(records.map(\.id).filter { !FileManager.default.fileExists(atPath: $0) })
        labels = labels.filter { !gone.contains($0.key) }
    }

    // MARK: Sugestões e regras automáticas

    /// Recalcula as sugestões com o que já foi aprendido e o que está solto nas pastas.
    func refreshSuggestions() async {
        guard let store = memoryStore else { suggestions = []; return }
        await memory.refresh()
        let autoRules = (try? await store.autoRules()) ?? []
        let muted = (try? await store.mutedTopics()) ?? []
        suggestions = SuggestionEngine.make(
            rules: memory.rules, records: report?.records ?? looseRecords, installers: installers,
            duplicates: duplicates, autoRules: autoRules, muted: muted
        ).filter { !dismissedSuggestions.contains($0.id) }
    }

    func accept(_ suggestion: Suggestion) async {
        await run(suggestion, tag: nil)
        await refreshSuggestions()
    }

    /// "Sempre fazer isso": liga a regra automática e já aplica agora.
    func alwaysDo(_ suggestion: Suggestion) async {
        guard let rule = suggestion.autoRule else { return await accept(suggestion) }
        memory.addAutoRule(rule)
        await run(suggestion, tag: nil)
        let sentence = rule.text.prefix(1).lowercased() + rule.text.dropFirst()
        notice = String(localized: "Pronto. Daqui para frente, \(sentence). Dá para desligar na tela Memória e desfazer tudo pelo Diário.")
        await refreshSuggestions()
    }

    /// "Agora não": some por esta sessão e conta como "ignorou" (depois de 2 vezes o Borracha para de sugerir).
    func dismiss(_ suggestion: Suggestion) async {
        dismissedSuggestions.insert(suggestion.id)
        memory.record(NewMemoryEvent(source: .borracha, kind: "ignored", detail: suggestion.topic))
        await refreshSuggestions()
    }

    func neverSuggest(_ suggestion: Suggestion) async {
        memory.mute(suggestion.topic)
        try? await Task.sleep(for: .milliseconds(200))
        await refreshSuggestions()
    }

    private func run(_ suggestion: Suggestion, tag: String?) async {
        for record in suggestion.records {
            switch suggestion.action {
            case .trash: await perform { try await self.executor.trash(record.url, automaticTag: tag) }
            case .move(let folder):
                let directory = URL(filePath: (folder as NSString).expandingTildeInPath, directoryHint: .isDirectory)
                await perform { try await self.executor.move(record.url, into: directory, automaticTag: tag) }
            }
        }
        dropFromReport(suggestion.records)
    }

    /// Aplica as regras automáticas ligadas: na abertura e a cada 10 minutos, só nas pastas Downloads e Desktop.
    private func startAutoRules() {
        autoTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            await self?.search.refreshIfStale()
            while !Task.isCancelled {
                await self?.runAutoRules()
                try? await Task.sleep(for: .seconds(600))
            }
        }
    }

    func runAutoRules() async {
        guard let store = memoryStore else { return }
        let fresh = try? await Scanner.scan(ScanOptions(roots: AutoPolicy.sourceFolders(), maxDepth: 1,
                                                        readSpotlightMetadata: false))
        guard let records = fresh?.records else { return }
        looseRecords = records
        let rules = (try? await store.autoRules()) ?? []
        guard rules.contains(where: \.enabled) else { return await refreshSuggestions() }
        var moved: [FileRecord] = []
        for rule in rules where rule.enabled {
            for record in AutoPolicy.matches(rule, in: records) {
                do {
                    switch rule.action {
                    case .trash: try await executor.trash(record.url, automaticTag: rule.journalTag)
                    case .move(let folder):
                        let directory = URL(filePath: (folder as NSString).expandingTildeInPath, directoryHint: .isDirectory)
                        try await executor.move(record.url, into: directory, automaticTag: rule.journalTag)
                    }
                    moved.append(record)
                } catch {
                    lastError = String(localized: "Regra automática: \(record.url.lastPathComponent): \(error.localizedDescription)")
                }
            }
        }
        if !moved.isEmpty {
            await reloadJournal()
            dropFromReport(moved)
            looseRecords.removeAll { record in moved.contains { $0.url == record.url } }
        }
        await refreshSuggestions()
    }

    // MARK: Prints

    var screenshotGroups: [ScreenshotGroup] {
        ScreenshotGrouper.group(screenshots)
    }

    /// OCR local de todos os prints do último scan (com cache), depois nomes e grupos.
    func readScreenshots() {
        ocrTask?.cancel()
        let records = report?.records.filter {
            $0.kind == .screenshot && !ignoredScreenshots.contains($0.id)
        } ?? []
        screenshotsToRead = records.count
        screenshotsRead = 0
        isReadingScreenshots = true
        ocrTask = Task {
            defer { isReadingScreenshots = false }
            let results = await screenshotReader.read(records) { done in
                Task { @MainActor in self.screenshotsRead = done }
            }
            guard !Task.isCancelled else { return }
            screenshots = records
                .map { ScreenshotSuggestion(record: $0, ocr: results[$0.url]) }
                .filter { $0.suggestedName != $0.record.url.lastPathComponent }
        }
    }

    /// Renomeia e move cada print para a pasta de tempo. Uma entrada no diário por print.
    func organize(_ items: [ScreenshotSuggestion]) async {
        for item in items {
            await perform {
                try await self.executor.rename(item.record.url, to: item.suggestedName,
                                               in: self.archive.folder(for: item.record))
            }
        }
        let records = items.map(\.record)
        dropFromReport(records)
        let gone = Set(records.map(\.id).filter { !FileManager.default.fileExists(atPath: $0) })
        screenshots.removeAll { gone.contains($0.id) }
    }

    func ignore(_ items: [ScreenshotSuggestion]) {
        let ids = Set(items.map(\.id))
        ignoredScreenshots.formUnion(ids)
        UserDefaults.standard.set(Array(ignoredScreenshots), forKey: "ignoredScreenshots")
        screenshots.removeAll { ids.contains($0.id) }
        memory.record(NewMemoryEvent(source: .borracha, kind: "ignored", detail: "Prints"))
    }

    // MARK: Ações

    func archiveByDate(_ records: [FileRecord]) async {
        for record in records {
            await perform { try await self.executor.move(record.url, into: self.archive.folder(for: record)) }
        }
        dropFromReport(records)
    }

    func trash(_ records: [FileRecord]) async {
        for record in records {
            await perform { try await self.executor.trash(record.url) }
        }
        dropFromReport(records)
    }

    func undo(_ entry: JournalEntry) async {
        await perform { try await self.executor.undo(entry) }
        // Desfazer algo que o Borracha fez sozinho é um "não": desliga a regra para não repetir.
        if let ruleID = entry.automaticRuleID {
            memory.setAutoRule(ruleID, enabled: false)
            notice = String(localized: "Desfeito. Desliguei essa regra automática para o Borracha não repetir. Dá para religar na tela Memória.")
        }
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func perform(_ action: @escaping () async throws -> Void) async {
        do {
            try await action()
        } catch {
            lastError = error.localizedDescription
        }
        await reloadJournal()
    }

    private func reloadJournal() async {
        journal = (try? await executor.journal.entries()) ?? []
    }

    private func dropFromReport(_ records: [FileRecord]) {
        // Só tira do relatório o que de fato saiu do lugar (uma ação pode ter falhado).
        let gone = records.map(\.url).filter { !FileManager.default.fileExists(atPath: $0.path) }
        report = report?.removing(Set(gone))
        let goneSet = Set(gone)
        duplicates = duplicates.compactMap { group in
            let extras = group.extras.filter { !goneSet.contains($0.url) }
            return extras.isEmpty || goneSet.contains(group.keep.url) ? nil : DuplicateGroup(keep: group.keep, extras: extras)
        }
        installers.removeAll { goneSet.contains($0.record.url) }
    }
}

extension Int64 {
    var formattedBytes: String {
        ByteCountFormatter.string(fromByteCount: self, countStyle: .file)
    }
}
