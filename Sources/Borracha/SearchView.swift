import BorrachaCore
import SwiftUI

/// Localizador: pergunte em português ("o PDF da fatura do cartão de outubro") e o Borracha acha no índice local.
struct SearchView: View {
    @Environment(AppModel.self) private var model
    @State private var text = ""
    @State private var searchTask: Task<Void, Never>?
    @FocusState private var focused: Bool

    var body: some View {
        let search = model.search
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Ex.: planilha de gastos da semana passada", text: $text)
                    .textFieldStyle(.plain).font(.title3).focused($focused)
                    .onSubmit { run() }
                    .onChange(of: text) { run(debounce: true) }
                if !text.isEmpty {
                    Button("Limpar", systemImage: "xmark.circle.fill") { text = ""; search.clearResults() }
                        .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .background(.white.opacity(0.06), in: .rect(cornerRadius: 12))
            .padding([.horizontal, .top], 20)

            if let parsed = search.parsed, parsed.hasFilters {
                HStack(spacing: 6) {
                    Text("Entendi:").font(.caption).foregroundStyle(.secondary)
                    ForEach(filterChips(parsed), id: \.self) { chip in
                        Text(chip).font(.caption.weight(.medium)).padding(.horizontal, 8).padding(.vertical, 2)
                            .background(Theme.accent.opacity(0.18), in: .capsule)
                    }
                    Spacer()
                }
                .padding(.horizontal, 22).padding(.top, 8)
            }

            List(search.results) { hit in row(hit) }
                .scrollContentBackground(.hidden)
                .overlay { placeholder }

            Divider()
            footer
        }
        .onAppear { focused = true }
    }

    @ViewBuilder private var placeholder: some View {
        let search = model.search
        if !search.isAvailable {
            ContentUnavailableView("Índice indisponível", systemImage: "exclamationmark.triangle")
        } else if !search.isEnabled {
            ContentUnavailableView("Busca desligada", systemImage: "magnifyingglass",
                                   description: Text("O índice foi apagado. Ligue de novo no rodapé para voltar a buscar."))
        } else if search.results.isEmpty && !text.isEmpty {
            ContentUnavailableView("Nada encontrado", systemImage: "magnifyingglass",
                                   description: Text(search.isIndexing ? LocalizedStringKey("Ainda estou lendo seus arquivos…") : LocalizedStringKey("Tente outras palavras, ou diga o tipo e a época.")))
        } else if text.isEmpty && search.results.isEmpty {
            ContentUnavailableView {
                Label("Ache seus arquivos pelo que eles são", systemImage: "sparkle.magnifyingglass")
            } description: {
                Text("Procura pelo nome, pelo texto dentro de PDFs e prints, e pelo sentido. Tudo é feito neste Mac.\nExemplos: “fatura do cartão de outubro”, “prints de ontem”, “contrato de aluguel”.")
            }
        }
    }

    private func row(_ hit: SearchHit) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: CommandBarModel.icon(hit.kind)).foregroundStyle(Theme.accentText).frame(width: 22).padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text(hit.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(hit.folder + (hit.modified.map { " · " + $0.formatted(date: .abbreviated, time: .omitted) } ?? ""))
                    .font(.caption).foregroundStyle(.secondary)
                if let snippet = hit.snippet {
                    Text(snippet).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 4) {
                ForEach(hit.reasons, id: \.self) { Text(LocalizedStringKey($0.rawValue)).font(.caption2).padding(.horizontal, 6).padding(.vertical, 1)
                    .background(.white.opacity(0.08), in: .capsule).foregroundStyle(.secondary) }
            }
            MonoLabel(hit.bytes.formattedBytes)
        }
        .contentShape(.rect)
        .onTapGesture(count: 2) { model.search.open(hit) }
        .contextMenu {
            Button("Abrir") { model.search.open(hit) }
            Button("Mostrar no Finder") { model.search.reveal(hit) }
            Button("Copiar caminho") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(hit.path, forType: .string)
            }
        }
    }

    private var footer: some View {
        let search = model.search
        return HStack(spacing: 12) {
            if search.isIndexing {
                ProgressView().controlSize(.small)
                Text(search.indexProgress.total > 0 ? LocalizedStringKey("Lendo \(search.indexProgress.done) de \(search.indexProgress.total)…") : LocalizedStringKey("Lendo seus arquivos…"))
            } else {
                Image(systemName: "lock.shield").foregroundStyle(.secondary)
                Text("\(search.indexedCount) arquivos no índice · \(search.indexBytes.formattedBytes) · só neste Mac")
                if let last = search.lastIndexed { Text("· atualizado \(last.formatted(.relative(presentation: .named)))") }
            }
            Spacer()
            if search.isEnabled {
                Button("Atualizar agora") { Task { await search.refreshIfStaleForced() } }
                    .buttonStyle(.pill).controlSize(.small).disabled(search.isIndexing)
                Button("Apagar índice e desligar", role: .destructive) { search.eraseAndDisable() }
                    .buttonStyle(.pill).controlSize(.small)
            } else {
                Button("Ligar a busca") { search.setEnabled(true); model.scanAll() }.buttonStyle(.accent).controlSize(.small)
            }
        }
        .font(.caption).foregroundStyle(.secondary)
        .padding(.horizontal, 20).padding(.vertical, 10)
    }

    private func run(debounce: Bool = false) {
        searchTask?.cancel()
        let value = text
        searchTask = Task {
            if debounce { try? await Task.sleep(for: .milliseconds(180)) }
            guard !Task.isCancelled else { return }
            if value.trimmingCharacters(in: .whitespaces).isEmpty { model.search.clearResults() } else { await model.search.search(value) }
        }
    }

    private func filterChips(_ q: ParsedQuery) -> [String] {
        var chips: [String] = []
        if !q.extensions.isEmpty && q.kinds.isEmpty { chips.append(q.extensions.sorted().prefix(2).map { ".\($0)" }.joined(separator: " ")) }
        if q.kinds.contains(.screenshot) && q.kinds.count == 1 { chips.append(String(localized: "prints")) }
        else if q.kinds.contains(.image) { chips.append(String(localized: "imagens")) }
        else if q.kinds.contains(.video) { chips.append(String(localized: "vídeos")) }
        else if q.kinds.contains(.audio) { chips.append(String(localized: "áudio")) }
        else if q.kinds.contains(.installer) { chips.append(String(localized: "instaladores")) }
        else if q.kinds.contains(.archive) { chips.append(String(localized: "compactados")) }
        else if q.kinds.contains(.document) { chips.append(String(localized: "documentos")) }
        if let range = q.dateRange {
            let f = Date.FormatStyle(date: .abbreviated, time: .omitted)
            let last = range.upperBound.addingTimeInterval(-1)
            chips.append(Calendar.current.isDate(range.lowerBound, inSameDayAs: last)
                ? range.lowerBound.formatted(f) : "\(range.lowerBound.formatted(f)) – \(last.formatted(f))")
        }
        return chips
    }
}
