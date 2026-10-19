import BorrachaCore
import SwiftUI

/// Popover da barra de menu: quatro tiles que abrem a janela na seção certa,
/// o atalho da command bar e os botões de varrer e abrir.
struct MenuBarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let dev = model.dev.report
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "eraser.fill").foregroundStyle(Theme.accent)
                Text("Borracha").font(.headline)
                Spacer()
                if model.isBusy {
                    ProgressView().controlSize(.small)
                } else if let date = model.report?.finishedAt ?? model.dev.scannedAt {
                    Text("varrido \(date.formatted(.relative(presentation: .named)))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            if model.fullDiskAccess != .granted {
                FullDiskAccessBanner(compact: true)
            }

            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    tile(.dev, "Dev", dev?.safeBytes.formattedBytes ?? "—",
                         dev == nil ? "ainda não varrido" : "seguros para liberar", tint: Theme.safe)
                    tile(.screenshots, "Prints",
                         model.report.map { "\($0.byKind[.screenshot]?.count ?? 0)" } ?? "—",
                         model.screenshots.isEmpty ? "na sua pasta" : "prontos para organizar")
                }
                GridRow {
                    tile(.files, "Arquivos parados",
                         model.report == nil ? "—" : model.staleRecords.reduce(0) { $0 + $1.bytes }.formattedBytes,
                         "\(model.staleDays)+ dias, para revisar", tint: Theme.review)
                    tile(.dev, "Processos", dev.map { "\($0.items(in: .processes).count)" } ?? "—",
                         "de dev e MCP rodando")
                }
            }

            Button {
                WindowCoordinator.shared.toggleCommandBar()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "command").foregroundStyle(Theme.accent)
                    Text("Comandos…").foregroundStyle(.secondary)
                    Spacer()
                    KeyCap(model.hotKeyLabel)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Theme.card, in: .rect(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.cardStroke))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            HStack(spacing: 8) {
                Button {
                    model.scanAll()
                } label: {
                    Text("Varrer tudo").frame(maxWidth: .infinity)
                }
                .buttonStyle(.accent)
                .disabled(model.isBusy)
                .keyboardShortcut("r")

                Button {
                    WindowCoordinator.shared.showMain()
                } label: {
                    Text("Abrir janela").frame(maxWidth: .infinity)
                }
                .controlSize(.large)
            }

            Divider()
            HStack {
                Button("Perguntar ao Assistente") { WindowCoordinator.shared.showMain(section: .assistant) }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(Theme.accent)
                Spacer()
                Button("Sair") { NSApp.terminate(nil) }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 340)
        .tint(Theme.accent)
        .onAppear(perform: model.refreshFullDiskAccess)
    }

    private func tile(_ section: SidebarItem, _ label: String, _ value: String, _ caption: String,
                      tint: Color = .secondary) -> some View {
        Button {
            WindowCoordinator.shared.showMain(section: section)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(label).font(.caption).foregroundStyle(.secondary)
                Text(value).font(.title3.weight(.bold)).monospacedDigit()
                Text(caption).font(.caption2).foregroundStyle(tint).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Theme.card, in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.cardStroke))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

struct FullDiskAccessBanner: View {
    @Environment(AppModel.self) private var model
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Acesso Total ao Disco desligado", systemImage: "lock.shield")
                .font(.callout.weight(.semibold))
            if !compact {
                Text("Sem essa permissão o Borracha só vê parte dos arquivos. Ative em Ajustes do Sistema › Privacidade e Segurança › Acesso Total ao Disco e volte aqui.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button("Abrir Ajustes", action: model.openFullDiskAccessSettings)
                Button("Verificar de novo", action: model.refreshFullDiskAccess)
            }
            .controlSize(.small)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.review.opacity(0.12), in: .rect(cornerRadius: 8))
    }
}
