import AppKit
import BorrachaCore
import Carbon.HIToolbox
import SwiftUI

/// Abre a janela principal e a command bar a partir de qualquer lugar
/// (menu bar, atalho global, command bar). O Borracha é um app só de barra de menu,
/// então as janelas são gerenciadas aqui em vez de por cenas do SwiftUI.
@MainActor
final class WindowCoordinator: NSObject, NSWindowDelegate {
    static let shared = WindowCoordinator()

    private var model: AppModel?
    private var mainWindow: NSWindow?
    private var commandPanel: CommandPanel?
    private var hotKey: HotKey?

    func setUp(model: AppModel) {
        self.model = model
        // ⌥⌘B ("Borracha") é o padrão; se outro app já usa, cai para ⌃⌥Espaço.
        let candidates: [(UInt32, UInt32, String)] = [
            (UInt32(kVK_ANSI_B), UInt32(optionKey | cmdKey), "⌥⌘ B"),
            (UInt32(kVK_Space), UInt32(controlKey | optionKey), String(localized: "⌃⌥ Espaço")),
        ]
        for (keyCode, modifiers, label) in candidates {
            if let key = HotKey(keyCode: keyCode, modifiers: modifiers, handler: { [weak self] in
                self?.toggleCommandBar()
            }) {
                hotKey = key
                model.hotKeyLabel = label
                break
            }
        }
        // `--open [seção]` abre a janela ao iniciar (útil no desenvolvimento).
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--open") {
            let section = args.indices.contains(i + 1) ? SidebarItem(rawValue: args[i + 1]) : nil
            DispatchQueue.main.async { self.showMain(section: section) }
            if args.contains("--scan") { DispatchQueue.main.async { model.scanAll() } }
        }
        // `--fda-status <arquivo>`: grava "granted", "denied" ou "unknown" (diagnóstico de permissão).
        if let i = args.firstIndex(of: "--fda-status"), args.indices.contains(i + 1) {
            try? "\(FullDiskAccess.status())".write(toFile: args[i + 1], atomically: true, encoding: .utf8)
        }
        if let i = args.firstIndex(of: "--snapshots"), args.indices.contains(i + 1) {
            let folder = URL(filePath: args[i + 1])
            Task { await self.captureSnapshots(to: folder) }
        }
    }

    /// Modo de desenvolvimento: varre, fotografa cada seção e a command bar, e sai.
    /// Usa o desenho do próprio app, sem precisar de permissão de gravação de tela.
    private func captureSnapshots(to folder: URL) async {
        guard let model else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        showMain(section: .overview)
        if CommandLine.arguments.contains("--seed-memory") { await model.memory.seedForSnapshot() }
        model.scanAll()
        while model.isBusy || model.isAnalyzing || model.search.isIndexing { try? await Task.sleep(for: .seconds(1)) }
        try? await Task.sleep(for: .seconds(2))
        await model.search.search("contrato de aluguel pdf")
        for section in SidebarItem.allCases {
            showMain(section: section)
            // A tela Mac precisa de duas leituras de CPU e da lista de apps antes de ficar completa.
            try? await Task.sleep(for: .seconds(section == .mac || section == .overview ? 5 : section == .memory ? 4 : 1.5))
            if let view = mainWindow?.contentView { Self.write(view, to: folder.appending(path: "\(section.rawValue).png")) }
        }
        // A tela Mac é mais alta que a janela: fotografa inteira numa janela alta fora da tela.
        for (name, content) in [("mac-tall", AnyView(MacView())), ("memory-tall", AnyView(MemoryView())),
                                ("files-duplicates", AnyView(FilesHubView(tab: .duplicates))),
                                ("files-installers", AnyView(FilesHubView(tab: .installers)))] {
            let tall = NSWindow(contentRect: NSRect(x: 6000, y: 0, width: 1180, height: 1700),
                                styleMask: [.borderless], backing: .buffered, defer: false)
            tall.contentView = NSHostingView(rootView: ZStack { AmbientBackground(); content }
                .environment(model).preferredColorScheme(.dark))
            tall.orderFrontRegardless()
            try? await Task.sleep(for: .seconds(name == "mac-tall" ? 7 : 3))
            if let view = tall.contentView { Self.write(view, to: folder.appending(path: "\(name).png")) }
            tall.orderOut(nil)
        }

        // O popover da barra de menu: o mesmo conteúdo numa janela fora da tela.
        for (name, inChat) in [("popover", false), ("popover-chat", true)] {
            if inChat { model.assistant.seedForSnapshot() }
            let popover = NSWindow(contentRect: NSRect(x: 6000, y: 0, width: MenuBarView.size.width,
                                                       height: MenuBarView.size.height),
                                   styleMask: [.borderless], backing: .buffered, defer: false)
            popover.contentView = NSHostingView(rootView: MenuBarView(startInChat: inChat).environment(model))
            popover.orderFrontRegardless()
            try? await Task.sleep(for: .seconds(inChat ? 2 : 5))
            if let view = popover.contentView { Self.write(view, to: folder.appending(path: "\(name).png")) }
            popover.orderOut(nil)
        }

        toggleCommandBar()
        try? await Task.sleep(for: .seconds(1))
        if let view = commandPanel?.contentView { Self.write(view, to: folder.appending(path: "command-bar.png")) }
        NSApp.terminate(nil)
    }

    private static func write(_ view: NSView, to url: URL) {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    func showMain(section: SidebarItem? = nil) {
        guard let model else { return }
        if let section { model.section = section }
        if mainWindow == nil {
            let hosting = NSHostingController(rootView: MainWindow().environment(model))
            hosting.sceneBridgingOptions = [.toolbars, .title]
            let window = NSWindow(contentViewController: hosting)
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.toolbar = NSToolbar(identifier: "main")
            window.toolbarStyle = .unified
            window.titlebarAppearsTransparent = true
            window.appearance = NSAppearance(named: .darkAqua)
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 1180, height: 760))
            window.contentMinSize = NSSize(width: 900, height: 600)
            window.delegate = self
            window.center()
            window.setFrameAutosaveName("BorrachaMain")
            mainWindow = window
        }
        // Com a janela aberta o Borracha vira um app comum: ícone no Dock e no ⌘Tab.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        mainWindow?.makeKeyAndOrderFront(nil)
    }

    /// Fechou a janela: some do Dock e fica só na barra de menu.
    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === mainWindow else { return }
        NSApp.setActivationPolicy(.accessory)
    }

    /// Abrir pelo Finder, Spotlight ou Launchpad mostra a janela. Os modos de
    /// desenvolvimento (`--open`, `--snapshots`, `--fda-status`) cuidam de si mesmos.
    func didFinishLaunching() {
        let args = CommandLine.arguments
        guard !["--open", "--snapshots", "--fda-status"].contains(where: args.contains) else { return }
        showMain()
    }

    func toggleCommandBar() {
        guard let model else { return }
        if let panel = commandPanel, panel.isVisible {
            panel.orderOut(nil)
            return
        }
        let panel = commandPanel ?? CommandPanel(model: model)
        commandPanel = panel
        panel.present()
    }

    func closeCommandBar() {
        commandPanel?.orderOut(nil)
    }
}

/// Atalho de teclado global via Carbon. Não pede permissão de Acessibilidade.
final class HotKey {
    private var ref: EventHotKeyRef?
    private let id: UInt32
    @MainActor private static var handlers: [UInt32: @MainActor () -> Void] = [:]
    @MainActor private static var nextID: UInt32 = 1
    @MainActor private static var installed = false

    /// Devolve nil se a combinação já estiver registrada por outro app.
    @MainActor
    init?(keyCode: UInt32, modifiers: UInt32, handler: @escaping @MainActor () -> Void) {
        Self.installHandlerIfNeeded()
        id = Self.nextID
        Self.nextID += 1
        let hotKeyID = EventHotKeyID(signature: OSType(0x4252_4348), id: id) // "BRCH"
        let status = RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr else { return nil }
        Self.handlers[id] = handler
    }

    @MainActor
    private static func installHandlerIfNeeded() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKeyID = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            let id = hotKeyID.id
            DispatchQueue.main.async {
                MainActor.assumeIsolated { HotKey.handlers[id]?() }
            }
            return noErr
        }, 1, &spec, nil, nil)
    }
}
