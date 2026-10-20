import BorrachaCore
import QuickLookThumbnailing
import SwiftUI

/// Prints agrupados por dia e tema, com o nome que o Borracha sugere.
/// Nada sai do lugar sem confirmação; tudo fica no Diário com desfazer.
struct ScreenshotsView: View {
    @Environment(AppModel.self) private var model
    @State private var pending: [ScreenshotSuggestion] = []

    var body: some View {
        let groups = model.screenshotGroups

        VStack(spacing: 0) {
            HStack {
                if model.isReadingScreenshots {
                    ProgressView(value: Double(model.screenshotsRead),
                                 total: Double(max(model.screenshotsToRead, 1)))
                        .frame(width: 120)
                    Text("Lendo prints \(model.screenshotsRead)/\(model.screenshotsToRead)…")
                        .foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 10) {
                        Text("\(model.screenshots.count) prints · \(groups.count) grupos")
                            .foregroundStyle(.secondary)
                        HStack(spacing: 5) {
                            Circle().fill(Theme.safe).frame(width: 6, height: 6)
                                .shadow(color: Theme.safe, radius: 4)
                            MonoLabel(String(localized: "lido no seu Mac"))
                        }
                    }
                }
                Spacer()
                Button("Organizar todos") { pending = model.screenshots }
                    .buttonStyle(.accent)
                    .disabled(model.screenshots.isEmpty || model.isReadingScreenshots)
            }
            .padding()

            ScrollView {
                LazyVStack(spacing: 14) {
                    ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Text(group.day.formatted(.dateTime.day().month(.abbreviated)))
                                    .fontWeight(.semibold)
                                Text("·").foregroundStyle(.secondary)
                                Text(group.theme).fontWeight(.semibold)
                                Spacer()
                                MonoLabel("\(group.items.count) · \(group.bytes.formattedBytes)")
                                Button("Organizar grupo") { pending = group.items }
                                    .buttonStyle(.pill)
                                    .controlSize(.small)
                            }
                            ForEach(group.items) { item in
                                ScreenshotRow(item: item,
                                              apply: { pending = [item] },
                                              ignore: { model.ignore([item]) })
                            }
                        }
                        .padding(14)
                        .glass()
                    }
                }
                .padding(.horizontal)
                .padding(.bottom)
            }
        }
        .confirmationDialog(dialogTitle, isPresented: .init(
            get: { !pending.isEmpty },
            set: { if !$0 { pending = [] } }
        )) {
            Button("Renomear e mover") {
                let items = pending
                Task { await model.organize(items) }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text(dialogMessage)
        }
        .overlay {
            if model.report == nil {
                ContentUnavailableView("Escaneie primeiro", systemImage: "magnifyingglass")
            } else if groups.isEmpty && !model.isReadingScreenshots {
                ContentUnavailableView("Nenhum print para organizar", systemImage: "checkmark.circle",
                                       description: Text("O texto dos prints é lido no seu Mac e não sai dele."))
            }
        }
    }

    private var dialogTitle: String {
        pending.count == 1 ? String(localized: "Organizar este print?") : String(localized: "Organizar \(pending.count) prints?")
    }

    private var dialogMessage: String {
        let where_ = pending.first.map { model.archive.folder(for: $0.record).path } ?? ""
        let detail = pending.count == 1
            ? String(localized: "Vai virar “\(pending[0].suggestedName)” em \(where_).")
            : String(localized: "Cada um ganha o nome sugerido e vai para ~/Arquivo, na pasta do mês em que foi tirado.")
        return detail + " " + String(localized: "Dá para desfazer pelo Diário.")
    }
}

private struct ScreenshotRow: View {
    @Environment(AppModel.self) private var model
    let item: ScreenshotSuggestion
    let apply: () -> Void
    let ignore: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Thumbnail(url: item.record.url)
                .frame(width: 72, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.suggestedName).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(item.record.url.lastPathComponent)
                    .font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            .help(item.record.url.path)
            Spacer()
            MonoLabel(item.record.bytes.formattedBytes)
            Button("Ignorar", action: ignore).buttonStyle(.pill).controlSize(.small)
            Button("Aplicar", action: apply).buttonStyle(.pill).controlSize(.small)
        }
        .padding(7)
        .glass(cornerRadius: 12, fill: Color.primary.opacity(0.035))
        .contextMenu {
            Button("Mostrar no Finder") { model.revealInFinder(item.record.url) }
        }
    }
}

/// Miniatura gerada pelo Quick Look, no próprio Mac.
private struct Thumbnail: View {
    let url: URL
    @Environment(\.displayScale) private var scale
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4).fill(.quaternary)
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: "photo").foregroundStyle(.secondary)
            }
        }
        .clipShape(.rect(cornerRadius: 4))
        .task(id: url) {
            let request = QLThumbnailGenerator.Request(
                fileAt: url, size: CGSize(width: 144, height: 96), scale: scale,
                representationTypes: .thumbnail
            )
            if let rep = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) {
                image = rep.nsImage
            }
        }
    }
}
