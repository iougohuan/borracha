import BorrachaCore
import SwiftUI

enum SidebarItem: String, CaseIterable, Identifiable {
    case overview, mac, assistant, files, screenshots, dev, space, journal
    var id: Self { self }

    var title: String {
        switch self {
        case .overview: "Visão geral"
        case .mac: "Mac"
        case .assistant: "Assistente"
        case .files: "Arquivos"
        case .screenshots: "Prints"
        case .dev: "Dev"
        case .space: "Espaço"
        case .journal: "Histórico"
        }
    }

    var icon: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .mac: "laptopcomputer"
        case .assistant: "sparkles"
        case .files: "folder"
        case .screenshots: "camera.viewfinder"
        case .dev: "chevron.left.forwardslash.chevron.right"
        case .space: "chart.pie"
        case .journal: "clock.arrow.circlepath"
        }
    }
}

struct MainWindow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(SidebarItem.allCases, selection: $model.section) { item in
                Label(item.title, systemImage: item.icon).tag(item)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
            .safeAreaInset(edge: .bottom) { sidebarFooter }
        } detail: {
            VStack(spacing: 0) {
                if model.fullDiskAccess != .granted {
                    FullDiskAccessBanner().padding([.horizontal, .top])
                }
                switch model.section {
                case .overview: OverviewView()
                case .mac: MacView()
                case .assistant: AssistantView()
                case .files: StaleFilesView()
                case .screenshots: ScreenshotsView()
                case .dev: DevView()
                case .space: SpaceView()
                case .journal: JournalView()
                }
            }
            .navigationTitle(model.section.title)
            .background(AmbientBackground())
        }
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
        .alert("Algo deu errado", isPresented: .init(
            get: { model.lastError != nil },
            set: { if !$0 { model.lastError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.lastError ?? "")
        }
        .onAppear(perform: model.refreshFullDiskAccess)
    }

    private var sidebarFooter: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                model.section = .assistant
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(Theme.accentText)
                    Text("Perguntar").lineLimit(1)
                    Spacer(minLength: 0)
                }
                .font(.callout.weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .glass(cornerRadius: 12)
                .aiBeam(.pulseInner, cornerRadius: 12)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            Button {
                WindowCoordinator.shared.toggleCommandBar()
            } label: {
                HStack(spacing: 4) {
                    Text("Comandos")
                    KeyCap(model.hotKeyLabel)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
            }
            .buttonStyle(.plain)
        }
        .padding(10)
    }
}

// MARK: - Visão geral

