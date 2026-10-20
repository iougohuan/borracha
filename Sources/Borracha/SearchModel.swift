import AppKit
import BorrachaCore

/// Busca de arquivos em linguagem natural: o índice local, a indexação em segundo plano e os resultados.
@MainActor
@Observable
final class SearchModel {
    private(set) var isIndexing = false
    private(set) var indexProgress = (done: 0, total: 0)
    private(set) var indexedCount = 0
    private(set) var indexBytes: Int64 = 0
    private(set) var lastIndexed: Date? = UserDefaults.standard.object(forKey: "searchIndexedAt") as? Date
    private(set) var lastResult: SearchIndexer.Result?
    private(set) var isEnabled = UserDefaults.standard.object(forKey: "searchIndexEnabled") as? Bool ?? true
    private(set) var results: [SearchHit] = []
    private(set) var parsed: ParsedQuery?

    @ObservationIgnored let index: SearchIndex?
    @ObservationIgnored private var task: Task<Void, Never>?

    init() {
        index = try? SearchIndex()
        refreshStats()
    }

    var isAvailable: Bool { index != nil }

    private func refreshStats() {
        indexedCount = index?.count() ?? 0
        indexBytes = index?.fileSize() ?? 0
    }

    /// Lê o que é novo ou mudou nas pastas varridas. Vazio se a pessoa desligou o índice.
    func reindex(records: [FileRecord], roots: [URL]) {
        guard isEnabled, let index, !isIndexing else { return }
        isIndexing = true
        indexProgress = (0, 0)
        task = Task {
            defer { isIndexing = false; refreshStats() }
            do {
                lastResult = try await SearchIndexer(index: index).run(records: records, roots: roots) { done, total in
                    Task { @MainActor in self.indexProgress = (done, total) }
                }
                lastIndexed = .now
                UserDefaults.standard.set(lastIndexed, forKey: "searchIndexedAt")
            } catch {}
        }
    }

    /// Lê as pastas padrão sozinho (sem esperar uma varredura) quando o índice está vazio ou velho.
    func refreshIfStale(roots: [URL] = ScanOptions.defaultRoots()) async {
        guard isEnabled, index != nil, !isIndexing else { return }
        if indexedCount > 0, let last = lastIndexed, Date.now.timeIntervalSince(last) < 6 * 3600 { return }
        guard let report = try? await Scanner.scan(ScanOptions(roots: roots, readSpotlightMetadata: false)) else { return }
        reindex(records: report.records, roots: roots)
    }

    /// "Atualizar agora": ignora a idade do índice.
    func refreshIfStaleForced(roots: [URL] = ScanOptions.defaultRoots()) async {
        guard isEnabled, index != nil, !isIndexing,
              let report = try? await Scanner.scan(ScanOptions(roots: roots, readSpotlightMetadata: false)) else { return }
        reindex(records: report.records, roots: roots)
    }

    func search(_ text: String, limit: Int = 30) async {
        guard let index, isEnabled else { results = []; return }
        let query = QueryParser.parse(text)
        parsed = query
        let found = await Task.detached(priority: .userInitiated) { index.search(query, limit: limit) }.value
        guard !Task.isCancelled else { return }
        results = found
    }

    func hits(for text: String, limit: Int) async -> [SearchHit] {
        guard let index, isEnabled else { return [] }
        let query = QueryParser.parse(text)
        guard !query.isEmpty else { return [] }
        return await Task.detached(priority: .userInitiated) { index.search(query, limit: limit) }.value
    }

    func clearResults() { results = []; parsed = nil }

    /// "Apagar índice e desligar": tira tudo do disco e para de indexar.
    func eraseAndDisable() {
        task?.cancel()
        try? index?.clear()
        setEnabled(false)
        results = []
        refreshStats()
    }

    func setEnabled(_ on: Bool) {
        isEnabled = on
        UserDefaults.standard.set(on, forKey: "searchIndexEnabled")
    }

    func open(_ hit: SearchHit) { NSWorkspace.shared.open(URL(filePath: hit.path)) }
    func reveal(_ hit: SearchHit) { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: hit.path)]) }
}
