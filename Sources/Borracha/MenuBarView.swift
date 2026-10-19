import BorrachaCore
import SwiftUI

struct MenuBarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "eraser.fill")
                Text("Borracha").font(.headline)
                Spacer()
                if model.isScanning { ProgressView().controlSize(.small) }
            }

            if model.fullDiskAccess != .granted {
                FullDiskAccessBanner(compact: true)
            }

            summary

            HStack {
                if model.isScanning {
                    Button("Cancelar", action: model.cancelScan)
                } else {
                    Button("Escanear", action: model.startScan)
                        .keyboardShortcut("r")
                }
                Spacer()
                Button("Abrir Borracha") {
                    openWindow(id: WindowID.main)
                    NSApp.activate()
                }
                .buttonStyle(.borderedProminent)
            }

            Divider()
            Button("Sair do Borracha") { NSApp.terminate(nil) }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 300)
        .onAppear(perform: model.refreshFullDiskAccess)
    }

    @ViewBuilder
    private var summary: some View {
        if model.isScanning {
            Text("\(model.filesSeen) arquivos vistos…").foregroundStyle(.secondary)
        } else if let report = model.report {
            VStack(alignment: .leading, spacing: 4) {
                LabeledContent("Desktop, Downloads e Documentos", value: report.totalBytes.formattedBytes)
                LabeledContent("Parados há \(model.staleDays)+ dias",
                               value: model.staleRecords.reduce(0) { $0 + $1.bytes }.formattedBytes)
                if let dev = model.dev.report {
                    LabeledContent("Modo dev: dá para liberar", value: dev.reclaimableBytes.formattedBytes)
                }
                if let prints = report.byKind[.screenshot] {
                    LabeledContent("Prints", value: "\(prints.count) · \(prints.bytes.formattedBytes)")
                }
            }
            .font(.callout)
        } else {
            Text("Ainda não escaneado.").foregroundStyle(.secondary)
        }
    }
}

struct FullDiskAccessBanner: View {
    @Environment(AppModel.self) private var model
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Full Disk Access desligado", systemImage: "lock.shield")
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
        .background(.orange.opacity(0.12), in: .rect(cornerRadius: 8))
    }
}
