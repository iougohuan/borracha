import AppKit
import SwiftUI

@main
struct BorrachaApp: App {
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
