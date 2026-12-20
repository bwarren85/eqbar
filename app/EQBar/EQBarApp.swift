import AppKit
import SwiftUI

@main
struct EQBarApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra {
            PanelView(model: delegate.model)
        } label: {
            Image(nsImage: MenuBarIcon.image(dimmed: delegate.model.iconDimmed))
        }
        .menuBarExtraStyle(.window)

        Window("Edit Bands", id: "editor") {
            EditorView(model: delegate.model)
        }
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
    }
}

/// Owns the model, so the core starts with the app rather than when a scene first draws, and
/// is shut down (restoring normal audio) however the app quits.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = CoreModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The unit tests run inside the app: don't touch audio there.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        model.start()
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [model] _ in
            MainActor.assumeIsolated { model.systemDidWake() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.shutdown()
    }
}

/// The menu bar icon. The menu bar ignores SwiftUI opacity on a MenuBarExtra label, so the
/// dimmed icon is a template image with the alpha baked in (the Phase 2 spike). Both images are
/// made once.
@MainActor
enum MenuBarIcon {
    private static let normal = make(alpha: 1)
    private static let dimmed = make(alpha: 0.45)

    static func image(dimmed isDimmed: Bool) -> NSImage {
        isDimmed ? dimmed : normal
    }

    private static func make(alpha: CGFloat) -> NSImage {
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
        guard let symbol = NSImage(systemSymbolName: "slider.vertical.3", accessibilityDescription: "EQ Bar")?
            .withSymbolConfiguration(config) else { return NSImage() }
        let image = NSImage(size: symbol.size, flipped: false) { rect in
            symbol.draw(in: rect, from: .zero, operation: .sourceOver, fraction: alpha)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "EQ Bar"
        return image
    }
}
