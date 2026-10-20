import BorrachaCore
import SwiftUI

/// Arquivos: parados, repetidos, instaladores já usados e organização por conteúdo.
struct FilesHubView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case stale = "Parados", duplicates = "Repetidos", installers = "Instaladores", content = "Por conteúdo"
        var id: String { rawValue }
    }

    @Environment(AppModel.self) private var model
    @State private var tab: Tab

    init(tab: Tab = .stale) { _tab = State(initialValue: tab) }

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                ForEach(Tab.allCases) { Text(label($0)).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding([.horizontal, .top])
            switch tab {
            case .stale: StaleFilesView()
            case .duplicates: DuplicatesView()
            case .installers: InstallersView()
            case .content: ContentView()
            }
        }
    }

    private func label(_ tab: Tab) -> String {
        switch tab {
        case .duplicates where !model.duplicates.isEmpty: String(localized: "Repetidos · \(model.duplicateBytes.formattedBytes)")
        case .installers where !model.installers.isEmpty: String(localized: "Instaladores · \(model.installerBytes.formattedBytes)")
        case .stale: String(localized: "Parados")
        case .duplicates: String(localized: "Repetidos")
        case .installers: String(localized: "Instaladores")
        case .content: String(localized: "Por conteúdo")
        }
    }
}

// MARK: - Repetidos

struct DuplicatesView: View {
    @Environment(AppModel.self) private var model
    @State private var selection = Set<FileRecord.ID>()
    @State private var confirmTrash = false

    var body: some View {
        let extras = model.duplicates.flatMap(\.extras)
        let selected = extras.filter { selection.contains($0.id) }
        VStack(spacing: 0) {
            HStack {
                Text("\(model.duplicates.count) grupos · \(model.duplicateBytes.formattedBytes) para liberar")
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(selected.count) selecionadas · \(selected.reduce(0) { $0 + $1.bytes }.formattedBytes)")
                    .foregroundStyle(.secondary)
                Button("Selecionar todas as cópias") { selection = Set(extras.map(\.id)) }
                    .buttonStyle(.pill).disabled(extras.isEmpty)
                Button("Mover para o Lixo", role: .destructive) { confirmTrash = true }
                    .buttonStyle(.accent).disabled(selected.isEmpty)
            }
            .padding()

            List {
                ForEach(model.duplicates) { group in
                    Section {
                        row(group.keep, keep: true)
                        ForEach(group.extras) { extra in
                            Toggle(isOn: Binding(
                                get: { selection.contains(extra.id) },
                                set: { if $0 { selection.insert(extra.id) } else { selection.remove(extra.id) } }
                            )) { row(extra, keep: false) }
                            .toggleStyle(.checkbox)
                        }
                    } header: {
                        Text("\(group.files.count) arquivos iguais · \(group.reclaimableBytes.formattedBytes) a liberar")
                    }
                }
            }
            .scrollContentBackground(.hidden)
        }
        .confirmationDialog("Mover \(selected.count) cópias para o Lixo?", isPresented: $confirmTrash) {
            Button("Mover para o Lixo", role: .destructive) {
                Task { await model.trash(selected); selection.removeAll() }
            }
        } message: {
            Text("O arquivo original de cada grupo fica onde está. Dá para desfazer pelo Diário enquanto o Lixo não for esvaziado.")
        }
        .overlay {
            if model.report == nil {
                ContentUnavailableView("Escaneie primeiro", systemImage: "magnifyingglass")
            } else if model.isAnalyzing && model.duplicates.isEmpty {
                ProgressView("Comparando o conteúdo dos arquivos…")
            } else if model.duplicates.isEmpty {
                ContentUnavailableView("Nenhuma cópia repetida", systemImage: "checkmark.circle",
                                       description: Text("O Borracha compara o conteúdo, não só o nome."))
            }
        }
    }

