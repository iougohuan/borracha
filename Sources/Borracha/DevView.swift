import BorrachaCore
import SwiftUI

struct DevView: View {
    @Environment(AppModel.self) private var model
    @State private var confirm = false

    var body: some View {
        let dev = model.dev
        Group {
            if let report = dev.report {
                VStack(spacing: 0) {
                    header(report)
                    Divider()
                    List {
                        ForEach(report.notes, id: \.self) { note in
                            Label(note, systemImage: "info.circle").foregroundStyle(.secondary)
                        }
                        ForEach(DevCategory.allCases, id: \.self) { category in
                            let items = report.items(in: category)
                            if !items.isEmpty {
                                Section {
                                    ForEach(items) { DevRow(item: $0) }
                                } header: {
                                    categoryHeader(category, items: items)
                                }
                            }
                        }
                    }
                    .overlay {
                        if report.items.isEmpty {
                            ContentUnavailableView("Nada para limpar", systemImage: "checkmark.seal",
                                                   description: Text("Nenhum worktree, cache ou build esquecido."))
                        }
                    }
                    Divider()
                    footer
                }
            } else if dev.isScanning {
                ProgressView("Olhando projetos, worktrees, Xcode, Docker e processos…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView {
                    Label("Modo dev", systemImage: "hammer")
                } description: {
                    Text("Encontra worktrees prontos para sair, node_modules e builds de projetos parados, DerivedData, simuladores, Docker, caches de ferramentas e servidores esquecidos rodando.")
                } actions: {
                    Button("Escanear modo dev", action: dev.scan).buttonStyle(.borderedProminent)
                }
            }
        }
        .confirmationDialog(confirmTitle, isPresented: $confirm) {
            Button("Limpar", role: .destructive) {
                Task { await dev.apply(dev.selectedItems) }
            }
        } message: {
            Text(confirmMessage)
        }
    }

    private func header(_ report: DevReport) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 24) {
            stat("Dá para liberar", report.reclaimableBytes.formattedBytes)
            stat("Seguro", report.safeBytes.formattedBytes)
            let memory = report.items(in: .processes).reduce(0) { $0 + ($1.memoryBytes ?? 0) }
            if memory > 0 { stat("Memória em processos", memory.formattedBytes) }
            Spacer()
            Text(String(format: "%.1f s", report.duration)).font(.caption).foregroundStyle(.secondary)
            Button("Escanear de novo", systemImage: "arrow.clockwise", action: model.dev.scan)
                .disabled(model.dev.isScanning)
        }
        .padding()
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title2.weight(.semibold)).monospacedDigit()
        }
    }

    private func categoryHeader(_ category: DevCategory, items: [DevItem]) -> some View {
        let actionable = items.filter(\.action.isActionable)
        let allSelected = !actionable.isEmpty && actionable.allSatisfy { model.dev.selection.contains($0.id) }
        return HStack {
            Label(category.label, systemImage: category.icon)
            Spacer()
            if category == .processes {
                Text(items.reduce(0) { $0 + ($1.memoryBytes ?? 0) }.formattedBytes + " de memória")
            } else {
                Text(items.reduce(0) { $0 + $1.bytes }.formattedBytes)
            }
            Button(allSelected ? "Desmarcar" : "Marcar tudo") {
                let ids = actionable.map(\.id)
                if allSelected { model.dev.selection.subtract(ids) } else { model.dev.selection.formUnion(ids) }
            }
            .buttonStyle(.link)
            .disabled(actionable.isEmpty)
        }
    }

    private var footer: some View {
        let selected = model.dev.selectedItems
        let bytes = selected.reduce(0) { $0 + $1.bytes }
        let irreversible = selected.filter { !$0.action.isReversible }.count
        return HStack {
            Text("\(selected.count) selecionados · \(bytes.formattedBytes)")
            if irreversible > 0 {
                Label("\(irreversible) sem desfazer", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            Spacer()
            if model.dev.isApplying { ProgressView().controlSize(.small) }
            Button("Limpar selecionados") { confirm = true }
                .buttonStyle(.borderedProminent)
                .disabled(selected.isEmpty || model.dev.isApplying)
        }
        .padding()
    }

    private var confirmTitle: String {
        "Limpar \(model.dev.selectedItems.count) itens?"
    }

    private var confirmMessage: String {
        let selected = model.dev.selectedItems
        let irreversible = selected.filter { !$0.action.isReversible }
        var lines = ["Pastas vão para o Lixo e worktrees são removidos mantendo o branch; dá para desfazer pelo Diário."]
        if !irreversible.isEmpty {
            lines.append("\(irreversible.count) ações não têm desfazer: " +
                         irreversible.prefix(4).map(\.title).joined(separator: ", ") +
                         (irreversible.count > 4 ? "…" : "."))
        }
        return lines.joined(separator: "\n\n")
    }
}

struct DevRow: View {
    @Environment(AppModel.self) private var model
    let item: DevItem

    var body: some View {
        let selected = Binding(
            get: { model.dev.selection.contains(item.id) },
            set: { on in
                if on { model.dev.selection.insert(item.id) } else { model.dev.selection.remove(item.id) }
            }
        )
        HStack(alignment: .top, spacing: 10) {
            Toggle("", isOn: selected)
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(!item.action.isActionable)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.title).fontWeight(.medium)
                    SafetyBadge(safety: item.safety)
                    if item.action.isActionable && !item.action.isReversible {
                        Image(systemName: "arrow.uturn.backward.circle.badge.ellipsis")
                            .foregroundStyle(.orange)
                            .help("Esta ação não pode ser desfeita.")
                    }
                }
                if !item.detail.isEmpty {
                    Text(item.detail).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Text(item.reason).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                if let memory = item.memoryBytes {
                    Text(memory.formattedBytes).monospacedDigit()
                } else {
                    Text(item.bytes.formattedBytes).monospacedDigit()
                }
                if let path = item.path {
                    Button("Mostrar") { model.revealInFinder(path) }
                        .buttonStyle(.link).font(.caption)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

struct SafetyBadge: View {
    let safety: DevSafety

    var body: some View {
        Text(safety == .safe ? "Seguro" : "Revisar")
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .foregroundStyle(safety == .safe ? .green : .orange)
            .background((safety == .safe ? Color.green : Color.orange).opacity(0.15), in: .capsule)
    }
}
