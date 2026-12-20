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
            EditorView(core: delegate.model)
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

/// The menu bar icon: three faders with solid knobs, matching the app icon. The menu bar
/// ignores SwiftUI opacity on a MenuBarExtra label, so the dimmed icon is a template image with
/// the alpha baked in (the Phase 2 spike). Both images are made once.
@MainActor
enum MenuBarIcon {
    /// 18 pt reads better than 16 next to the system's icons (tried both in the menu bar).
    private static let height: CGFloat = 18
    private static let normal = make(alpha: 1)
    private static let dimmed = make(alpha: 0.45)

    static func image(dimmed isDimmed: Bool) -> NSImage {
        isDimmed ? dimmed : normal
    }

    private static func make(alpha: CGFloat) -> NSImage {
        let glyph = faders(height: height)
        let image = NSImage(size: glyph.size, flipped: false) { rect in
            glyph.draw(in: rect, from: .zero, operation: .sourceOver, fraction: alpha)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "EQ Bar"
        return image
    }

    /// Drawn on a 20 × 18 unit grid: each track is lit up to its knob and faint above it.
    private static func faders(height: CGFloat) -> NSImage {
        let unit = height / 18
        return NSImage(size: NSSize(width: 20 * unit, height: height), flipped: false) { rect in
            let bottom = 2.6 * unit, top = rect.height - 2.6 * unit
            for (x, knob) in zip([3.4, 10, 16.6], [0.62, 0.30, 0.52]) {
                let x = x * unit
                let y = bottom + (top - bottom) * knob
                stroke(from: bottom, to: top, x: x, width: 2 * unit, color: .black.withAlphaComponent(0.35))
                stroke(from: bottom, to: y, x: x, width: 2 * unit, color: .black)
                let radius = 2.6 * unit
                NSBezierPath(ovalIn: NSRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius)).fill()
            }
            return true
        }
    }

    private static func stroke(from low: CGFloat, to high: CGFloat, x: CGFloat, width: CGFloat, color: NSColor) {
        let path = NSBezierPath()
        path.lineWidth = width
        path.lineCapStyle = .round
        path.move(to: NSPoint(x: x, y: low))
        path.line(to: NSPoint(x: x, y: high))
        color.set()
        path.stroke()
    }
}
