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
