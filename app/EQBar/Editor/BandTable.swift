import AppKit
import SwiftUI

/// The bands as a table. Selection is shared with the curve.
struct BandTable: View {
    let editor: EditorModel

    private struct Row: Identifiable {
        /// The band's position in the profile, which is also its number on the curve.
        let id: Int
        let band: Band
    }

    var body: some View {
        Table(rows, selection: Binding(get: { editor.selection }, set: { editor.selection = $0 })) {
            TableColumn("#") { row in
                Text("\(row.id + 1)").foregroundStyle(.secondary).monospacedDigit()
            }
            .width(22)
            TableColumn("On") { row in
                Toggle("Band \(row.id + 1) on", isOn: Binding(
                    get: { row.band.enabled },
                    set: { on in editor.editBand(row.id, on ? "Turn Band On" : "Turn Band Off") { $0.enabled = on } }
                ))
                .labelsHidden()
                .help("Turn this band on or off without deleting it")
            }
            .width(28)
            TableColumn("Type") { row in
                Picker("Band \(row.id + 1) type", selection: Binding(
                    get: { row.band.kind },
                    set: { kind in editor.editBand(row.id, "Change Type") { $0.kind = kind } }
                )) {
                    ForEach(BandKind.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .labelsHidden()
                .help("Filter type. Low and high pass have no gain.")
            }
            .width(min: 100, ideal: 115)
            TableColumn("Frequency") { row in
                BandField(value: row.band.freq, label: "Band \(row.id + 1) frequency",
                          format: Formatters.frequency, parse: ValueParser.frequency, nudge: Nudge.frequency) { value in
                    editor.editBand(row.id, "Change Frequency") { $0.freq = value }
                }
            }
            .width(min: 70, ideal: 85)
            .alignment(.numeric)
            TableColumn("Gain") { row in
                BandField(value: row.band.gain, label: "Band \(row.id + 1) gain",
                          format: Formatters.decibels, parse: ValueParser.gain, nudge: Nudge.gain) { value in
                    editor.editBand(row.id, "Change Gain") { $0.gain = value }
                }
                .disabled(!row.band.kind.hasGain)
            }
            .width(min: 64, ideal: 75)
            .alignment(.numeric)
            TableColumn("Q") { row in
                BandField(value: row.band.q, label: "Band \(row.id + 1) Q",
                          format: Formatters.q, parse: ValueParser.q, nudge: { value, up, _ in Nudge.q(value, up: up) }) { value in
                    editor.editBand(row.id, "Change Q") { $0.q = value }
                }
            }
            .width(min: 48, ideal: 55)
            .alignment(.numeric)
            TableColumn("") { row in
                Button("Delete Band \(row.id + 1)", systemImage: "minus.circle") { editor.deleteBand(row.id) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Delete band \(row.id + 1)")
            }
            .width(22)
        }
        .onDeleteCommand {
            if let selected = editor.selection { editor.deleteBand(selected) }
        }
        .overlay {
            if rows.isEmpty {
                Text("No bands. Double-click the curve or press Add Band.")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(minHeight: 150)
    }

    private var rows: [Row] {
        (editor.profile?.bands ?? []).enumerated().map { Row(id: $0.offset, band: $0.element) }
    }
}

/// A number field that takes loose input ("1.2k", "-3 dB"), commits on Return or when focus
/// leaves, and nudges with the arrow keys (Shift for bigger steps).
struct BandField: View {
    let value: Float
    let label: String
    let format: (Float) -> String
    let parse: (String) -> Float?
    let nudge: (Float, _ up: Bool, _ big: Bool) -> Float
    let commit: (Float) -> Void

    @State private var text = ""
    @State private var keyMonitor: Any?
    @FocusState private var focused: Bool

    var body: some View {
        TextField(label, text: $text)
            .labelsHidden()
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .focused($focused)
            .onSubmit(commitText)
            .onChange(of: focused) { _, isFocused in
                if isFocused {
                    installArrowKeys()
                } else {
                    removeArrowKeys()
                    commitText()
                }
            }
            .onAppear { text = format(value) }
            .onDisappear(perform: removeArrowKeys)
            .onChange(of: value) { _, newValue in text = format(newValue) }
            .accessibilityLabel(label)
    }

    /// The text editor consumes ↑ and ↓ before SwiftUI's key handlers see them, so while this
    /// field is being edited a local monitor takes them first.
    private func installArrowKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let up: Bool
            switch event.keyCode {
            case 126: up = true
            case 125: up = false
            default: return event
            }
            let big = event.modifierFlags.contains(.shift)
            MainActor.assumeIsolated { nudgeText(up: up, big: big) }
            return nil
        }
    }

    private func removeArrowKeys() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    private func nudgeText(up: Bool, big: Bool) {
        let next = nudge(parse(text) ?? value, up, big)
        commit(next)
        text = format(next)
    }

    private func commitText() {
        if let parsed = parse(text) { commit(parsed) }
        // Shows the stored value: the clamped one, or the old one if the text didn't parse.
        text = format(value)
    }
}
