import SwiftUI

/// The panel's read-only response curve: `points` dB values, log-spaced from 20 Hz to 20 kHz.
struct MiniCurve: View {
    let points: [Float]
    let enabled: Bool

    private static let labels: [(Double, String)] = [(20, "20"), (100, "100"), (1000, "1k"), (10_000, "10k"), (20_000, "20k")]
    private static let labelHeight: CGFloat = 14

    var body: some View {
        Canvas { context, size in
            let plot = CGRect(x: 0, y: 0, width: size.width, height: size.height - Self.labelHeight)
            let range = Self.range(for: points)
            let y = { (db: Float) in plot.midY - CGFloat(db / range) * plot.height / 2 }

            for (freq, _) in Self.labels.dropFirst().dropLast() {
                let x = Self.x(freq, in: plot)
                context.stroke(Self.line(from: CGPoint(x: x, y: 0), to: CGPoint(x: x, y: plot.maxY)),
                               with: .style(.quaternary), lineWidth: 0.5)
            }
            context.stroke(Self.line(from: CGPoint(x: 0, y: plot.midY), to: CGPoint(x: plot.maxX, y: plot.midY)),
                           with: .style(.tertiary), lineWidth: 0.5)

            if points.count > 1 {
                let step = plot.width / CGFloat(points.count - 1)
                let curve = Path { path in
                    for (index, db) in points.enumerated() {
                        let point = CGPoint(x: CGFloat(index) * step, y: y(db))
                        if index == 0 {
                            path.move(to: point)
                        } else {
                            path.addLine(to: point)
                        }
                    }
                }
                context.stroke(curve, with: enabled ? .style(.tint) : .style(.tertiary),
                               style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))
            }

            for (freq, label) in Self.labels {
                let x = min(max(Self.x(freq, in: plot), 8), plot.maxX - 8)
                context.draw(Text(label).font(.caption2).foregroundStyle(.secondary),
                             at: CGPoint(x: x, y: size.height - Self.labelHeight / 2))
            }
        }
        .accessibilityElement()
        .accessibilityLabel("EQ curve")
        .accessibilityValue(enabled ? "On" : "Off")
    }

    private static func line(from start: CGPoint, to end: CGPoint) -> Path {
        Path { path in
            path.move(to: start)
            path.addLine(to: end)
        }
    }

    private static func x(_ freq: Double, in plot: CGRect) -> CGFloat {
        plot.minX + CGFloat(log10(freq / 20) / 3) * plot.width
    }

    /// ±12 dB, widening to ±24 dB when the curve goes past 12.
    static func range(for points: [Float]) -> Float {
        (points.map(abs).max() ?? 0) > 12 ? 24 : 12
    }
}
