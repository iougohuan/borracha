import BorrachaCore
import SwiftUI

/// Modo dev: lista por categoria à esquerda, inspector do item à direita
/// e uma barra fixa com o lote selecionado (padrão do mockup).
struct DevView: View {
    @Environment(AppModel.self) private var model
    @State private var confirm: [DevItem] = []

    var body: some View {
        let dev = model.dev
        Group {
            if dev.report != nil {
                VStack(spacing: 0) {
                    header
                    Divider()
                    HStack(spacing: 0) {
                        list
                        Divider()
                        inspector.frame(width: 320)
                    }
                    Divider()
                    footer
                }
            } else if dev.isScanning {
                ProgressView("Olhando projetos, worktrees, Xcode, Docker e processos…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView {
                    Label("Modo dev", systemImage: "chevron.left.forwardslash.chevron.right")
                } description: {
                    Text("Encontra worktrees prontos para sair, node_modules e builds de projetos parados, DerivedData, simuladores, Docker, caches de ferramentas e servidores esquecidos rodando.")
                } actions: {
                    Button("Escanear modo dev", action: dev.scan).buttonStyle(.accent)
                }
            }
        }
        .confirmationDialog(confirmTitle, isPresented: .init(
            get: { !confirm.isEmpty }, set: { if !$0 { confirm = [] } }
        )) {
            Button(confirmButton, role: .destructive) {
                let items = confirm
                Task { await model.dev.apply(items) }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text(confirmMessage)
        }
    }

    // MARK: Cabeçalho e filtros

    private var header: some View {
        @Bindable var dev = model.dev
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Dev").font(.largeTitle.weight(.bold))
                    Text(subtitle).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Filtrar por projeto ou branch", text: $dev.search)
                        .textFieldStyle(.plain)
                        .frame(width: 200)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .glass(cornerRadius: 8)
                Button("Escanear de novo", systemImage: "arrow.clockwise", action: dev.scan)
                    .disabled(dev.isScanning)
            }
            HStack(spacing: 8) {
                chip(nil, "Todos · \(dev.allItems.count)")
                chip(.safe, "Seguro · \(dev.bytes(.safe).formattedBytes)")
                chip(.review, "Revisar · \(dev.bytes(.review).formattedBytes)")
                chip(.care, "Cuidado · \(dev.count(.care))")
                if dev.isScanning { ProgressView().controlSize(.small).padding(.leading, 6) }
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 20)
        .padding(.bottom, 14)
    }

    private var subtitle: String {
        let dev = model.dev
        var parts = [String(localized: "\(dev.report?.reclaimableBytes.formattedBytes ?? "—") em worktrees, builds, Xcode, simuladores, Docker e caches")]
        if let date = dev.scannedAt { parts.append(String(localized: "varrido \(date.formatted(.relative(presentation: .named)))")) }
        return parts.joined(separator: " · ")
    }

    private func chip(_ safety: DevSafety?, _ label: LocalizedStringKey) -> some View {
        let on = model.dev.filter == safety
        return Button {
            model.dev.filter = safety
        } label: {
            Text(label)
                .font(.caption)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .foregroundStyle(on ? Color(nsColor: .windowBackgroundColor) : .primary)
                .background(on ? Color.primary : .clear, in: .capsule)
                .overlay(Capsule().strokeBorder(on ? .clear : Theme.cardStroke))
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }

    // MARK: Lista

    private var list: some View {
        @Bindable var dev = model.dev
        let items = dev.visibleItems
        return List(selection: $dev.focusedID) {
            ForEach(dev.report?.notes ?? [], id: \.self) { note in
                Label(note, systemImage: "info.circle").foregroundStyle(.secondary).font(.callout)
            }
            ForEach(DevCategory.allCases, id: \.self) { category in
                let rows = items.filter { $0.category == category }
                if !rows.isEmpty {
                    Section {
                        ForEach(rows) { DevRow(item: $0).tag($0.id) }
                    } header: {
                        sectionHeader(category, rows)
                    }
                }
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .overlay {
            if items.isEmpty {
                ContentUnavailableView("Nada aqui", systemImage: "checkmark.seal",
                                       description: Text("Nenhum item com esse filtro."))
            }
        }
    }

    private func sectionHeader(_ category: DevCategory, _ rows: [DevItem]) -> some View {
        let actionable = rows.filter(\.action.isActionable)
        let allSelected = !actionable.isEmpty && actionable.allSatisfy { model.dev.selection.contains($0.id) }
        return HStack {
            Label("\(category.label) · \(rows.count)", systemImage: category.icon)
            Spacer()
            Text(category == .processes
                 ? String(localized: "\(rows.reduce(0) { $0 + ($1.memoryBytes ?? 0) }.formattedBytes) de memória")
                 : rows.reduce(0) { $0 + $1.bytes }.formattedBytes)
            Button(allSelected ? LocalizedStringKey("Desmarcar") : LocalizedStringKey("Marcar")) {
                let ids = actionable.map(\.id)
                if allSelected { model.dev.selection.subtract(ids) } else { model.dev.selection.formUnion(ids) }
            }
            .buttonStyle(.link)
            .disabled(actionable.isEmpty)
        }
    }

    // MARK: Inspector

    @ViewBuilder
    private var inspector: some View {
        if let item = model.dev.focusedItem {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        RiskBadge(safety: item.safety)
                        Text(item.title).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                        if !item.detail.isEmpty {
                            Text(item.detail).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                        if let memory = item.memoryBytes {
                            infoRow("Memória", memory.formattedBytes)
                        } else {
                            infoRow("Tamanho", item.bytes.formattedBytes)
                        }
                        infoRow("Categoria", item.category.label)
                        if let date = item.lastActivity {
                            infoRow(item.category == .processes ? LocalizedStringKey("Iniciado") : LocalizedStringKey("Último uso"),
                                    date.formatted(.relative(presentation: .named)))
                        }
                        infoRow("Desfazer", item.action.isReversible ? String(localized: "Sim, pelo Histórico")
                                : item.action.isActionable ? String(localized: "Não") : "—")
                    }
                    .font(.callout)

                    Text(item.reason)
                        .font(.callout)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.card, in: .rect(cornerRadius: 10))

                    if case .command(let tool, let arguments) = item.action {
                        Text(([tool] + arguments).joined(separator: " "))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }

                    VStack(spacing: 8) {
                        if item.action.isActionable {
                            actionButton(primaryLabel(item.action), key: "↵", prominent: true) { confirm = [item] }
                                .keyboardShortcut(.defaultAction)
                        }
                        if let path = item.path {
                            actionButton(String(localized: "Mostrar no Finder"), key: "⌘ ↵") { model.revealInFinder(path) }
                                .keyboardShortcut(.return, modifiers: .command)
                        }
                        actionButton(String(localized: "Nunca sugerir este item"), key: "⌘ ⌫") { model.dev.ignore(item) }
                            .keyboardShortcut(.delete, modifiers: .command)
                    }
                }
                .padding(20)
            }
            .background(Theme.card.opacity(0.5))
        } else {
            ContentUnavailableView("Selecione um item", systemImage: "sidebar.right",
                                   description: Text("Os detalhes e as ações aparecem aqui."))
        }
    }

