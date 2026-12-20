import AppKit
import SwiftUI

/// The interactive curve: drag a numbered handle to change frequency and gain, scroll or pinch
/// to change the selected band's Q, double-click empty space to add a peak band.
struct CurveEditor: View {
    let editor: EditorModel

    /// The gain range is held while a gesture runs, so the axis doesn't rescale under the pointer.
    @State private var heldRange: Float?
    @State private var pinchStartQ: Float?
    @State private var hovering = false
    @State private var scrollMonitor: Any?

    private static let gridFreqs: [Float] = [50, 100, 200, 500, 1000, 2000, 5000, 10_000]
    private static let freqLabels: [(Float, String)] = [(20, "20"), (100, "100"), (1000, "1k"), (10_000, "10k"), (20_000, "20k")]
    static let space = "curve"
    private static let inset = EdgeInsets(top: 10, leading: 34, bottom: 20, trailing: 10)

    var body: some View {
        GeometryReader { geometry in
            let plot = plotRect(in: geometry.size)
            let axes = PlotAxes(size: plot.size, rangeDb: range)
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in draw(in: &context, plot: plot, axes: axes) }
                    .accessibilityHidden(true)
                ForEach(Array(bands.enumerated()), id: \.offset) { index, band in
                    BandHandle(index: index, band: band, selected: editor.selection == index)
                        .position(handlePoint(band, plot: plot, axes: axes))
                        .gesture(drag(index, band: band, plot: plot, axes: axes))
                        .accessibilityActions { accessibilityActions(index, band: band) }
                        .accessibilityAdjustableAction { direction in
                            editor.editBand(index, "Change Gain") {
                                $0.gain = Nudge.gain($0.gain, up: direction == .increment, big: false)
                            }
                        }
                }
            }
            .coordinateSpace(.named(Self.space))
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { location in
                guard plot.contains(location) else { return }
                let point = CGPoint(x: location.x - plot.minX, y: location.y - plot.minY)
                editor.addBand(freq: axes.freq(point.x), gain: (axes.gain(point.y) * 2).rounded() / 2)
            }
            .gesture(pinch)
            .onContinuousHover { phase in
                if case .active = phase { hovering = true } else { hovering = false }
            }
        }
        .onAppear(perform: installScrollMonitor)
        .onDisappear(perform: removeScrollMonitor)
    }

    private var bands: [Band] { editor.profile?.bands ?? [] }

    private var range: Float {
        heldRange ?? PlotAxes.range(for: editor.curve + bands.map(\.gain))
    }

    private func plotRect(in size: CGSize) -> CGRect {
        CGRect(x: Self.inset.leading, y: Self.inset.top,
               width: max(size.width - Self.inset.leading - Self.inset.trailing, 1),
               height: max(size.height - Self.inset.top - Self.inset.bottom, 1))
    }

    /// Pass filters sit on the 0 dB line: they have no gain to drag.
    private func handlePoint(_ band: Band, plot: CGRect, axes: PlotAxes) -> CGPoint {
        CGPoint(x: plot.minX + axes.x(band.freq), y: plot.minY + axes.y(band.kind.hasGain ? band.gain : 0))
    }

    // MARK: Drawing

    private func draw(in context: inout GraphicsContext, plot: CGRect, axes: PlotAxes) {
        func line(_ from: CGPoint, _ to: CGPoint) -> Path {
            Path { $0.move(to: from); $0.addLine(to: to) }
        }

        for freq in Self.gridFreqs {
            let x = plot.minX + axes.x(freq)
            context.stroke(line(CGPoint(x: x, y: plot.minY), CGPoint(x: x, y: plot.maxY)), with: .style(.quaternary), lineWidth: 0.5)
        }
        let step: Float = range > 12 ? 12 : 6
        for db in stride(from: -range, through: range, by: step) {
            let y = plot.minY + axes.y(db)
            context.stroke(line(CGPoint(x: plot.minX, y: y), CGPoint(x: plot.maxX, y: y)),
                           with: .style(db == 0 ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.quaternary)), lineWidth: db == 0 ? 1 : 0.5)
            context.draw(Text(Self.gainLabel(db)).font(.caption2).foregroundStyle(.secondary).monospacedDigit(),
                         at: CGPoint(x: plot.minX - 6, y: y), anchor: .trailing)
        }
        for (freq, label) in Self.freqLabels {
            let x = min(max(plot.minX + axes.x(freq), plot.minX + 8), plot.maxX - 8)
            context.draw(Text(label).font(.caption2).foregroundStyle(.secondary),
                         at: CGPoint(x: x, y: plot.maxY + 4), anchor: .top)
        }

        context.clip(to: Path(plot))
        let enabled = editor.device?.enabled ?? false
        // Each band is a light area between its curve and 0 dB. Outlines would pile up along
        // the 0 dB line, where every band's curve sits away from its own frequency.
        let zero = plot.minY + axes.y(0)
        for (index, points) in editor.bandCurves.enumerated() where !points.isEmpty {
            let selected = editor.selection == index
            let curve = curvePath(points, plot: plot, axes: axes)
            var area = curve
            area.addLine(to: CGPoint(x: plot.maxX, y: zero))
            area.addLine(to: CGPoint(x: plot.minX, y: zero))
            area.closeSubpath()
            context.fill(area, with: .color(.accentColor.opacity(selected ? 0.22 : 0.1)))
            if selected {
                context.stroke(curve, with: .color(.accentColor.opacity(0.8)), lineWidth: 1)
            }
        }
        context.stroke(curvePath(editor.curve, plot: plot, axes: axes),
                       with: enabled ? .style(.primary) : .style(.secondary),
                       style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
    }

    /// "+12", "0", "−6" (with a real minus sign).
    private static func gainLabel(_ db: Float) -> String {
        if db == 0 { return "0" }
        return (db > 0 ? "+" : "\u{2212}") + "\(Int(abs(db)))"
    }

    private func curvePath(_ points: [Float], plot: CGRect, axes: PlotAxes) -> Path {
        Path { path in
            guard points.count > 1 else { return }
            let step = plot.width / CGFloat(points.count - 1)
            for (index, db) in points.enumerated() {
                let point = CGPoint(x: plot.minX + CGFloat(index) * step, y: plot.minY + axes.y(db))
                if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
        }
    }

    // MARK: Gestures

    private func drag(_ index: Int, band: Band, plot: CGRect, axes: PlotAxes) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
            .onChanged { value in
                if heldRange == nil {
                    heldRange = range
                    editor.selection = index
                }
                let x = value.location.x - plot.minX
                let y = value.location.y - plot.minY
                editor.gesture("Move Band") { profile in
                    guard profile.bands.indices.contains(index) else { return }
                    profile.bands[index].freq = axes.freq(x)
                    if profile.bands[index].kind.hasGain {
                        profile.bands[index].gain = (axes.gain(y) * 10).rounded() / 10
                    }
                }
            }
            .onEnded { _ in
                editor.endGesture()
                heldRange = nil
            }
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                guard let index = editor.selection, bands.indices.contains(index) else { return }
                let start = pinchStartQ ?? bands[index].q
                pinchStartQ = start
                editor.gesture("Change Q") { $0.bands[index].q = start * Float(value.magnification) }
            }
            .onEnded { _ in
                editor.endGesture()
                pinchStartQ = nil
            }
    }

    /// SwiftUI has no scroll-wheel modifier, so a local event monitor handles scrolls while the
    /// pointer is over the curve and a band is selected. It exists only while the curve is shown.
    private func installScrollMonitor() {
        guard scrollMonitor == nil else { return }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 8
            let handled = MainActor.assumeIsolated {
                guard hovering, let index = editor.selection else { return false }
                editor.scrollQ(band: index, by: delta)
                return true
            }
            return handled ? nil : event
        }
    }

    private func removeScrollMonitor() {
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        scrollMonitor = nil
    }

    @ViewBuilder
    private func accessibilityActions(_ index: Int, band: Band) -> some View {
        Button("Raise frequency") {
            editor.editBand(index, "Change Frequency") { $0.freq = Nudge.frequency($0.freq, up: true, big: true) }
        }
        Button("Lower frequency") {
            editor.editBand(index, "Change Frequency") { $0.freq = Nudge.frequency($0.freq, up: false, big: true) }
        }
        Button("Widen") { editor.editBand(index, "Change Q") { $0.q = Nudge.q($0.q, up: false) } }
        Button("Narrow") { editor.editBand(index, "Change Q") { $0.q = Nudge.q($0.q, up: true) } }
    }

}

private struct BandHandle: View {
    let index: Int
    let band: Band
    let selected: Bool

    var body: some View {
        Text("\(index + 1)")
            .font(.caption2.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(selected ? Color.white : tint)
            .frame(width: 20, height: 20)
            .background(Circle().fill(selected ? tint : Color(nsColor: .controlBackgroundColor)))
            .overlay(Circle().strokeBorder(tint, lineWidth: 1.5))
            .contentShape(Circle().inset(by: -6))
            .accessibilityElement()
            .accessibilityLabel("Band \(index + 1), \(band.kind.label)")
            .accessibilityValue(value)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var tint: Color { band.enabled ? .accentColor : .secondary }

    private var value: String {
        var parts = [Formatters.spokenFrequency(band.freq)]
        if band.kind.hasGain { parts.append(Formatters.spokenGain(band.gain)) }
        if !band.enabled { parts.append("off") }
        return parts.joined(separator: ", ")
    }
}
