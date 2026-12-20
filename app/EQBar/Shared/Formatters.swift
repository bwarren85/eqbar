import Foundation

enum Formatters {
    /// "−3.0 dB", "+2.5 dB", "0 dB": a true minus sign, and a plus on boosts.
    static func decibels(_ value: Float) -> String {
        let rounded = (value * 10).rounded() / 10
        if rounded == 0 { return "0 dB" }
        let magnitude = String(format: "%.1f", abs(rounded))
        return (rounded < 0 ? "\u{2212}" : "+") + magnitude + " dB"
    }

    /// "48 kHz", "44.1 kHz", "96 kHz".
    static func sampleRate(_ hertz: Double) -> String {
        let khz = hertz / 1000
        let text = khz.rounded() == khz ? String(format: "%.0f", khz) : String(format: "%.1f", khz)
        return text + " kHz"
    }

    /// "1 band", "5 bands", "No bands".
    static func bands(_ count: Int) -> String {
        switch count {
        case 0: "No bands"
        case 1: "1 band"
        default: "\(count) bands"
        }
    }

    /// The device header's second line: "USB · 48 kHz", or just the transport while the rate
    /// is unknown.
    static func deviceDetail(transport: String, sampleRate: Double) -> String {
        let label = Transport.label(transport)
        return sampleRate > 0 ? "\(label) · \(Self.sampleRate(sampleRate))" : label
    }
}
