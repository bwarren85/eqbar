import AppKit
import Observation

/// What the panel shows in place of the curve.
enum PanelState: Equatable {
    /// The core couldn't start, for example because eqbar-cli is running.
    case unavailable(String)
    case noDevice
    case notSetUp
    case cantEQ(String)
    case noAudioYet
    case failed(String)
    /// The curve, dimmed when EQ is off.
    case curve(enabled: Bool)
}

struct EditorRequest: Equatable {
    var uid: String?
    var serial: Int
}

/// Receives snapshots from the Rust core. `stateChanged` runs on a Rust thread, so it only
/// queues the snapshot for the main thread and returns. The main queue keeps them in order.
final class SnapshotListener: CoreListener {
    private let deliver: @Sendable (Snapshot) -> Void

    init(deliver: @escaping @Sendable (Snapshot) -> Void) {
        self.deliver = deliver
    }

    func stateChanged(snapshot: Snapshot) {
        deliver(snapshot)
    }
}

/// The app's view of the Rust core. Swift never writes profiles: every change is a Core call,
/// and the state shown comes back in snapshots.
@MainActor @Observable
final class CoreModel {
    private(set) var snapshot = Snapshot.empty
    /// The active device's profile, re-read whenever a snapshot arrives or Swift changes it.
    private(set) var activeProfile: DeviceProfile?
    /// The active profile's response, at `curvePoints` log-spaced points from 20 Hz to 20 kHz.
    private(set) var curve: [Float] = []
    private(set) var startError: String?

    /// Which device the editor should show. Changes each time the panel asks, even for the same
    /// device, so an editor that is already open still follows.
    private(set) var editorRequest = EditorRequest(uid: nil, serial: 0)

    static let curvePoints: UInt32 = 160

    @ObservationIgnored private var core: Core?
    /// The last profile Swift sent for each device. The core applies changes on its own thread,
    /// so reading back straight after a change could return the old profile.
    @ObservationIgnored private var sentProfiles: [String: DeviceProfile] = [:]

    /// Starts the Rust core. Without calling this the model stays empty, as in tests.
    func start() {
        guard core == nil else { return }
        let listener = SnapshotListener { [weak self] snapshot in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.apply(snapshot) }
            }
        }
        do {
            let core = try Core.start(listener: listener)
            self.core = core
            apply(core.snapshot())
        } catch {
            startError = Self.describe(error)
        }
    }

    func apply(_ snapshot: Snapshot) {
        self.snapshot = snapshot
        refreshActiveProfile()
    }

    var activeDevice: DeviceInfo? {
        snapshot.devices.first { $0.uid == snapshot.activeUid }
    }

    var panelState: PanelState {
        if let startError { return .unavailable(startError) }
        guard let device = activeDevice else { return .noDevice }
        if case .unsupported(let reason) = snapshot.status { return .cantEQ(reason) }
        if !device.configured { return .notSetUp }
        switch snapshot.status {
        case .noAudioYet: return .noAudioYet
        case .failed(let message): return .failed(message)
        default: return .curve(enabled: device.enabled)
        }
    }

    /// The menu bar icon is dimmed when EQ isn't shaping the current output.
    var iconDimmed: Bool {
        switch snapshot.status {
        case .running, .noAudioYet: startError != nil
        case .off, .unsupported, .failed: true
        }
    }

    // MARK: Changes, all through the core.

    func setActiveEnabled(_ enabled: Bool) {
        guard let uid = snapshot.activeUid else { return }
        setEnabled(enabled, for: uid)
    }

    func setEnabled(_ enabled: Bool, for uid: String) {
        sentProfiles[uid]?.enabled = enabled
        core?.setEnabled(uid: uid, enabled: enabled)
    }

    func device(_ uid: String) -> DeviceInfo? {
        snapshot.devices.first { $0.uid == uid }
    }

    /// The device's profile as Swift last set it, or as the core has it. Nil if not set up.
    func profile(for uid: String) -> DeviceProfile? {
        sentProfiles[uid] ?? core?.profile(uid: uid)
    }

    /// The profile's response at `points` log-spaced frequencies, at the device's sample rate.
    func response(_ profile: DeviceProfile, uid: String?, points: UInt32) -> [Float] {
        guard let core else { return [] }
        let deviceRate = uid.flatMap(device)?.sampleRate ?? 0
        return core.responseDb(profile: profile, sampleRate: deviceRate > 0 ? deviceRate : 48_000, points: points)
    }

    /// Output peaks since the last call. Polled only while the panel's clip lamp is on screen.
    func meters() -> Meters {
        core?.meters() ?? Meters(input: 0, output: 0, clipped: false)
    }

    func requestEditor(for uid: String?) {
        editorRequest = EditorRequest(uid: uid, serial: editorRequest.serial + 1)
    }

    func copyProfile(from source: String, to target: String) {
        if let profile = profile(for: source) { sentProfiles[target] = profile }
        core?.copyProfile(from: source, to: target)
        if target == snapshot.activeUid { refreshActiveProfile() }
    }

    func rename(_ uid: String, to name: String) {
        core?.renameDevice(uid: uid, name: name)
    }

    func forget(_ uid: String) {
        sentProfiles[uid] = nil
        core?.forgetDevice(uid: uid)
    }

    /// Set Up EQ…: a flat profile with EQ on, for the current device.
    func setUpActiveDevice() {
        guard let uid = snapshot.activeUid else { return }
        setProfile(.flatEnabled, for: uid)
    }

    func setProfile(_ profile: DeviceProfile, for uid: String) {
        sentProfiles[uid] = profile
        core?.setProfile(uid: uid, profile: profile)
        if uid == snapshot.activeUid {
            activeProfile = profile
            recomputeCurve()
        }
    }

    func setLimiter(_ on: Bool) {
        core?.setLimiter(on: on)
    }

    func retry() {
        core?.retry()
    }

    func systemDidWake() {
        core?.systemDidWake()
    }

    /// Drops the engine, restoring normal audio, and saves. Safe to call more than once.
    func shutdown() {
        core?.shutdown()
    }

    // MARK: Private

    private func refreshActiveProfile() {
        activeProfile = snapshot.activeUid.flatMap(profile(for:))
        recomputeCurve()
    }

    private func recomputeCurve() {
        curve = activeProfile.map { response($0, uid: snapshot.activeUid, points: Self.curvePoints) } ?? []
    }

    private static func describe(_ error: Error) -> String {
        switch error {
        case CoreError.AlreadyRunning(let message), CoreError.Failed(let message): message
        default: error.localizedDescription
        }
    }
}
