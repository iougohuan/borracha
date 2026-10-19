import BorrachaCore
import Foundation

/// Estado e ações do modo dev, separados do resto do AppModel.
@MainActor
@Observable
final class DevModel {
    private(set) var report: DevReport?
    private(set) var isScanning = false
    private(set) var isApplying = false
    private(set) var scannedAt: Date?
    /// Itens marcados para a limpeza em lote.
    var selection = Set<DevItem.ID>()
    /// Item aberto no inspector.
    var focusedID: DevItem.ID?
    /// nil = todos os níveis.
    var filter: DevSafety?
    var search = ""

    /// Itens que o usuário pediu para nunca mais sugerir.
    private(set) var ignored: Set<String> =
        Set(UserDefaults.standard.stringArray(forKey: "devIgnored") ?? [])

    @ObservationIgnored private let executor: ActionExecutor
    @ObservationIgnored private let memory: MemoryStore?
    /// Chamado depois de aplicar ações (para recarregar o diário).
    @ObservationIgnored var onFinish: () async -> Void = {}
    @ObservationIgnored var onError: (String) -> Void = { _ in }

    init(executor: ActionExecutor, memory: MemoryStore? = nil) {
        self.executor = executor
        self.memory = memory
    }

    /// Itens do relatório, sem os ignorados.
    var allItems: [DevItem] {
        report?.items.filter { !ignored.contains($0.id) } ?? []
    }

    /// Itens depois do filtro de risco e da busca.
    var visibleItems: [DevItem] {
        let words = search.lowercased().split(separator: " ").map(String.init)
        return allItems.filter { item in
            (filter == nil || item.safety == filter)
                && (words.isEmpty || words.allSatisfy {
                    (item.title + " " + item.detail).lowercased().contains($0)
                })
        }
    }

    var focusedItem: DevItem? {
        allItems.first { $0.id == focusedID }
    }

    var selectedItems: [DevItem] {
        allItems.filter { selection.contains($0.id) && $0.action.isActionable }
    }

    func count(_ safety: DevSafety) -> Int {
        allItems.filter { $0.safety == safety }.count
    }

    func bytes(_ safety: DevSafety) -> Int64 {
        allItems.filter { $0.safety == safety && $0.category != .processes }.reduce(0) { $0 + $1.bytes }
    }

    func scan() {
        guard !isScanning else { return }
        isScanning = true
        Task {
            let result = await DevScanner.scan()
            report = result
            scannedAt = .now
            // Pré-seleciona só o que é seguro e reversível. Processos e comandos
            // irreversíveis ficam para o usuário marcar.
            selection = Set(result.items.filter {
                $0.safety == .safe && $0.action.isReversible
            }.map(\.id))
            if focusedID == nil || !result.items.contains(where: { $0.id == focusedID }) {
                focusedID = result.items.first?.id
            }
            isScanning = false
        }
    }

    /// Vindo da command bar: marca só estes itens e abre o primeiro no inspector.
    func reviewSelection(_ items: [DevItem]) {
        filter = nil
        search = ""
        selection = Set(items.filter(\.action.isActionable).map(\.id))
        focusedID = items.first?.id
    }

    func ignore(_ item: DevItem) {
        ignored.insert(item.id)
        UserDefaults.standard.set(Array(ignored), forKey: "devIgnored")
        if let memory {
            let category = item.category.label
            Task { await memory.record(NewMemoryEvent(source: .borracha, kind: "ignored", detail: category)) }
        }
        selection.remove(item.id)
        if focusedID == item.id { focusedID = visibleItems.first?.id }
    }

    func apply(_ items: [DevItem]) async {
        isApplying = true
        var done = Set<String>()
        for item in items {
            do {
                try await execute(item)
                done.insert(item.id)
            } catch {
                onError("\(item.title): \(error.localizedDescription)")
            }
        }
        report = report?.removing(done)
        selection.subtract(done)
        if let focusedID, done.contains(focusedID) { self.focusedID = visibleItems.first?.id }
        isApplying = false
        await onFinish()
    }

    private func execute(_ item: DevItem) async throws {
        switch item.action {
        case .trash(let url):
            try await executor.trash(url)
        case .removeWorktree(let repo, let path, let ref, let isBranch):
            try await executor.removeWorktree(repo: repo, path: path, ref: ref, isBranch: isBranch)
        case .command(let tool, let arguments):
            try await executor.runCommand(tool: tool, arguments: arguments, bytes: item.bytes)
        case .terminate(let pid):
            try await executor.terminate(pid: pid, name: item.title, memoryBytes: item.memoryBytes ?? 0)
        case .none:
            break
        }
    }
}
