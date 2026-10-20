import AppKit
import BorrachaCore
import SwiftUI

/// Um item da command bar. Nenhum comando apaga nada direto: os destrutivos
/// abrem a janela com os itens já selecionados, para você revisar e confirmar.
struct PaletteCommand: Identifiable {
    enum Group: String, CaseIterable {
        case ask = "Perguntar"
        case files = "Arquivos"
        case suggestions = "Sugestões"
        case actions = "Ações"
        case navigation = "Ir para"

        /// Nome mostrado na tela (o rawValue fica só como identificador).
        var title: String {
            switch self {
            case .ask: String(localized: "Perguntar")
            case .files: String(localized: "Arquivos")
            case .suggestions: String(localized: "Sugestões")
            case .actions: String(localized: "Ações")
            case .navigation: String(localized: "Ir para")
            }
        }
    }

    let id: String
    let group: Group
    let title: String
    var subtitle = ""
    let icon: String
    var tint: Color = .secondary
    let run: @MainActor () -> Void
    /// ⌘↵: mostrar no Finder (só os arquivos achados na busca).
    var reveal: (@MainActor () -> Void)?
}

@MainActor
@Observable
final class CommandBarModel {
    var query = "" {
        didSet { if query != oldValue { searchFiles() } }
    }
    var highlighted = 0
    private(set) var fileHits: [PaletteCommand] = []
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    /// Muda a cada abertura, para a view recolocar o foco no campo.
    var presentation = 0

    private let app: AppModel

    init(app: AppModel) {
        self.app = app
    }

    var results: [PaletteCommand] {
        let words = Self.fold(query).split(separator: " ").map(String.init)
        let all = Self.commands(for: app)
        guard !words.isEmpty else { return all }
        let question = query.trimmingCharacters(in: .whitespaces)
        let ask = PaletteCommand(
            id: "ask", group: .ask, title: "“\(question)”", subtitle: String(localized: "Perguntar ao Assistente · Tab"),
            icon: "sparkles", tint: Theme.accentText,
            run: { [app] in Self.ask(question, app: app) }
        )
        return [ask] + fileHits + all.filter { command in
            let text = Self.fold(command.title + " " + command.subtitle + " " + command.group.title)
            return words.allSatisfy(text.contains)
        }
    }

    /// Procura arquivos enquanto a pessoa digita (com um pequeno atraso para não buscar a cada tecla).
    private func searchFiles() {
        searchTask?.cancel()
        let text = query.trimmingCharacters(in: .whitespaces)
        guard text.count >= 2 else { fileHits = []; return }
        searchTask = Task { [app] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let hits = await app.search.hits(for: text, limit: 6)
            guard !Task.isCancelled else { return }
            fileHits = hits.map { hit in
                PaletteCommand(id: "file-\(hit.path)", group: .files, title: hit.name,
                               subtitle: Self.subtitle(hit), icon: Self.icon(hit.kind), tint: Theme.accentText,
                               run: { app.search.open(hit) }, reveal: { app.search.reveal(hit) })
            }
        }
    }

    static func subtitle(_ hit: SearchHit) -> String {
        var parts = [hit.folder]
        if let date = hit.modified { parts.append(date.formatted(date: .abbreviated, time: .omitted)) }
        if hit.reasons == [.meaning] { parts.append(String(localized: "parecido")) }
        return parts.joined(separator: " · ")
    }

