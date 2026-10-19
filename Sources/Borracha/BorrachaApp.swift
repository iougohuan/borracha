import AppKit
import SwiftUI

@main
struct BorrachaApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuBarView()
                .environment(model)
        } label: {
            Image(systemName: "eraser")
        }
        .menuBarExtraStyle(.window)

        Window("Borracha", id: WindowID.main) {
            MainWindow()
                .environment(model)
                .frame(minWidth: 820, minHeight: 520)
        }
        .defaultSize(width: 980, height: 640)
    }
}

enum WindowID {
    static let main = "main"
}
