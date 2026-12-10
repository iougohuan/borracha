import AppKit
import SwiftUI

@main
struct BorrachaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model: AppModel

    init() {
        let model = AppModel()
        _model = State(initialValue: model)
        // A janela principal e a command bar são AppKit, para abrirem de qualquer lugar.
        WindowCoordinator.shared.setUp(model: model)
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarView()
                .environment(model)
        } label: {
            Image(nsImage: MenuBarGlyph.image)
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor func applicationDidFinishLaunching(_ notification: Notification) {
        WindowCoordinator.shared.didFinishLaunching()
    }

    /// Clicar no ícone do Dock (ou abrir o app de novo) traz a janela de volta.
    @MainActor func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        WindowCoordinator.shared.showMain()
        return true
    }
}