    private func infoRow(_ label: LocalizedStringKey, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value)
        }
    }

    private func actionButton(_ title: String, key: String, prominent: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).fontWeight(prominent ? .semibold : .regular)
                Spacer()
                KeyCap(key)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .foregroundStyle(prominent ? Theme.onAccent : .primary)
            .background(prominent ? Theme.accent : Theme.card, in: .rect(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(prominent ? .clear : Theme.cardStroke))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func primaryLabel(_ action: DevAction) -> String {
        switch action {
        case .trash: String(localized: "Mandar para o Lixo")
        case .removeWorktree: String(localized: "Remover worktree")
        case .command: String(localized: "Executar limpeza")
        case .terminate: String(localized: "Encerrar processo")
        case .none: ""
        }
    }

    // MARK: Barra de ação

    private var footer: some View {
        let selected = model.dev.selectedItems
        let bytes = selected.reduce(0) { $0 + $1.bytes }
        let irreversible = selected.filter { !$0.action.isReversible }.count
        return HStack(spacing: 12) {
            Text("\(selected.count) selecionados · ") + Text(bytes.formattedBytes).bold()
            if irreversible > 0 {
                Label("\(irreversible) sem desfazer", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Theme.review)
            } else if !selected.isEmpty {
                Text("Tudo reversível pelo Histórico").foregroundStyle(.secondary)
            }
            Spacer()
            if model.dev.isApplying { ProgressView().controlSize(.small) }
            Button("Limpar \(bytes.formattedBytes)") { confirm = selected }
                .buttonStyle(.accent)
                .disabled(selected.isEmpty || model.dev.isApplying)
        }
        .font(.callout)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    // MARK: Confirmação

    private var confirmTitle: String {
        confirm.count == 1 ? String(localized: "\(primaryLabel(confirm[0].action))?") : String(localized: "Limpar \(confirm.count) itens?")
    }

    private var confirmButton: String {
        confirm.count == 1 ? primaryLabel(confirm[0].action) : String(localized: "Limpar")
    }

    private var confirmMessage: String {
        let irreversible = confirm.filter { !$0.action.isReversible }
        var lines: [String] = []
        if confirm.contains(where: \.action.isReversible) {
            lines.append(String(localized: "Pastas vão para o Lixo e worktrees são removidos mantendo o branch; dá para desfazer pelo Histórico."))
        }
        if !irreversible.isEmpty {
            let names = irreversible.prefix(4).map(\.title).joined(separator: ", ") + (irreversible.count > 4 ? "…" : ".")
            lines.append(String(localized: "Sem desfazer: \(names)"))
        }
        return lines.joined(separator: "\n\n")
    }
}

struct DevRow: View {
    @Environment(AppModel.self) private var model
    let item: DevItem

    var body: some View {
        let checked = Binding(
            get: { model.dev.selection.contains(item.id) },
            set: { on in
                if on { model.dev.selection.insert(item.id) } else { model.dev.selection.remove(item.id) }
            }
        )
        HStack(spacing: 10) {
            Toggle("", isOn: checked)
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(!item.action.isActionable)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).fontWeight(.medium).lineLimit(1)
                Text(item.reason).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if item.action.isActionable && !item.action.isReversible {
                Image(systemName: "arrow.uturn.backward.circle.badge.ellipsis")
                    .foregroundStyle(Theme.review)
                    .help("Esta ação não pode ser desfeita.")
            }
            RiskBadge(safety: item.safety)
            Text((item.memoryBytes ?? item.bytes).formattedBytes)
                .monospacedDigit()
                .frame(width: 76, alignment: .trailing)
        }
        .padding(.vertical, 3)
    }
}
