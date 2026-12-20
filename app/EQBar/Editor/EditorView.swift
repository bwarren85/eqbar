import SwiftUI

/// The Edit Bands window (docs/PLAN.md §3): devices on the left, the selected device's curve,
/// bands and preamp on the right.
struct EditorView: View {
    let core: CoreModel
    /// Made once per window and released when the window closes.
    @State private var editor: EditorModel
    @Environment(\.undoManager) private var undoManager

    init(core: CoreModel) {
        self.core = core
        _editor = State(initialValue: EditorModel(core: core))
    }

    var body: some View {
        NavigationSplitView {
            DeviceSidebar(core: core, selection: Binding(get: { editor.uid }, set: { editor.select($0) }))
                .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 280)
        } detail: {
            DeviceDetail(editor: editor)
        }
        .frame(minWidth: 760, minHeight: 540)
        .onAppear {
            editor.undoManager = undoManager
            editor.select(core.editorRequest.uid ?? core.snapshot.activeUid)
        }
        .onChange(of: undoManager) { _, manager in editor.undoManager = manager }
        .onChange(of: core.editorRequest) { _, request in
            editor.select(request.uid ?? core.snapshot.activeUid)
        }
        .onChange(of: core.snapshot) { editor.sync() }
    }
}

private struct DeviceDetail: View {
    let editor: EditorModel

    var body: some View {
        Group {
            if let device = editor.device {
                if editor.profile != nil {
                    VStack(spacing: 0) {
                        CurveEditor(editor: editor)
                            .frame(minHeight: 220)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                        Divider()
                        BandTable(editor: editor)
                        Divider()
                        EditorFooter(editor: editor)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                    }
                } else {
                    ContentUnavailableView {
                        Label("No EQ for this device yet", systemImage: "slider.vertical.3")
                    } description: {
                        Text("Set up EQ to start with a flat curve for \(device.name).")
                    } actions: {
                        Button("Set Up EQ…") { editor.setUp() }
                    }
                }
            } else {
                ContentUnavailableView("No Device Selected", systemImage: "hifispeaker",
                                       description: Text("Choose an output device in the sidebar."))
            }
        }
        .navigationTitle(editor.device?.name ?? "Edit Bands")
        .navigationSubtitle(subtitle)
        .toolbar {
            if let device = editor.device, device.configured {
                ToolbarItem(placement: .primaryAction) {
                    Toggle("EQ", isOn: Binding(
                        get: { device.enabled },
                        set: { editor.core.setEnabled($0, for: device.uid) }
                    ))
                    .toggleStyle(.switch)
                    .help(device.enabled ? "Turn EQ off for this device" : "Turn EQ on for this device")
                }
            }
        }
    }

    private var subtitle: String {
        guard let device = editor.device else { return "" }
        let state: String
        if device.uid == editor.core.snapshot.activeUid {
            state = "active"
        } else if device.connected {
            state = "connected"
        } else {
            state = "disconnected"
        }
        return "\(Formatters.deviceDetail(transport: device.transport, sampleRate: device.sampleRate)) · \(state)"
    }
}

private struct EditorFooter: View {
    let editor: EditorModel

    var body: some View {
        HStack(spacing: 12) {
            Button("Add Band", systemImage: "plus") { editor.addBand() }
                .disabled(!editor.canAddBand)
                .help(editor.canAddBand ? "Add a peak band at 1 kHz" : "16 bands is the most")
            Spacer()
            Text("Preamp")
                .foregroundStyle(.secondary)
            BandField(
                value: editor.profile?.preampDb ?? 0,
                label: "Preamp",
                format: Formatters.decibels,
                parse: ValueParser.gain,
                nudge: Nudge.gain
            ) { value in editor.edit("Change Preamp") { $0.preampDb = value } }
            .frame(width: 80)
            .textFieldStyle(.roundedBorder)
            Button("Auto") { editor.autoPreamp() }
                .help("Lower the preamp by the curve’s highest boost, so it can’t clip")
        }
    }
}