struct OverviewView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let dev = model.dev.report
        let staleBytes = model.staleRecords.reduce(0) { $0 + $1.bytes }
        let safe = dev?.bytes(.safe) ?? 0
        let review = (dev?.bytes(.review) ?? 0) + staleBytes
        let care = dev?.bytes(.care) ?? 0

        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header

                if model.report == nil && dev == nil && !model.isBusy {
                    Card(padding: 24) {
                        Text("Comece com uma varredura").font(.title3.weight(.semibold))
                        Text("O Borracha olha Desktop, Downloads, Documentos e seus projetos de desenvolvimento. Nada sai do lugar sem você revisar.")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Card(padding: 22) {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text((safe + review).formattedBytes)
                                .font(.system(size: 40, weight: .bold))
                                .monospacedDigit()
                            Text("podem ser liberados, e nada sai do lugar sem você revisar")
                                .foregroundStyle(.secondary)
                        }
                        RiskBar(safe: safe, review: review, care: care)
                        HStack(spacing: 18) {
                            legend(.safe, safe.formattedBytes + " · recriável ou abandonado")
                            legend(.review, review.formattedBytes + " · pode estar em uso")
                            if care > 0 { legend(.care, care.formattedBytes + " · trabalho não salvo") }
                        }
                        .font(.callout)
                    }
                }

                macCard

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 14)], spacing: 14) {
                    moduleCard(.dev, title: "Dev",
                               value: dev.map { $0.reclaimableBytes.formattedBytes } ?? "—",
                               detail: dev.map { "\($0.items(in: .worktrees).count) worktrees, Xcode, simuladores e caches" }
                                   ?? "Worktrees, node_modules, Xcode, Docker",
                               badge: dev.map { (DevSafety.safe, $0.safeBytes.formattedBytes + " seguros") })
                    moduleCard(.files, title: "Arquivos parados",
                               value: model.report == nil ? "—" : staleBytes.formattedBytes,
                               detail: "\(model.staleRecords.count) itens sem uso há \(model.staleDays)+ dias",
                               badge: (DevSafety.review, "\(model.staleDays)+ dias"))
                    moduleCard(.screenshots, title: "Prints",
                               value: model.report == nil ? "—" : "\(model.report?.byKind[.screenshot]?.count ?? 0) prints",
                               detail: model.screenshots.isEmpty ? "Renomear e agrupar por tema"
                                   : "\(model.screenshots.count) com nome sugerido",
                               badge: nil)
                    moduleCard(.dev, title: "Processos",
                               value: dev.map { "\($0.items(in: .processes).count) rodando" } ?? "—",
                               detail: "Servidores de dev, MCP e LLMs locais",
                               badge: nil)
                    moduleCard(.space, title: "Espaço",
                               value: model.report?.totalBytes.formattedBytes ?? "—",
                               detail: "Desktop, Downloads e Documentos por tipo",
                               badge: nil)
                }

                Card {
                    HStack {
                        Text("Atividade recente").font(.headline)
                        Spacer()
                        Button("Abrir histórico") { model.section = .journal }
                            .buttonStyle(.link)
                    }
                    if model.journal.isEmpty {
                        Text("Nada feito ainda. Tudo que o Borracha mover, renomear ou mandar para o Lixo aparece aqui, com desfazer.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(model.journal.prefix(4)) { entry in
                            HStack {
                                Text(entry.detail ?? entry.source.lastPathComponent).lineLimit(1)
                                Spacer()
                                Text(entry.date.formatted(.relative(presentation: .named)))
                                    .foregroundStyle(.secondary)
                            }
                            .font(.callout)
                        }
                    }
                }
            }
            .padding(28)
        }
        .onAppear { model.monitor.acquire() }
        .onDisappear { model.monitor.release() }
    }

    /// Disco, memória e CPU em anéis; clicar abre a seção Mac.
    private var macCard: some View {
        let monitor = model.monitor
        return Button {
            model.section = .mac
        } label: {
            Card {
                HStack {
                    MonoLabel("Seu Mac")
                    Spacer()
                    Text("Ver detalhes").font(.caption).foregroundStyle(Theme.accentText)
                }
                HStack(spacing: 8) {
                    MiniRing(title: "Disco", fraction: monitor.disk?.usedFraction,
                             value: monitor.disk.map { "\(Int(($0.usedFraction * 100).rounded()))%" } ?? "—",
                             tint: MacPalette.level(monitor.disk?.usedFraction ?? 0))
                    MiniRing(title: "Memória", fraction: monitor.memory?.usedFraction,
                             value: monitor.memory.map { "\(Int(($0.usedFraction * 100).rounded()))%" } ?? "—",
                             tint: monitor.memory.map { MacPalette.color(for: $0.pressure) } ?? Theme.accent)
                    MiniRing(title: "CPU", fraction: monitor.cpu,
                             value: monitor.cpu.map { "\(Int(($0 * 100).rounded()))%" } ?? "—",
                             tint: MacPalette.level(monitor.cpu ?? 0))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(monitor.disk.map { "\($0.available.formattedBytes) livres" } ?? "Lendo…")
                            .font(.callout.weight(.semibold))
                        if let memory = monitor.memory, memory.pressure != .normal {
                            Label(MacPalette.label(for: memory.pressure), systemImage: "exclamationmark.triangle.fill")
                                .font(.caption).foregroundStyle(MacPalette.color(for: memory.pressure))
                            if memory.swapUsed > 1_000_000_000 {
                                Text("swap \(memory.swapUsed.formattedBytes)").font(.caption).foregroundStyle(.secondary)
                            }
                        } else if let memory = monitor.memory {
                            Text("\(memory.free.formattedBytes) de memória livre").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Visão geral").font(.largeTitle.weight(.bold))
                Text(statusLine).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if model.isBusy {
                ProgressView().controlSize(.small)
                Text(model.dev.isScanning ? "Olhando projetos…" : "\(model.filesSeen) arquivos…")
                    .foregroundStyle(.secondary)
            }
            Button("Varrer tudo", action: model.scanAll)
                .buttonStyle(.accent)
                .disabled(model.isBusy)
                .keyboardShortcut("r")
        }
    }

    private var statusLine: String {
        var parts: [String] = []
        if let date = model.report?.finishedAt {
            parts.append("Última varredura \(date.formatted(.relative(presentation: .named)))")
        }
        parts.append(model.fullDiskAccess == .granted ? "Acesso total ao disco ativo" : "Sem acesso total ao disco")
        return parts.joined(separator: " · ")
    }

    private func legend(_ safety: DevSafety, _ text: String) -> some View {
        HStack(spacing: 6) {
            RiskBadge(safety: safety)
            Text(text).foregroundStyle(.secondary)
        }
    }

    private func moduleCard(_ target: SidebarItem, title: String, value: String,
                            detail: String, badge: (DevSafety, String)?) -> some View {
        Button {
            model.section = target
        } label: {
            Card {
                HStack {
                    Text(title).font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    if let badge {
                        Text(badge.1)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .foregroundStyle(Theme.color(for: badge.0))
                            .background(Theme.color(for: badge.0).opacity(0.15), in: .capsule)
                    }
                }
                Text(value).font(.title2.weight(.bold)).monospacedDigit()
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Espaço

struct SpaceView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let report = model.report {
            let rows = report.byKind.map { ($0.key, $0.value) }.sorted { $0.1.bytes > $1.1.bytes }
            let largest = max(rows.first?.1.bytes ?? 1, 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("\(report.totalBytes.formattedBytes) em Desktop, Downloads e Documentos")
                        .font(.title2.weight(.bold))
                    Card {
                        ForEach(rows, id: \.0) { kind, total in
                            HStack(spacing: 12) {
                                Text(kind.label).frame(width: 110, alignment: .leading)
                                GeometryReader { geo in
                                    Capsule().fill(Theme.accent.opacity(0.75))
                                        .frame(width: max(4, geo.size.width * Double(total.bytes) / Double(largest)))
                                }
                                .frame(height: 10)
                                Text(total.bytes.formattedBytes).monospacedDigit().frame(width: 80, alignment: .trailing)
                                Text("\(total.count)").foregroundStyle(.secondary).monospacedDigit()
                                    .frame(width: 60, alignment: .trailing)
                            }
                            .font(.callout)
                        }
                    }
                    Text("\(report.skipped.count) itens ignorados (iCloud sem download, sem permissão) · varredura de \(String(format: "%.1f", report.duration)) s")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(28)
            }
        } else {
            ContentUnavailableView {
                Label("Nada escaneado ainda", systemImage: "chart.pie")
            } actions: {
                Button("Varrer tudo", action: model.scanAll).buttonStyle(.accent)
            }
        }
    }
}
