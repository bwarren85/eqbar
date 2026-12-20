import Testing
@testable import EQ_Bar

struct FormattersTests {
    @Test(arguments: [
        (Float(-3.5), "\u{2212}3.5 dB"),
        (2.5, "+2.5 dB"),
        (0, "0 dB"),
        (-0.04, "0 dB"),
        (12, "+12.0 dB"),
    ])
    func decibels(value: Float, expected: String) {
        #expect(Formatters.decibels(value) == expected)
    }

    @Test(arguments: [(48_000.0, "48 kHz"), (44_100, "44.1 kHz"), (96_000, "96 kHz")])
    func sampleRate(hertz: Double, expected: String) {
        #expect(Formatters.sampleRate(hertz) == expected)
    }

    @Test func bands() {
        #expect(Formatters.bands(0) == "No bands")
        #expect(Formatters.bands(1) == "1 band")
        #expect(Formatters.bands(6) == "6 bands")
    }

    @Test func deviceDetail() {
        #expect(Formatters.deviceDetail(transport: "usb", sampleRate: 48_000) == "USB · 48 kHz")
        #expect(Formatters.deviceDetail(transport: "bluetooth", sampleRate: 0) == "Bluetooth")
    }

    @Test func transportSymbols() {
        #expect(Transport.symbol("bluetooth", deviceName: "Brad’s AirPods Pro") == "airpods.pro.gen3")
        #expect(Transport.symbol("bluetooth", deviceName: "AirPods Max") == "airpods.max")
        #expect(Transport.symbol("bluetooth", deviceName: "Sam’s AirPods") == "airpods.gen4")
        #expect(Transport.symbol("usb", deviceName: "Audioengine A2+") == "hifispeaker.fill")
        #expect(Transport.symbol("builtin", deviceName: "MacBook Air Speakers") == "laptopcomputer")
        #expect(Transport.label("something-new") == "Other")
    }

    @Test func curveRange() {
        #expect(MiniCurve.range(for: []) == 12)
        #expect(MiniCurve.range(for: [3, -11.9]) == 12)
        #expect(MiniCurve.range(for: [3, -14]) == 24)
    }
}