    private func row(_ record: FileRecord, keep: Bool) -> some View {
        HStack {
            Image(systemName: keep ? "checkmark.seal" : "doc.on.doc")
                .foregroundStyle(keep ? Theme.accentText : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(record.url.lastPathComponent).lineLimit(1)
                Text(record.url.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if keep { Text("Fica").font(.caption).foregroundStyle(Theme.accentText) }
            MonoLabel(record.bytes.formattedBytes)
        }
        .contextMenu { Button("Mostrar no Finder") { model.revealInFinder(record.url) } }
    }
}

// MARK: - Instaladores

struct InstallersView: View {
    @Environment(AppModel.self) private var model
    @State private var selection = Set<FileRecord.ID>()
    @State private var confirmTrash = false

    var body: some View {
        let selected = model.installers.map(\.record).filter { selection.contains($0.id) }
        VStack(spacing: 0) {
            HStack {
                Text("Instaladores de apps que você já tem · \(model.installerBytes.formattedBytes)")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Selecionar todos") { selection = Set(model.installers.map(\.id)) }
                    .buttonStyle(.pill).disabled(model.installers.isEmpty)
                Button("Mover para o Lixo", role: .destructive) { confirmTrash = true }
                    .buttonStyle(.accent).disabled(selected.isEmpty)
            }
            .padding()
            List(model.installers, selection: $selection) { item in
                HStack {
                    Image(systemName: "shippingbox").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.record.url.lastPathComponent).lineLimit(1)
                        Text("\(item.appName) já está instalado").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    MonoLabel(item.record.bytes.formattedBytes)
                }
                .contextMenu { Button("Mostrar no Finder") { model.revealInFinder(item.record.url) } }
            }
            .scrollContentBackground(.hidden)
        }
        .confirmationDialog("Mover \(selected.count) instaladores para o Lixo?", isPresented: $confirmTrash) {
            Button("Mover para o Lixo", role: .destructive) {
                Task { await model.trash(selected); selection.removeAll() }
            }
        } message: {
            Text("Os apps continuam instalados. Dá para desfazer pelo Diário.")
        }
        .overlay {
            if model.report == nil {
                ContentUnavailableView("Escaneie primeiro", systemImage: "magnifyingglass")
            } else if model.installers.isEmpty {
                ContentUnavailableView("Nenhum instalador sobrando", systemImage: "checkmark.circle")
            }
        }
    }
}

// MARK: - Por conteúdo

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var selection = Set<FileRecord.ID>()

    var body: some View {
        let records = (model.report?.records ?? []).filter { model.labels[$0.id] != nil }
            .sorted { (model.labels[$0.id]?.category.rawValue ?? "") < (model.labels[$1.id]?.category.rawValue ?? "") }
        let selected = records.filter { selection.contains($0.id) }
        VStack(spacing: 0) {
            HStack {
                if model.isClassifying {
                    ProgressView(value: Double(model.classified), total: Double(max(model.classifyTotal, 1)))
                        .frame(width: 140)
                    Text("Lendo \(model.classified) de \(model.classifyTotal)").foregroundStyle(.secondary)
                } else {
                    Text("Lê o começo de PDFs, textos e imagens aqui no Mac. Nada sai do computador.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Analisar conteúdo") { model.classifyContent() }
                    .buttonStyle(.pill).disabled(model.report == nil || model.isClassifying)
                Button("Organizar \(selected.count) por tema e data") {
                    Task { await model.organizeByContent(selected); selection.removeAll() }
                }
                .buttonStyle(.accent).disabled(selected.isEmpty)
            }
            .padding()
            Table(records, selection: $selection) {
                TableColumn("Nome") { r in Text(r.url.lastPathComponent).lineLimit(1).help(r.url.path) }
                TableColumn("Parece ser") { r in
                    if let label = model.labels[r.id] {
                        HStack(spacing: 4) {
                            Text(LocalizedStringKey(label.category.rawValue))
                            if label.isSensitive { Image(systemName: "lock.fill").foregroundStyle(.secondary).help("Documento sensível: só organizar, nunca apagar") }
                        }
                    }
                }.width(170)
                TableColumn("Por quê") { r in
                    Text(model.labels[r.id]?.evidence.joined(separator: ", ") ?? "").foregroundStyle(.secondary)
                }
                TableColumn("Tamanho") { r in Text(r.bytes.formattedBytes) }.width(80)
            }
            .scrollContentBackground(.hidden)
        }
        .overlay {
            if records.isEmpty && !model.isClassifying {
                ContentUnavailableView("Nada classificado ainda", systemImage: "text.magnifyingglass",
                                       description: Text("Clique em Analisar conteúdo. Os arquivos vão para ~/Arquivo/<tema>/<ano>/<mês>, com desfazer."))
            }
        }
    }
}
