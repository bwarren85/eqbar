import AppKit
import SwiftUI

/// Reports whether the window holding this view is on screen. SwiftUI's onAppear/onDisappear
/// can't be trusted for this: the menu bar panel keeps its views alive between openings.
struct WindowVisibility: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> VisibilityView {
        let view = VisibilityView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: VisibilityView, context: Context) {
        view.onChange = onChange
    }

    final class VisibilityView: NSView {
        var onChange: ((Bool) -> Void)?
        private var observer: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            if let window {
                observer = NotificationCenter.default.addObserver(
                    forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.report() }
                }
            }
            // Not during the view update that moved this view: SwiftUI state can't change then.
            DispatchQueue.main.async { [weak self] in self?.report() }
        }

        private func report() {
            onChange?(window?.occlusionState.contains(.visible) == true)
        }
    }
}
