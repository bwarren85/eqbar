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

    static let curvePoints: UInt32 = 160

    @ObservationIgnored private var core: Core?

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
        core?.setEnabled(uid: uid, enabled: enabled)
    }

    /// Set Up EQ…: a flat profile with EQ on, for the current device.
    func setUpActiveDevice() {
        guard let uid = snapshot.activeUid else { return }
        setProfile(.flatEnabled, for: uid)
    }

    func setProfile(_ profile: DeviceProfile, for uid: String) {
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
        activeProfile = snapshot.activeUid.flatMap { core?.profile(uid: $0) }
        recomputeCurve()
    }

    private func recomputeCurve() {
        guard let core, let profile = activeProfile else {
            curve = []
            return
        }
        let deviceRate = activeDevice?.sampleRate ?? 0
        let rate = deviceRate > 0 ? deviceRate : 48_000
        curve = core.responseDb(profile: profile, sampleRate: rate, points: Self.curvePoints)
    }

    private static func describe(_ error: Error) -> String {
        switch error {
        case CoreError.AlreadyRunning(let message), CoreError.Failed(let message): message
        default: error.localizedDescription
        }
    }
}
