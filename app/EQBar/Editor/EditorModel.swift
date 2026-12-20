import Foundation
import Observation

/// The editor window's state: which device it shows, a working copy of that device's profile,
/// the selected band, and the curves. Every change goes straight to the core (live apply; Rust
/// debounces the save) and is undoable through the window's UndoManager.
@MainActor @Observable
final class EditorModel {
    let core: CoreModel
    private(set) var uid: String?
    /// The working copy. Nil when the device isn't set up.
    private(set) var profile: DeviceProfile?
    var selection: Int?
    private(set) var curve: [Float] = []
    /// One curve per band, empty for a band that is off.
    private(set) var bandCurves: [[Float]] = []
    /// After an import that left filters out, says so until the next change.
    private(set) var importNote: String?

    @ObservationIgnored weak var undoManager: UndoManager?
    /// The profile before the gesture in progress (a drag, scroll or pinch), which becomes one
    /// undo step when the gesture ends.
    @ObservationIgnored private var gestureStart: DeviceProfile?
    @ObservationIgnored private var gestureName = ""
    @ObservationIgnored private var scrollEnd: Task<Void, Never>?

    static let curvePoints: UInt32 = 240
    private let limits = Limits.upstream

    init(core: CoreModel) {
        self.core = core
    }

    var device: DeviceInfo? { uid.flatMap(core.device) }
    var isGesturing: Bool { gestureStart != nil }
    var canAddBand: Bool { (profile?.bands.count ?? 0) < Int(limits.maxBands) }

    func select(_ uid: String?) {
        endGesture()
        self.uid = uid
        selection = nil
        reload()
    }

    /// Follows the core: picks up a profile that appeared (Set Up EQ…) or went away (Forget
    /// Device), and moves to the active device if this one disappeared.
    func sync() {
        guard let uid, !isGesturing else { return }
        guard let device = core.device(uid) else {
            select(core.snapshot.activeUid)
            return
        }
        if device.configured != (profile != nil) { reload() }
    }

    /// The output changed. If the editor was showing the old output, it moves to the new one,
    /// so it never looks like the curve is playing when it isn't. A device picked in the sidebar
    /// stays put, and so does a drag in progress.
    func followOutput(from old: String?, to new: String?) {
        guard let new, uid == old, !isGesturing else { return }
        select(new)
    }

    // MARK: Edits

    /// One undoable change. `name` is what the Edit menu shows after "Undo".
    func edit(_ name: String, _ change: (inout DeviceProfile) -> Void) {
        endGesture()
        importNote = nil
        guard let before = profile else { return }
        var after = before
        change(&after)
        after = clamped(after)
        guard after != before else { return }
        apply(after)
        registerUndo(name, restoring: before, replacing: after)
    }

    func editBand(_ index: Int, _ name: String, _ change: (inout Band) -> Void) {
        edit(name) { profile in
            guard profile.bands.indices.contains(index) else { return }
            change(&profile.bands[index])
        }
    }

    func addBand(freq: Float = 1000, gain: Float = 0) {
        guard canAddBand else { return }
        edit("Add Band") { $0.bands.append(Band(kind: .peak, freq: freq, gain: gain, q: 1, enabled: true)) }
        selection = (profile?.bands.count ?? 1) - 1
    }

    func deleteBand(_ index: Int) {
        edit("Delete Band") { profile in
            guard profile.bands.indices.contains(index) else { return }
            profile.bands.remove(at: index)
        }
        guard let selected = selection else { return }
        if selected == index {
            selection = nil
        } else if selected > index {
            selection = selected - 1
        }
    }

    /// Replaces the bands and preamp with an AutoEq profile, as one undo step. EQ on/off is left
    /// alone. Returns the parser's message if the text isn't an AutoEq profile.
    func importAutoEq(_ text: String) -> String? {
        let imported: ImportedProfile
        do {
            imported = try parseAutoeq(text: text)
        } catch ImportError.Invalid(let message) {
            return message
        } catch {
            return error.localizedDescription
        }
        edit("Import AutoEq") {
            $0.bands = imported.profile.bands
            $0.preampDb = imported.profile.preampDb
        }
        selection = nil
        if imported.skipped > 0 {
            let filters = imported.skipped == 1 ? "1 filter" : "\(imported.skipped) filters"
            importNote = "\(filters) left out: a type EQ Bar doesn’t have, or more than 16 bands."
        }
        return nil
    }

