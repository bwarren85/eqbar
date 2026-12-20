import Foundation

extension Limits {
    /// Upstream's ranges, from the Rust core.
    static let upstream = limits()

    func clampFreq(_ value: Float) -> Float { min(max(value, minFreq), maxFreq) }
    func clampGain(_ value: Float) -> Float { min(max(value, -maxGainDb), maxGainDb) }
    func clampQ(_ value: Float) -> Float { min(max(value, minQ), maxQ) }
}

extension BandKind {
    static let allCases: [BandKind] = [.peak, .lowShelf, .highShelf, .lowPass, .highPass]

    var label: String {
        switch self {
        case .peak: "Peak"
        case .lowShelf: "Low shelf"
        case .highShelf: "High shelf"
        case .lowPass: "Low pass"
        case .highPass: "High pass"
        }
    }

    /// Pass filters have no gain.
    var hasGain: Bool {
        switch self {
        case .lowPass, .highPass: false
        case .peak, .lowShelf, .highShelf: true
        }
    }
}

/// Reads what people type into the band fields: "1.2k", "2800", "2.8 kHz", "-3", "−3 dB",
/// "+1.5db", "0.7". Returns nil for anything else. Values are not clamped here.
enum ValueParser {
    static func frequency(_ text: String) -> Float? {
        var body = normalized(text)
        var scale: Float = 1
        for suffix in ["khz", "k"] where body.hasSuffix(suffix) {
            body.removeLast(suffix.count)
            scale = 1000
            break
        }
        if scale == 1, body.hasSuffix("hz") { body.removeLast(2) }
        return number(body).map { $0 * scale }
    }

    static func gain(_ text: String) -> Float? {
        var body = normalized(text)
        if body.hasSuffix("db") { body.removeLast(2) }
        return number(body)
    }

    static func q(_ text: String) -> Float? {
        var body = normalized(text)
        if body.hasPrefix("q") { body.removeFirst() }
        return number(body)
    }

    private static func normalized(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: "\u{2212}", with: "-")
            .replacingOccurrences(of: ",", with: ".")
            .filter { !$0.isWhitespace }
    }

    private static func number(_ text: String) -> Float? {
        guard let value = Float(text), value.isFinite else { return nil }
        return value
    }
}

/// Arrow-key steps for the band fields (docs/PLAN.md §3), clamped to upstream's ranges.
enum Nudge {
    static func frequency(_ value: Float, up: Bool, big: Bool) -> Float {
        let octaves: Float = big ? 1 / 3 : 1 / 12
        return Limits.upstream.clampFreq(value * pow(2, up ? octaves : -octaves))
    }

    static func gain(_ value: Float, up: Bool, big: Bool) -> Float {
        let step: Float = big ? 1 : 0.1
        return Limits.upstream.clampGain(((value + (up ? step : -step)) * 10).rounded() / 10)
    }

    static func q(_ value: Float, up: Bool) -> Float {
        Limits.upstream.clampQ(((value + (up ? 0.05 : -0.05)) * 100).rounded() / 100)
    }
}

enum Preamp {
    /// Auto: the negative of the curve's highest positive peak, rounded to 0.5 dB, so boosts
    /// can't push the signal over full scale. 0 when nothing is boosted.
    static func auto(for response: [Float]) -> Float {
        let peak = response.max() ?? 0
        guard peak > 0 else { return 0 }
        return -((peak * 2).rounded() / 2)
    }
}

/// Maps between frequency/gain and a plot's points. Frequency is on a log scale from 20 Hz to
/// 20 kHz; gain is linear around a centred 0 dB.
struct PlotAxes {
    var size: CGSize
    var rangeDb: Float

    private static let logMin = log10(20.0)
    private static let decades = 3.0

    func x(_ freq: Float) -> CGFloat {
        CGFloat((log10(Double(freq)) - Self.logMin) / Self.decades) * size.width
    }

    func freq(_ x: CGFloat) -> Float {
        Float(pow(10, Self.logMin + Double(x / max(size.width, 1)) * Self.decades))
    }

    func y(_ db: Float) -> CGFloat {
        size.height / 2 - CGFloat(db / rangeDb) * size.height / 2
    }

    func gain(_ y: CGFloat) -> Float {
        Float((size.height / 2 - y) / max(size.height / 2, 1)) * rangeDb
    }

    /// ±12 dB, widening to ±24 dB when anything goes past 12.
    static func range(for values: [Float]) -> Float {
        (values.map(abs).max() ?? 0) > 12 ? 24 : 12
    }
}

extension Formatters {
    /// "105 Hz", "2.8 kHz", "10 kHz".
    static func frequency(_ hertz: Float) -> String {
        if hertz < 999.5 { return "\(Int(hertz.rounded())) Hz" }
        let khz = (hertz / 100).rounded() / 10
        return String(format: khz == khz.rounded() ? "%.0f kHz" : "%.1f kHz", khz)
    }

    /// "0.71".
    static func q(_ value: Float) -> String {
        String(format: "%.2f", value)
    }

    /// For VoiceOver: "2.8 kilohertz", "plus 1.5 decibels".
    static func spokenFrequency(_ hertz: Float) -> String {
        hertz < 1000 ? "\(Int(hertz.rounded())) hertz" : String(format: "%g kilohertz", (hertz / 100).rounded() / 10)
    }

    static func spokenGain(_ db: Float) -> String {
        let rounded = (db * 10).rounded() / 10
        if rounded == 0 { return "0 decibels" }
        return (rounded < 0 ? "minus " : "plus ") + String(format: "%g decibels", abs(rounded))
    }
}
