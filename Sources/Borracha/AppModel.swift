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

    let memoryStore: MemoryStore?
    let executor: ActionExecutor
    let archive = TimeArchive()
    let screenshotReader = ScreenshotReader()
    let dev: DevModel
    let memory: MemoryModel
    let assistant = AssistantModel()
    let monitor = MacMonitor()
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
    }
}

extension Int64 {
    var formattedBytes: String {
        ByteCountFormatter.string(fromByteCount: self, countStyle: .file)
    }
}