    /// The working copy as an AutoEq ParametricEQ.txt, for Export AutoEq. Nil when the device
    /// isn't set up.
    var autoEqText: String? {
        guard let profile else { return nil }
        return exportAutoeq(profile: profile, deviceName: device?.name ?? "")
    }

    func autoPreamp() {
        guard let profile else { return }
        let response = core.response(profile, uid: uid, points: 1024)
        edit("Auto Preamp") { $0.preampDb = Preamp.auto(for: response) }
    }

    /// Set Up EQ… from the editor: a flat profile with EQ on.
    func setUp() {
        guard let uid else { return }
        core.setProfile(.flatEnabled, for: uid)
        reload()
    }

    // MARK: Gestures: live changes, one undo step each.

    func gesture(_ name: String, _ change: (inout DeviceProfile) -> Void) {
        importNote = nil
        guard var next = profile else { return }
        if gestureStart == nil { gestureStart = profile }
        change(&next)
        next = clamped(next)
        if next != profile { apply(next) }
        gestureName = name
    }

    /// Closes the gesture in progress, if any, as one undo step.
    func endGesture() {
        scrollEnd?.cancel()
        scrollEnd = nil
        defer { gestureStart = nil }
        guard let before = gestureStart, let after = profile, before != after else { return }
        registerUndo(gestureName, restoring: before, replacing: after)
    }

    /// Scroll-wheel Q changes have no end event, so the undo step closes after a short pause.
    func scrollQ(band index: Int, by delta: CGFloat) {
        gesture("Change Q") { profile in
            guard profile.bands.indices.contains(index) else { return }
            profile.bands[index].q *= Float(exp(delta * 0.02))
        }
        scrollEnd?.cancel()
        scrollEnd = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.endGesture()
        }
    }

    // MARK: Private

    private func reload() {
        profile = uid.flatMap(core.profile(for:))
        if let selected = selection, !(profile?.bands.indices.contains(selected) ?? false) {
            selection = nil
        }
        recompute()
    }

    /// Sends the profile to the core. The EQ switch owns `enabled`, so the latest value the core
    /// was given wins over the working copy's.
    private func apply(_ next: DeviceProfile) {
        guard let uid else { return }
        var next = next
        next.enabled = core.profile(for: uid)?.enabled ?? next.enabled
        profile = next
        core.setProfile(next, for: uid)
        recompute()
    }

    private func registerUndo(_ name: String, restoring before: DeviceProfile, replacing after: DeviceProfile) {
        guard let undoManager, let uid else { return }
        undoManager.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                model.restore(before, replacing: after, uid: uid, name: name)
            }
        }
        undoManager.setActionName(name)
    }

    /// Undo and redo: shows the device being changed, puts the profile back, and registers the
    /// opposite step.
    private func restore(_ target: DeviceProfile, replacing current: DeviceProfile, uid: String, name: String) {
        if uid != self.uid { select(uid) }
        apply(target)
        if let selected = selection, selected >= target.bands.count { selection = nil }
        registerUndo(name, restoring: current, replacing: target)
    }

    private func clamped(_ profile: DeviceProfile) -> DeviceProfile {
        var profile = profile
        profile.preampDb = limits.clampGain(profile.preampDb)
        profile.bands = profile.bands.prefix(Int(limits.maxBands)).map { band in
            var band = band
            band.freq = limits.clampFreq(band.freq)
            band.gain = limits.clampGain(band.gain)
            band.q = limits.clampQ(band.q)
            return band
        }
        return profile
    }

    private func recompute() {
        guard let profile else {
            curve = []
            bandCurves = []
            return
        }
        curve = core.response(profile, uid: uid, points: Self.curvePoints)
        bandCurves = profile.bands.map { band in
            band.enabled ? core.response(DeviceProfile(enabled: true, preampDb: 0, bands: [band]), uid: uid, points: Self.curvePoints) : []
        }
    }
}
