import SwiftUI

/// What the clip lamp shows.
enum ClipLamp: Equatable {
    case quiet
    case signal
    case clipped

    /// A clip keeps the lamp red this long, so a single overload is still seen.
    static let hold: TimeInterval = 2
    /// About −60 dBFS: below this the output counts as quiet.
    static let signalFloor: Float = 0.001

    static func state(meters: Meters, lastClip: Date?, now: Date) -> ClipLamp {
        if meters.clipped { return .clipped }
        if let lastClip, now.timeIntervalSince(lastClip) < hold { return .clipped }
        return meters.output >= signalFloor ? .signal : .quiet
    }
}

/// The panel's clip lamp. It polls the core's meters at 4 Hz, and only while it's on screen:
/// the timeline stops when the panel closes.
struct ClipLampView: View {
    let model: CoreModel
    @State private var onScreen = false
    @State private var lamp = ClipLamp.quiet
    @State private var lastClip: Date?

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
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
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
        lamp = ClipLamp.state(meters: meters, lastClip: lastClip, now: now)
    }
}
