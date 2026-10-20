import BorrachaCore
import SwiftUI

enum SidebarItem: String, CaseIterable, Identifiable {
    case overview, search, suggestions, mac, assistant, files, screenshots, dev, space, memory, journal
    var id: Self { self }

    var title: String {
        switch self {
        case .overview: String(localized: "Visão geral")
        case .search: String(localized: "Buscar")
        case .suggestions: String(localized: "Sugestões")
        case .mac: String(localized: "Mac")
        case .assistant: String(localized: "Assistente")
        case .files: String(localized: "Arquivos")
        case .screenshots: String(localized: "Prints")
        case .dev: String(localized: "Dev")
        case .space: String(localized: "Espaço")
        case .memory: String(localized: "Memória")
        case .journal: String(localized: "Histórico")
        }
    }

    var icon: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .search: "magnifyingglass"
        case .suggestions: "lightbulb"
        case .mac: "laptopcomputer"
        case .assistant: "sparkles"
        case .files: "folder"
        case .screenshots: "camera.viewfinder"
        case .dev: "chevron.left.forwardslash.chevron.right"
        case .space: "chart.pie"
        case .memory: "brain"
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
                    .badge(item == .suggestions ? model.suggestions.count : 0)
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
                case .search: SearchView()
                case .suggestions: SuggestionsView()
                case .mac: MacView()
                case .assistant: AssistantView()
                case .files: FilesHubView()
                case .screenshots: ScreenshotsView()
                case .dev: DevView()
                case .space: SpaceView()
                case .memory: MemoryView()
                case .journal: JournalView()
                }
            }
            .navigationTitle(model.section.title)
            .background(AmbientBackground())
        }
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
        .alert("Borracha", isPresented: .init(
            get: { model.notice != nil },
            set: { if !$0 { model.notice = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.notice ?? "")
        }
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
                            legend(.safe, String(localized: "\(safe.formattedBytes) · recriável ou abandonado"))
                            legend(.review, String(localized: "\(review.formattedBytes) · pode estar em uso"))
                            if care > 0 { legend(.care, String(localized: "\(care.formattedBytes) · trabalho não salvo")) }
                        }
                        .font(.callout)
                    }
                }

                if model.memory.isAvailable && !model.memory.noticeAcknowledged { MemoryNotice() }

                macCard

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 14)], spacing: 14) {
                    moduleCard(.dev, title: String(localized: "Dev"),
                               value: dev.map { $0.reclaimableBytes.formattedBytes } ?? "—",
                               detail: dev.map { String(localized: "\($0.items(in: .worktrees).count) worktrees, Xcode, simuladores e caches") }
                                   ?? String(localized: "Worktrees, node_modules, Xcode, Docker"),
                               badge: dev.map { (DevSafety.safe, String(localized: "\($0.safeBytes.formattedBytes) seguros")) })
                    moduleCard(.files, title: String(localized: "Arquivos parados"),
                               value: model.report == nil ? "—" : staleBytes.formattedBytes,
                               detail: String(localized: "\(model.staleRecords.count) itens sem uso há \(model.staleDays)+ dias"),
                               badge: (DevSafety.review, String(localized: "\(model.staleDays)+ dias")))
                    moduleCard(.screenshots, title: String(localized: "Prints"),
                               value: model.report == nil ? "—" : String(localized: "\(model.report?.byKind[.screenshot]?.count ?? 0) prints"),
                               detail: model.screenshots.isEmpty ? String(localized: "Renomear e agrupar por tema")
                                   : String(localized: "\(model.screenshots.count) com nome sugerido"),
                               badge: nil)
                    moduleCard(.dev, title: String(localized: "Processos"), icon: "memorychip",
                               value: dev.map { String(localized: "\($0.items(in: .processes).count) rodando") } ?? "—",
                               detail: String(localized: "Servidores de dev, MCP e LLMs locais"),
                               badge: nil)
                    moduleCard(.space, title: String(localized: "Espaço"),
                               value: model.report?.totalBytes.formattedBytes ?? "—",
                               detail: String(localized: "Desktop, Downloads e Documentos por tipo"),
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
                                Text((entry.automaticRuleID == nil ? entry.detail : nil) ?? entry.source.lastPathComponent).lineLimit(1)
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

    /// Disco, memória e CPU em anéis (valores absolutos); clicar abre a seção Mac.
    private var macCard: some View {
        let monitor = model.monitor
        return Button {
            model.section = .mac
        } label: {
            Card {
                HStack {
                    GroupLabel("Seu Mac", icon: "laptopcomputer")
                    Spacer()
                    Text("Ver detalhes").font(.caption).foregroundStyle(Theme.accentText)
                }
                HStack(spacing: 8) {
                    MacRings()
                    VStack(alignment: .leading, spacing: 6) {
                        if let memory = monitor.memory {
                            if memory.pressure != .normal {
                                Label(MacPalette.label(for: memory.pressure), systemImage: "exclamationmark.triangle.fill")
                                    .font(.callout.weight(.semibold))
                                    .foregroundStyle(MacPalette.color(for: memory.pressure))
                            }
                            Label("Swap \(memory.swapUsed.formattedBytes) de \(memory.swapTotal.formattedBytes)",
                                  systemImage: "arrow.up.arrow.down")
                                .font(.caption).foregroundStyle(.secondary)
                            Label("\(memory.free.formattedBytes) de memória livre", systemImage: "tray")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if let disk = monitor.disk {
                            Label("\(disk.purgeable.formattedBytes) purgáveis no disco", systemImage: "arrow.triangle.2.circlepath")
                                .font(.caption).foregroundStyle(.secondary)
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
                Text(model.dev.isScanning ? LocalizedStringKey("Olhando projetos…") : LocalizedStringKey("\(model.filesSeen) arquivos…"))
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
            parts.append(String(localized: "Última varredura \(date.formatted(.relative(presentation: .named)))"))
        }
        parts.append(model.fullDiskAccess == .granted ? String(localized: "Acesso total ao disco ativo") : String(localized: "Sem acesso total ao disco"))
        return parts.joined(separator: " · ")
    }

    private func legend(_ safety: DevSafety, _ text: String) -> some View {
        HStack(spacing: 6) {
            RiskBadge(safety: safety)
            Text(text).foregroundStyle(.secondary)
        }
    }

    private func moduleCard(_ target: SidebarItem, title: String, icon: String? = nil, value: String,
                            detail: String, badge: (DevSafety, String)?) -> some View {
        Button {
            model.section = target
        } label: {
            Card {
                HStack {
                    Label(title, systemImage: icon ?? target.icon)
                        .font(.callout).foregroundStyle(.secondary)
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
