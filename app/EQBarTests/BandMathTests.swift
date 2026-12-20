import CoreGraphics
import Testing
@testable import EQ_Bar

struct BandMathTests {
    @Test(arguments: [
        ("1.2k", Float(1200)), ("2800", 2800), ("2.8 kHz", 2800), ("105 Hz", 105), ("1,5k", 1500), ("10K", 10_000),
    ])
    func parsesFrequency(text: String, expected: Float) {
        #expect(ValueParser.frequency(text) == expected)
    }

    @Test(arguments: [("-3", Float(-3)), ("\u{2212}3 dB", -3), ("+1.5db", 1.5), ("3 dB", 3), ("0", 0)])
    func parsesGain(text: String, expected: Float) {
        #expect(ValueParser.gain(text) == expected)
    }

    @Test func rejectsNonsense() {
        #expect(ValueParser.frequency("loud") == nil)
        #expect(ValueParser.gain("") == nil)
        #expect(ValueParser.q("inf") == nil)
        #expect(ValueParser.q("0.71") == 0.71)
    }

    @Test func nudges() {
        #expect(abs(Nudge.frequency(1000, up: true, big: false) - 1059.46) < 0.01)
        #expect(abs(Nudge.frequency(1000, up: false, big: true) - 793.70) < 0.01)
        #expect(Nudge.frequency(19_900, up: true, big: true) == 20_000)
        #expect(Nudge.gain(-2.0, up: true, big: false) == -1.9)
        #expect(Nudge.gain(23.5, up: true, big: true) == 24)
        #expect(Nudge.q(0.71, up: true) == 0.76)
        #expect(Nudge.q(0.1, up: false) == 0.1)
    }

    @Test func autoPreamp() {
        #expect(Preamp.auto(for: [-3, 2.3, 1]) == -2.5)
        #expect(Preamp.auto(for: [-3, -1]) == 0)
        #expect(Preamp.auto(for: []) == 0)
    }

    @Test func axesRoundTrip() {
        let axes = PlotAxes(size: CGSize(width: 600, height: 200), rangeDb: 12)
        #expect(axes.x(20) == 0)
        #expect(abs(axes.x(20_000) - 600) < 0.001)
        #expect(abs(axes.x(632.456) - 300) < 0.01)
        #expect(abs(axes.freq(axes.x(2800)) - 2800) < 0.1)
        #expect(axes.y(0) == 100)
        #expect(axes.y(12) == 0)
        #expect(abs(axes.gain(axes.y(-4.5)) + 4.5) < 0.0001)
    }

    @Test func formatsBandValues() {
        #expect(Formatters.frequency(105) == "105 Hz")
        #expect(Formatters.frequency(2800) == "2.8 kHz")
        #expect(Formatters.frequency(10_000) == "10 kHz")
        #expect(Formatters.frequency(999.7) == "1 kHz")
        #expect(Formatters.q(0.7071) == "0.71")
        #expect(Formatters.spokenGain(1.5) == "plus 1.5 decibels")
        #expect(Formatters.spokenFrequency(2800) == "2.8 kilohertz")
    }

    @Test func limitsComeFromTheCore() {
        #expect(Limits.upstream.maxBands == 16)
        #expect(Limits.upstream.clampQ(40) == 18)
    }
}
