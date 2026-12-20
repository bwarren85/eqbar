import Testing
@testable import EQ_Bar

/// The model without a running core: snapshots are applied by hand.
@MainActor
struct CoreModelTests {
    private func device(configured: Bool = true, enabled: Bool = true) -> DeviceInfo {
        DeviceInfo(uid: "usb-1", name: "Audioengine A2+", transport: "usb", connected: true,
                   sampleRate: 48_000, configured: configured, enabled: enabled)
    }

    private func model(_ status: EngineStatus, device: DeviceInfo?) -> CoreModel {
        let model = CoreModel()
        model.apply(Snapshot(devices: device.map { [$0] } ?? [], activeUid: device?.uid,
                             status: status, limiter: true, notice: nil))
        return model
    }

    @Test func emptyModelHasNoDevice() {
        let model = CoreModel()
        #expect(model.panelState == .noDevice)
        #expect(model.iconDimmed)
    }

    @Test func runningShowsTheCurveUndimmed() {
        let model = model(.running, device: device())
        #expect(model.activeDevice?.name == "Audioengine A2+")
        #expect(model.panelState == .curve(enabled: true))
        #expect(!model.iconDimmed)
    }

    @Test func offShowsADimmedCurve() {
        let model = model(.off, device: device(enabled: false))
        #expect(model.panelState == .curve(enabled: false))
        #expect(model.iconDimmed)
    }

    @Test func unconfiguredDeviceIsNotSetUp() {
        #expect(model(.off, device: device(configured: false, enabled: false)).panelState == .notSetUp)
    }

    @Test func alternateStates() {
        #expect(model(.unsupported(reason: "Encoded audio"), device: device()).panelState == .cantEQ("Encoded audio"))
        #expect(model(.noAudioYet, device: device()).panelState == .noAudioYet)
        #expect(model(.failed(message: "Boom"), device: device()).panelState == .failed("Boom"))
    }

    @Test func dimmedWhenNotShaping() {
        #expect(model(.unsupported(reason: "x"), device: device()).iconDimmed)
        #expect(model(.failed(message: "x"), device: device()).iconDimmed)
        #expect(!model(.noAudioYet, device: device()).iconDimmed)
    }

    @Test func activeDeviceFollowsActiveUid() {
        let other = DeviceInfo(uid: "bt-1", name: "AirPods", transport: "bluetooth", connected: true,
                               sampleRate: 48_000, configured: false, enabled: false)
        let model = CoreModel()
        model.apply(Snapshot(devices: [device(), other], activeUid: "bt-1", status: .off, limiter: false, notice: nil))
        #expect(model.activeDevice?.name == "AirPods")
        model.apply(Snapshot(devices: [device(), other], activeUid: "usb-1", status: .running, limiter: false, notice: nil))
        #expect(model.activeDevice?.name == "Audioengine A2+")
    }
}
