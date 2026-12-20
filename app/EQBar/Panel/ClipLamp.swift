import SwiftUI

/// What the clip lamp shows.
enum ClipLamp: Equatable {
    case quiet
    case signal
    case clipped

    /// A clip keeps the lamp red this long, so a single overload is still seen.
    static let clipHold: TimeInterval = 2
    /// Signal keeps the lamp green this long. The engine's peaks arrive in bursts (often one
    /// 0.25 s read in three has any), so a lamp that only looked at the latest read would
    /// flicker and read as grey.
    static let signalHold: TimeInterval = 0.75
    /// About −60 dBFS: below this the output counts as quiet.
    static let signalFloor: Float = 0.001

    /// `lastClip` and `lastSignal` are when a read last showed a clip or any signal.
    static func state(lastClip: Date?, lastSignal: Date?, now: Date) -> ClipLamp {
        if let lastClip, now.timeIntervalSince(lastClip) < clipHold { return .clipped }
        if let lastSignal, now.timeIntervalSince(lastSignal) < signalHold { return .signal }
        return .quiet
    }
}

/// The panel's clip lamp. It polls the core's meters at 4 Hz, and only while the panel's window
/// is on screen: the timeline is removed when the panel closes.
struct ClipLampView: View {
    let model: CoreModel
    @State private var onScreen = false
    @State private var lamp = ClipLamp.quiet
    @State private var lastClip: Date?
    @State private var lastSignal: Date?

    var body: some View {
        Group {
            if onScreen {
                TimelineView(.periodic(from: .now, by: 0.25)) { context in
                    dot.onChange(of: context.date) { _, now in tick(now) }
                }
            } else {
                dot
            }
        }
        .background(WindowVisibility { visible in
            if onScreen != visible { onScreen = visible }
        })
        .help("Clip indicator: green with signal, red when the output clips")
        .accessibilityElement()
        .accessibilityLabel("Clip indicator")
        .accessibilityValue(accessibilityValue)
    }

    private var dot: some View {
        Circle()
            .fill(color)
            .frame(width: 7, height: 7)
    }

    private var color: Color {
        switch lamp {
        case .quiet: Color.secondary.opacity(0.4)
        case .signal: .green
        case .clipped: .red
        }
    }

    private var accessibilityValue: String {
        switch lamp {
        case .quiet: "Quiet"
        case .signal: "Signal"
        case .clipped: "Clipped"
        }
    }

    private func tick(_ now: Date) {
        let meters = model.meters()
        if meters.clipped { lastClip = now }
        if meters.output >= ClipLamp.signalFloor { lastSignal = now }
        lamp = ClipLamp.state(lastClip: lastClip, lastSignal: lastSignal, now: now)
    }
}