    static func icon(_ kind: FileKind) -> String {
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

    func revealHighlighted() {
        let list = results
        guard list.indices.contains(highlighted), let reveal = list[highlighted].reveal else { return }
        WindowCoordinator.shared.closeCommandBar()
        reveal()
    }

    var highlightedCanReveal: Bool {
        let list = results
        return list.indices.contains(highlighted) && list[highlighted].reveal != nil
    }

    func prewarm() {
        app.assistant.prewarm()
    }

    func move(_ delta: Int) {
        let count = results.count
        guard count > 0 else { return }
        highlighted = (highlighted + delta + count) % count
    }

    func runHighlighted() {
        let list = results
        guard list.indices.contains(highlighted) else { return }
        run(list[highlighted])
    }

    func run(_ command: PaletteCommand) {
        WindowCoordinator.shared.closeCommandBar()
        command.run()
    }

    /// Tab: leva o texto digitado para o chat.
    func askAssistant() {
        let question = query.trimmingCharacters(in: .whitespaces)
        WindowCoordinator.shared.closeCommandBar()
        Self.ask(question, app: app)
    }

    static func ask(_ question: String, app: AppModel) {
        WindowCoordinator.shared.showMain(section: .assistant)
        if !question.isEmpty { app.assistant.send(question) }
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    static func commands(for app: AppModel) -> [PaletteCommand] {
        var list: [PaletteCommand] = []
        let open = { (section: SidebarItem) in WindowCoordinator.shared.showMain(section: section) }

        if let dev = app.dev.report {
            func review(_ items: [DevItem], id: String, title: String, icon: String) {
                guard !items.isEmpty else { return }
                let bytes = items.reduce(0) { $0 + $1.bytes }
                list.append(PaletteCommand(
                    id: id, group: .suggestions, title: title,
                    subtitle: String(localized: "\(items.count) itens · \(bytes.formattedBytes) · Seguro"),
                    icon: icon, tint: Theme.safe,
                    run: { app.dev.reviewSelection(items); open(.dev) }
                ))
            }
            let safe = dev.items.filter { $0.safety == .safe && $0.action.isReversible }
            review(safe.filter { $0.category == .xcode }, id: "xcode",
                   title: String(localized: "Limpar caches seguros do Xcode"), icon: "hammer")
            review(safe.filter { $0.category == .worktrees }, id: "worktrees",
                   title: String(localized: "Remover worktrees já mergeados"), icon: "arrow.triangle.branch")
            review(safe.filter { $0.category == .toolCaches }, id: "caches",
                   title: String(localized: "Limpar caches de ferramentas"), icon: "internaldrive")
            review(safe.filter { $0.category == .dependencies || $0.category == .buildOutputs },
                   id: "deps", title: String(localized: "Limpar dependências de projetos parados"), icon: "shippingbox")

            for process in dev.items(in: .processes).prefix(6) {
                list.append(PaletteCommand(
                    id: "proc-\(process.id)", group: .suggestions, title: String(localized: "Encerrar \(process.title)"),
                    subtitle: process.detail, icon: "xmark.octagon", tint: Theme.review,
                    run: { app.dev.reviewSelection([process]); open(.dev) }
                ))
            }
        } else {
            list.append(PaletteCommand(
                id: "scan-dev", group: .suggestions, title: String(localized: "Escanear modo dev"),
                subtitle: String(localized: "Worktrees, node_modules, Xcode, Docker e processos"),
                icon: "chevron.left.forwardslash.chevron.right", tint: Theme.accentText,
                run: { app.dev.scan(); open(.dev) }
            ))
        }

        if !app.staleRecords.isEmpty {
            let bytes = app.staleRecords.reduce(0) { $0 + $1.bytes }
            list.append(PaletteCommand(
                id: "stale", group: .suggestions,
                title: String(localized: "Revisar arquivos parados há \(app.staleDays)+ dias"),
                subtitle: String(localized: "\(app.staleRecords.count) itens · \(bytes.formattedBytes)"),
                icon: "clock", tint: Theme.review, run: { open(.files) }
            ))
        }
        if !app.screenshots.isEmpty {
            list.append(PaletteCommand(
                id: "prints", group: .suggestions, title: String(localized: "Organizar prints"),
                subtitle: String(localized: "\(app.screenshots.count) com nome sugerido"),
                icon: "camera.viewfinder", tint: Theme.accentText, run: { open(.screenshots) }
            ))
        }

        list.append(PaletteCommand(id: "scan-all", group: .actions, title: String(localized: "Varrer tudo"),
                                   subtitle: String(localized: "Arquivos e modo dev"), icon: "arrow.clockwise",
                                   tint: Theme.accentText, run: { app.scanAll(); open(.overview) }))
        list.append(PaletteCommand(id: "fda", group: .actions, title: String(localized: "Abrir ajustes de Acesso Total ao Disco"),
                                   icon: "lock.shield", run: app.openFullDiskAccessSettings))
        for item in SidebarItem.allCases {
            list.append(PaletteCommand(id: "nav-\(item.rawValue)", group: .navigation, title: item.title,
                                       icon: item.icon, run: { open(item) }))
        }
        return list
    }
}

/// Painel flutuante sem ativar o app (como o Raycast). Fecha ao perder o foco.
final class CommandPanel: NSPanel {
    private let state: CommandBarModel
    private var monitor: Any?

    @MainActor
    init(model: AppModel) {
        state = CommandBarModel(app: model)
        super.init(contentRect: NSRect(x: 0, y: 0, width: 680, height: 460),
                   styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        appearance = NSAppearance(named: .darkAqua)
        contentView = NSHostingView(rootView: CommandBarView(state: state).environment(model))
    }

    override var canBecomeKey: Bool { true }

    @MainActor
    func present() {
        state.query = ""
        state.highlighted = 0
        state.presentation += 1
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            setFrameOrigin(NSPoint(x: visible.midX - frame.width / 2,
                                   y: visible.minY + visible.height * 0.62 - frame.height / 2))
        }
        makeKeyAndOrderFront(nil)
        installMonitor()
        // Quem abre a command bar costuma perguntar algo: já deixa o Claude Code aquecido.
        state.prewarm()
    }

    override func resignKey() {
        super.resignKey()
        orderOut(nil)
    }

    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    @MainActor
    private func installMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isKeyWindow else { return event }
            switch Int(event.keyCode) {
            case 125: self.state.move(1); return nil          // ↓
            case 126: self.state.move(-1); return nil         // ↑
            case 36, 76:                                      // ↵ (⌘↵ mostra no Finder)
                if event.modifierFlags.contains(.command) { self.state.revealHighlighted() } else { self.state.runHighlighted() }
                return nil
            case 53: self.orderOut(nil); return nil           // esc
            case 48: self.state.askAssistant(); return nil    // tab
            default: return event
            }
        }
    }
}

