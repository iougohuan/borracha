import BorrachaCore
import SwiftUI

// MARK: - Arquivos parados

struct StaleFilesView: View {
    @Environment(AppModel.self) private var model
    @State private var selection = Set<FileRecord.ID>()
    @State private var confirmTrash = false

    var body: some View {
        @Bindable var model = model
        let records = model.staleRecords
        let selected = records.filter { selection.contains($0.id) }

        VStack(spacing: 0) {
            HStack {
                Stepper("Sem uso há \(model.staleDays)+ dias", value: $model.staleDays, in: 7...730, step: 30)
                Spacer()
                Text("\(selected.count) selecionados · \(selected.reduce(0) { $0 + $1.bytes }.formattedBytes)")
                    .foregroundStyle(.secondary)
                Button("Arquivar por data") {
                    Task { await model.archiveByDate(selected); selection.removeAll() }
                }
                .buttonStyle(.accent)
                .disabled(selected.isEmpty)
                Button("Mover para o Lixo", role: .destructive) { confirmTrash = true }
                    .buttonStyle(.pill)
                    .disabled(selected.isEmpty)
            }
            .padding()

            Table(records, selection: $selection) {
                TableColumn("Nome") { r in
                    Label(r.url.lastPathComponent, systemImage: icon(for: r.kind))
                        .help(r.url.path)
                }
                TableColumn("Tipo") { r in Text(r.kind.label) }.width(90)
                TableColumn("Tamanho") { r in Text(r.bytes.formattedBytes) }.width(80)
                TableColumn("Último uso") { r in
                    Text(r.lastTouched.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "—")
                }.width(110)
                TableColumn("Pasta") { r in
                    Text(r.url.deletingLastPathComponent().lastPathComponent).foregroundStyle(.secondary)
                }.width(110)
            }
            .scrollContentBackground(.hidden)
            .contextMenu(forSelectionType: FileRecord.ID.self) { ids in
                if let first = records.first(where: { ids.contains($0.id) }) {
                    Button("Mostrar no Finder") { model.revealInFinder(first.url) }
                }
            }
        }
        .confirmationDialog("Mover \(selected.count) itens para o Lixo?", isPresented: $confirmTrash) {
            Button("Mover para o Lixo", role: .destructive) {
                Task { await model.trash(selected); selection.removeAll() }
            }
        } message: {
            Text("Dá para desfazer pelo Diário enquanto o Lixo não for esvaziado.")
        }
        .overlay {
            if model.report == nil {
                ContentUnavailableView("Escaneie primeiro", systemImage: "magnifyingglass")
            } else if records.isEmpty {
                ContentUnavailableView("Nada parado há \(model.staleDays)+ dias", systemImage: "checkmark.circle")
            }
        }
    }

    private func icon(for kind: FileKind) -> String {
        switch kind {
        case .screenshot: "camera.viewfinder"
        case .image: "photo"
        case .video: "film"
        case .audio: "waveform"
        case .document: "doc.text"
        case .archive: "archivebox"
        case .installer: "shippingbox"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .other: "doc"
        }
    }
}

// MARK: - Diário

struct JournalView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List(model.journal) { entry in
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: icon(for: entry.kind))
                    .foregroundStyle(entry.kind == .trash ? Theme.care : Theme.accentText)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title(for: entry)).fontWeight(.medium)
                    Text(detail(for: entry))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                MonoLabel(entry.bytes.formattedBytes)
                MonoLabel(entry.date.formatted(date: .abbreviated, time: .shortened))
                if entry.isUndone {
                    Text("Desfeito").font(.caption).foregroundStyle(.secondary)
                } else if !entry.isUndoable {
                    Text("Sem desfazer").font(.caption).foregroundStyle(.secondary)
                        .help("Comandos de ferramentas e processos encerrados não podem ser desfeitos.")
                } else {
                    Button("Desfazer") { Task { await model.undo(entry) } }
                        .buttonStyle(.pill)
                        .controlSize(.small)
                }
            }
            .opacity(entry.isUndone ? 0.5 : 1)
        }
        .scrollContentBackground(.hidden)
        .overlay {
            if model.journal.isEmpty {
                ContentUnavailableView("Nenhuma ação ainda", systemImage: "book.closed",
                                       description: Text("Tudo que o Borracha mover, renomear ou mandar para o Lixo aparece aqui, com desfazer."))
            }
        }
    }

    private func icon(for kind: JournalEntry.Kind) -> String {
        switch kind {
        case .trash: "trash"
        case .move: "arrow.right.doc.on.clipboard"
        case .rename: "pencil"
        case .worktreeRemove: "arrow.triangle.branch"
        case .command: "terminal"
        case .terminate: "xmark.octagon"
        }
    }

    private func title(for entry: JournalEntry) -> String {
        switch entry.kind {
        case .move, .trash, .rename, .worktreeRemove: entry.source.lastPathComponent
        case .command, .terminate: entry.detail ?? entry.kind.rawValue
        }
    }

    private func detail(for entry: JournalEntry) -> String {
        let from = entry.source.deletingLastPathComponent()
        let to = entry.destination.deletingLastPathComponent()
        switch entry.kind {
        case .trash:
            return entry.automaticRuleID == nil
                ? String(localized: "Para o Lixo · de \(from.path)")
                : String(localized: "Automático · Para o Lixo · de \(from.path)")
        case .move:
            return entry.automaticRuleID == nil
                ? String(localized: "Para \(to.path)")
                : String(localized: "Automático · Para \(to.path)")
        case .rename:
            let name = String(localized: "Renomeado para \(entry.destination.lastPathComponent)")
            return from == to ? name : String(localized: "\(name) · em \(to.path)")
        case .worktreeRemove:
            return String(localized: "Worktree removido · \(entry.gitRef ?? "") continua em \(entry.destination.lastPathComponent)")
        case .command: return String(localized: "Comando de ferramenta")
        case .terminate: return String(localized: "Processo encerrado")
        }
    }
}
