import Foundation
import Testing
@testable import EQ_Bar

/// The editor model over a CoreModel without a running core: profiles live in its cache.
@MainActor
struct EditorModelTests {
    let core = CoreModel()
    let undo = UndoManager()
    let editor: EditorModel

    init() {
        let device = DeviceInfo(uid: "a2", name: "A2+", transport: "usb", connected: true,
                                sampleRate: 48_000, configured: true, enabled: true)
        core.apply(Snapshot(devices: [device], activeUid: "a2", status: .running, limiter: true, notice: nil))
        core.setProfile(.flatEnabled, for: "a2")
        undo.groupsByEvent = false
        editor = EditorModel(core: core)
        editor.undoManager = undo
        editor.select("a2")
    }

    private func step(_ change: () -> Void) {
        undo.beginUndoGrouping()
        change()
        undo.endUndoGrouping()
    }

    @Test func editsGoToTheCoreAndUndo() {
        step { editor.addBand(freq: 105, gain: -2) }
        step { editor.editBand(0, "Change Gain") { $0.gain = 3 } }
        #expect(core.profile(for: "a2")?.bands.first?.gain == 3)
        #expect(undo.undoActionName == "Change Gain")

        undo.undo()
        #expect(editor.profile?.bands.first?.gain == -2)
        #expect(core.profile(for: "a2")?.bands.first?.gain == -2)
        undo.undo()
        #expect(editor.profile?.bands.isEmpty == true)
        undo.redo()
        #expect(editor.profile?.bands.count == 1)
    }

    @Test func aGestureIsOneUndoStep() {
        step { editor.addBand() }
        step {
            for gain in stride(from: Float(0), through: 6, by: 0.5) {
                editor.gesture("Move Band") { $0.bands[0].gain = gain }
            }
            editor.endGesture()
        }
        #expect(editor.profile?.bands[0].gain == 6)
        undo.undo()
        #expect(editor.profile?.bands[0].gain == 0)
    }

    @Test func valuesAreClamped() {
        step { editor.addBand() }
        step { editor.editBand(0, "Change Gain") { $0.gain = 99; $0.q = 0 } }
        #expect(editor.profile?.bands[0].gain == 24)
        #expect(editor.profile?.bands[0].q == Limits.upstream.minQ)
    }

    @Test func noMoreThanSixteenBands() {
        for _ in 0..<20 { step { editor.addBand() } }
        #expect(editor.profile?.bands.count == 16)
        #expect(!editor.canAddBand)
    }

    @Test func deletingKeepsTheSelectionOnTheSameBand() {
        for freq in [100, 1000, 5000] as [Float] { step { editor.addBand(freq: freq) } }
        editor.selection = 2
        step { editor.deleteBand(0) }
        #expect(editor.selection == 1)
        #expect(editor.profile?.bands[1].freq == 5000)
    }

    @Test func theSwitchOwnsEnabled() {
        core.setEnabled(false, for: "a2")
        step { editor.addBand() }
        #expect(core.profile(for: "a2")?.enabled == false)
    }
}

@MainActor
struct ImportTests {
    let core = CoreModel()
    let undo = UndoManager()
    let editor: EditorModel

    init() {
        let device = DeviceInfo(uid: "hp", name: "Headphones", transport: "usb", connected: true,
                                sampleRate: 48_000, configured: true, enabled: false)
        core.apply(Snapshot(devices: [device], activeUid: "hp", status: .off, limiter: true, notice: nil))
        core.setProfile(DeviceProfile(enabled: false, preampDb: 0, bands: []), for: "hp")
        undo.groupsByEvent = false
        editor = EditorModel(core: core)
        editor.undoManager = undo
        editor.select("hp")
    }

    private let text = """
        Preamp: -6.1 dB
        Filter 1: ON LSC Fc 105 Hz Gain 4.5 dB Q 0.70
        Filter 2: ON PK Fc 2800 Hz Gain -2.0 dB Q 1.40
        Filter 3: ON BP Fc 1000 Hz Gain 1.0 dB Q 1.00
        """

