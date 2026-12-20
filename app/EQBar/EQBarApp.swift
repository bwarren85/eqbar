import SwiftUI

@main
struct EQBarApp: App {
    var body: some Scene {
        MenuBarExtra("EQ Bar", systemImage: "slider.vertical.3") {
            PanelView()
        }
        .menuBarExtraStyle(.window)
    }
}