struct CommandBarView: View {
    @Bindable var state: CommandBarModel
    @Environment(AppModel.self) private var app
    @FocusState private var focused: Bool

    var body: some View {
        let results = state.results
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Buscar arquivos e comandos, ou perguntar ao Assistente", text: $state.query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($focused)
                    .onChange(of: state.query) { state.highlighted = 0 }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(PaletteCommand.Group.allCases, id: \.self) { group in
                            let rows = results.enumerated().filter { $0.element.group == group }
                            if !rows.isEmpty {
                                MonoLabel(group.title)
                                    .padding(.horizontal, 12)
                                    .padding(.top, 10)
                                    .padding(.bottom, 4)
                                ForEach(rows, id: \.element.id) { index, command in
                                    row(command, highlighted: index == state.highlighted)
                                        .id(command.id)
                                        .onTapGesture { state.run(command) }
                                        .onHover { if $0 { state.highlighted = index } }
                                }
                            }
                        }
                        if results.isEmpty {
                            Text("Nada encontrado para “\(state.query)”.")
                                .foregroundStyle(.secondary)
                                .padding(16)
                        }
                    }
                    .padding(8)
                }
                .onChange(of: state.highlighted) {
                    if results.indices.contains(state.highlighted) {
                        proxy.scrollTo(results[state.highlighted].id)
                    }
                }
            }

            Divider()
            HStack(spacing: 14) {
                HStack(spacing: 6) {
                    Image(nsImage: MenuBarGlyph.image).renderingMode(.template).foregroundStyle(Theme.accentText)
                    MonoLabel("Borracha")
                }
                Spacer()
                HStack(spacing: 4) { Text("Perguntar"); KeyCap("Tab") }
                HStack(spacing: 4) { Text("Abrir"); KeyCap("↵") }
                if state.highlightedCanReveal { HStack(spacing: 4) { Text("Finder"); KeyCap("⌘↵") } }
                HStack(spacing: 4) { Text("Navegar"); KeyCap("↑↓") }
                HStack(spacing: 4) { Text("Fechar"); KeyCap("esc") }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(width: 680, height: 460)
        .background(.ultraThinMaterial, in: .rect(cornerRadius: 18))
        .background(Theme.canvas.opacity(0.75), in: .rect(cornerRadius: 18))
        .bicolorBorder(cornerRadius: 18)
        .preferredColorScheme(.dark)
        .tint(Theme.accent)
        .onAppear { focused = true }
        .onChange(of: state.presentation) { focused = true }
    }

    private func row(_ command: PaletteCommand, highlighted: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: command.icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(command.tint)
                .frame(width: 28, height: 28)
                .background(command.tint.opacity(0.15), in: .rect(cornerRadius: 7))
            Text(command.title).lineLimit(1)
            Spacer(minLength: 12)
            Text(command.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(highlighted ? Theme.selectedRow : .clear, in: .rect(cornerRadius: 9))
        .contentShape(.rect)
    }
}
