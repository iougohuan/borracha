import BorrachaCore
import SwiftUI

/// Sugestões que o Borracha monta com o que aprendeu. Nada acontece sem um clique; "Sempre fazer isso" liga uma regra.
struct SuggestionsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Com base no que o Borracha viu você fazer, e no que está sobrando nas suas pastas.")
                    .foregroundStyle(.secondary)
                ForEach(model.suggestions) { SuggestionCard(suggestion: $0) }
            }
            .padding(24)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .overlay {
            if model.suggestions.isEmpty {
                ContentUnavailableView("Nenhuma sugestão agora", systemImage: "lightbulb",
                                       description: Text("Conforme você usa o Mac, o Borracha aprende e sugere. Em Memória você vê o que ele já aprendeu."))
            }
        }
        .task { await model.refreshSuggestions() }
    }
}

struct SuggestionCard: View {
    @Environment(AppModel.self) private var model
    let suggestion: Suggestion
    var compact = false
    @State private var expanded = false
    @State private var busy = false

    var body: some View {
        Card(padding: compact ? 14 : 18) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: suggestion.action == .trash ? "trash" : "folder.badge.plus")
                        .foregroundStyle(Theme.accentText)
                    Text(suggestion.title).font(compact ? .callout.weight(.semibold) : .headline)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    MonoLabel(suggestion.bytes.formattedBytes)
                }
                Text(suggestion.basis).font(.caption).foregroundStyle(.secondary)
                if !compact {
                    Text(suggestion.detail).font(.caption).foregroundStyle(.secondary)
                    DisclosureGroup("Ver os \(suggestion.records.count) arquivos", isExpanded: $expanded) {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(suggestion.records.prefix(30)) { record in
                                HStack {
                                    Text(record.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Text(record.bytes.formattedBytes).foregroundStyle(.secondary)
                                }
                                .font(.caption)
                            }
                            if suggestion.records.count > 30 {
                                Text("e mais \(suggestion.records.count - 30)…").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.top, 4)
                    }
                    .font(.caption)
                }
                HStack(spacing: 8) {
                    if compact && suggestion.records.count > 5 {
                        // Muitos arquivos de uma vez: melhor olhar a lista antes de aceitar.
                        Button("Revisar \(suggestion.records.count) arquivos") {
                            WindowCoordinator.shared.showMain(section: .suggestions)
                        }
                        .buttonStyle(.accent)
                    } else {
                        Button(suggestion.action == .trash ? LocalizedStringKey("Mover para o Lixo") : LocalizedStringKey("Mover")) {
                            run { await model.accept(suggestion) }
                        }
                        .buttonStyle(.accent)
                    }
                    if suggestion.canAutomate {
                        Button("Sempre fazer isso") { run { await model.alwaysDo(suggestion) } }
                            .buttonStyle(.pill)
                            .help("O Borracha passa a fazer isso sozinho, e tudo aparece no Histórico com Desfazer.")
                    }
                    Spacer()
                    Menu {
                        Button("Agora não") { run { await model.dismiss(suggestion) } }
                        Button("Nunca sugerir \"\(suggestion.displayTopic)\"") { run { await model.neverSuggest(suggestion) } }
                    } label: { Image(systemName: "ellipsis") }
                        .menuStyle(.borderlessButton).fixedSize()
                }
                .disabled(busy)
            }
        }
    }

    private func run(_ work: @escaping () async -> Void) {
        busy = true
        Task { await work(); busy = false }
    }
}