    @Test func importReplacesBandsAndPreampAsOneStep() {
        undo.beginUndoGrouping()
        #expect(editor.importAutoEq(text) == nil)
        undo.endUndoGrouping()
        #expect(editor.profile?.preampDb == -6.1)
        #expect(editor.profile?.bands.map(\.freq) == [105, 2800])
        #expect(editor.profile?.enabled == false, "an import never turns EQ on")
        #expect(editor.importNote?.hasPrefix("1 filter left out") == true)
        #expect(undo.undoActionName == "Import AutoEq")

        undo.undo()
        #expect(editor.profile?.bands.isEmpty == true)
        #expect(editor.profile?.preampDb == 0)
    }

    @Test func exportCarriesEditsAndReadsBack() throws {
        undo.beginUndoGrouping()
        _ = editor.importAutoEq(text)
        editor.edit("Change Gain") { $0.bands[1].gain = -3.5 }
        undo.endUndoGrouping()
        let exported = try #require(editor.autoEqText)
        #expect(exported.hasPrefix("# EQ Bar: Headphones\nPreamp: -6.1 dB\n"))
        #expect(exported.contains("Filter 2: ON PK Fc 2800 Hz Gain -3.5 dB Q 1.40"))
        let again = try parseAutoeq(text: exported)
        #expect(again.profile.bands == editor.profile?.bands)
        #expect(again.skipped == 0)
    }

    @Test func nonsenseIsRefusedAndChangesNothing() {
        #expect(editor.importAutoEq("not a profile") != nil)
        #expect(editor.profile?.bands.isEmpty == true)
        #expect(!undo.canUndo)
    }

    @Test func theNoteGoesAwayOnTheNextEdit() {
        // Every undo registration needs an open group: with groupsByEvent off, UndoManager
        // raises an exception otherwise, which wedges the main queue for every later test.
        undo.beginUndoGrouping()
        _ = editor.importAutoEq(text)
        editor.editBand(0, "Change Gain") { $0.gain = 1 }
        undo.endUndoGrouping()
        #expect(editor.importNote == nil)
    }
}

struct ClipLampTests {
    let now = Date(timeIntervalSinceReferenceDate: 1000)

    @Test func states() {
        #expect(ClipLamp.state(lastClip: nil, lastSignal: nil, now: now) == .quiet)
        #expect(ClipLamp.state(lastClip: nil, lastSignal: now, now: now) == .signal)
        #expect(ClipLamp.state(lastClip: now, lastSignal: now, now: now) == .clipped)
    }

    @Test func aClipHoldsForTwoSeconds() {
        #expect(ClipLamp.state(lastClip: now.addingTimeInterval(-1.9), lastSignal: nil, now: now) == .clipped)
        #expect(ClipLamp.state(lastClip: now.addingTimeInterval(-2.1), lastSignal: nil, now: now) == .quiet)
    }

    /// Bursty reads (signal, nothing, nothing) stay green.
    @Test func signalBridgesEmptyReads() {
        let lastSignal = now.addingTimeInterval(-0.5)
        #expect(ClipLamp.state(lastClip: nil, lastSignal: lastSignal, now: now) == .signal)
        #expect(ClipLamp.state(lastClip: nil, lastSignal: now.addingTimeInterval(-0.8), now: now) == .quiet)
    }
}

@MainActor
struct FollowOutputTests {
    let core = CoreModel()
    let editor: EditorModel

    init() {
        editor = EditorModel(core: core)
        core.apply(snapshot(active: "a2"))
        core.setProfile(.flatEnabled, for: "a2")
        editor.select("a2")
    }

    private func snapshot(active: String) -> Snapshot {
        let devices = ["a2", "mac", "hdmi"].map {
            DeviceInfo(uid: $0, name: $0, transport: "usb", connected: true, sampleRate: 48_000,
                       configured: $0 == "a2", enabled: $0 == "a2")
        }
        return Snapshot(devices: devices, activeUid: active, status: .off, limiter: true, notice: nil)
    }

    @Test func movesWithTheOutput() {
        editor.followOutput(from: "a2", to: "mac")
        #expect(editor.uid == "mac")
        #expect(editor.profile == nil, "the new output isn't set up")
    }

    @Test func aDevicePickedInTheSidebarStays() {
        editor.select("hdmi")
        editor.followOutput(from: "a2", to: "mac")
        #expect(editor.uid == "hdmi")
    }
}
