import AppKit
import Darwin
import SwiftUI
import UniformTypeIdentifiers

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
        .onChange(of: core.snapshot.activeUid) { old, new in editor.followOutput(from: old, to: new) }
        .onChange(of: core.snapshot) { editor.sync() }
        .onDisappear {
            // The window is closed: hand the memory it freed back to the system now rather
            // than whenever the allocator gets round to it.
            malloc_zone_pressure_relief(nil, 0)
        }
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
                        if let note = editor.importNote {
                            Label(note, systemImage: "info.circle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 16)
                                .padding(.bottom, 8)
                        }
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
                    .controlSize(.small)
                    .help(device.enabled ? "Turn EQ off for this device" : "Turn EQ on for this device")
                }
                // A switch is its own control: no glass bubble behind it.
                .sharedBackgroundVisibility(.hidden)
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
    @State private var choosingFile = false
    @State private var importError: String?
    /// The text being saved, taken when Save to File… is chosen.
    @State private var exportText: String?
    @State private var exportError: String?

    var body: some View {
        HStack(spacing: 12) {
            Button("Add Band", systemImage: "plus") { editor.addBand() }
                .disabled(!editor.canAddBand)
                .help(editor.canAddBand ? "Add a peak band at 1 kHz" : "16 bands is the most")
            Menu("Import AutoEq") {
                Button("From File…") { choosingFile = true }
                Button("Paste from Clipboard", action: importClipboard)
            }
            .fixedSize()
            .help("Replace the bands and preamp with an AutoEq ParametricEQ.txt profile")
            Menu("Export AutoEq") {
                Button("Save to File…") { exportText = editor.autoEqText }
                Button("Copy to Clipboard", action: exportClipboard)
            }
            .fixedSize()
            .disabled(editor.profile == nil)
            .help("Save the bands and preamp as an AutoEq ParametricEQ.txt profile")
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
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.plainText]) { result in
            switch result {
            case .success(let url): importFile(url)
            case .failure(let error): importError = error.localizedDescription
            }
        }
        .fileExporter(
            isPresented: Binding(get: { exportText != nil }, set: { if !$0 { exportText = nil } }),
            item: exportText,
            contentTypes: [.plainText],
            defaultFilename: "\(editor.device?.name ?? "EQ Bar") ParametricEQ"
        ) { result in
            if case .failure(let error) = result { exportError = error.localizedDescription }
        } onCancellation: {}
        .alert("Couldn’t Import", isPresented: showingError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
        .alert("Couldn’t Export", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(exportError ?? "")
        }
    }

    private var showingError: Binding<Bool> {
        Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })
    }

    private func importClipboard() {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else {
            importError = "The clipboard has no text. Copy the contents of a ParametricEQ.txt file first."
            return
        }
        importError = editor.importAutoEq(text)
    }

    private func exportClipboard() {
        guard let text = editor.autoEqText else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Reads the file once; nothing about it is kept.
    private func importFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= 1_000_000, let data = try? Data(contentsOf: url) else {
            importError = "“\(url.lastPathComponent)” couldn’t be read, or is too large to be an AutoEq profile."
            return
        }
        importError = editor.importAutoEq(String(decoding: data, as: UTF8.self))
    }
}
