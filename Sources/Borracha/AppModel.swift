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

    /// Arquivos sem uso há mais que isso aparecem como "parados".
    var staleDays = 90

    let executor = ActionExecutor()
    let archive = TimeArchive()
    private var scanTask: Task<Void, Never>?

    init() {
        refreshFullDiskAccess()
        Task { await reloadJournal() }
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
            } catch is CancellationError {
                // usuário cancelou
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    func cancelScan() {
        scanTask?.cancel()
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
