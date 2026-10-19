import BorrachaCore
import Foundation

/// Estado e ações do modo dev, separados do resto do AppModel.
@MainActor
@Observable
final class DevModel {
    private(set) var report: DevReport?
    private(set) var isScanning = false
    private(set) var isApplying = false
    var selection = Set<DevItem.ID>()

    @ObservationIgnored private let executor: ActionExecutor
    /// Chamado depois de aplicar ações (para recarregar o diário).
    @ObservationIgnored var onFinish: () async -> Void = {}
    @ObservationIgnored var onError: (String) -> Void = { _ in }

    init(executor: ActionExecutor) {
        self.executor = executor
    }

    var selectedItems: [DevItem] {
        report?.items.filter { selection.contains($0.id) && $0.action.isActionable } ?? []
    }

    func scan() {
        guard !isScanning else { return }
        isScanning = true
        Task {
            let result = await DevScanner.scan()
            report = result
            // Pré-seleciona só o que é seguro e reversível. Processos e comandos irreversíveis
            // ficam para o usuário marcar.
            selection = Set(result.items.filter {
                $0.safety == .safe && $0.action.isReversible
            }.map(\.id))
            isScanning = false
        }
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
