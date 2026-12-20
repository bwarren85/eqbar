import AppKit
import SwiftUI

/// The menu bar panel (docs/PLAN.md §3). View only: the switch, Limiter, Open at login and
/// Quit are the only things that change state from here.
struct PanelView: View {
    let model: CoreModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DeviceHeader(model: model)
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 10)

            if let notice = model.snapshot.notice {
                Label(notice, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .symbolRenderingMode(.multicolor)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 8)
            }

            Divider().padding(.horizontal, 14)

            StateBlock(model: model, openEditor: openEditor)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

            Divider().padding(.horizontal, 14)

            MenuRows(model: model, openEditor: openEditor)
                .padding(.horizontal, 6)
                .padding(.vertical, 5)
        }
        .frame(width: 340)
    }

    /// Opens the editor in front and closes the panel. All three steps are needed: without
    /// dismiss() the panel stays open behind the window (Phase 2 spike).
    private func openEditor() {
        model.requestEditor(for: model.snapshot.activeUid)
        openWindow(id: "editor")
        NSApp.activate()
        dismiss()
    }
}

// MARK: - Header

private struct DeviceHeader: View {
    let model: CoreModel

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(eqActive ? .white : .primary)
                .frame(width: 28, height: 28)
                .background(Circle().fill(eqActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary)))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(model.activeDevice?.name ?? "No Output Device")
                    .font(.headline)
                    .lineLimit(1)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Toggle("EQ", isOn: Binding(
                get: { model.activeDevice?.enabled ?? false },
                set: { model.setActiveEnabled($0) }
            ))
            .toggleStyle(.switch)
            .labelsHidden()
            .disabled(!switchEnabled)
            .help(model.activeDevice?.enabled == true ? "Turn EQ off for this device" : "Turn EQ on for this device")
            .accessibilityLabel("EQ for \(model.activeDevice?.name ?? "this device")")
        }
    }

    private var eqActive: Bool { !model.iconDimmed }

    private var symbol: String {
        guard let device = model.activeDevice else { return "speaker.slash" }
        return Transport.symbol(device.transport, deviceName: device.name)
    }

    private var detail: String {
        guard let device = model.activeDevice else { return "Nothing to equalize" }
        let base = Formatters.deviceDetail(transport: device.transport, sampleRate: device.sampleRate)
        return "\(base) · \(stateWord)"
    }

    private var stateWord: String {
        switch model.panelState {
        case .unavailable: "Unavailable"
        case .noDevice, .notSetUp: "Not set up"
        case .cantEQ: "Can’t EQ"
        case .noAudioYet: "Waiting for audio"
        case .failed: "Error"
        case .curve(let enabled): enabled ? "EQ on" : "EQ off"
        }
    }

    /// Off for Can't EQ, as the plan says, and when there's no core or device to switch.
    private var switchEnabled: Bool {
        switch model.panelState {
        case .unavailable, .noDevice, .cantEQ: false
        default: true
        }
    }
}

// MARK: - Curve or alternate state

private struct StateBlock: View {
    let model: CoreModel
    let openEditor: () -> Void

    var body: some View {
        switch model.panelState {
        case .unavailable(let message):
            StateMessage(symbol: "exclamationmark.octagon", title: "EQ Bar can’t start", detail: message)
        case .noDevice:
            StateMessage(symbol: "speaker.slash", title: "No output device", detail: nil)
        case .notSetUp:
            StateMessage(symbol: "slider.vertical.3", title: "No EQ for this device yet", detail: nil) {
                Button("Set Up EQ…") {
                    model.setUpActiveDevice()
                    openEditor()
                }
            }
        case .cantEQ(let reason):
            StateMessage(symbol: "nosign", title: "Can’t EQ this output", detail: reason)
        case .noAudioYet:
            StateMessage(
                symbol: "waveform.slash",
                title: "Not hearing anything?",
                detail: "Allow EQ Bar under System Audio Recording."
            ) {
                Button("Open Privacy Settings…") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        case .failed(let message):
            StateMessage(symbol: "exclamationmark.triangle", title: "EQ stopped", detail: message) {
                Button("Retry") { model.retry() }
            }
        case .curve(let enabled):
            VStack(alignment: .leading, spacing: 6) {
                MiniCurve(points: model.curve, enabled: enabled)
                    .frame(height: 84)
                ProfileSummary(model: model, enabled: enabled)
            }
        }
    }
}

private struct StateMessage<Actions: View>: View {
    let symbol: String
    let title: String
    let detail: String?
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.callout.weight(.medium))
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                actions.controlSize(.small)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
    }
}

extension StateMessage where Actions == EmptyView {
    init(symbol: String, title: String, detail: String?) {
        self.init(symbol: symbol, title: title, detail: detail) { EmptyView() }
    }
}

private struct ProfileSummary: View {
    let model: CoreModel
    let enabled: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text("Preamp")
            Spacer()
            Text(summary)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            // The lamp only means something while the engine processes audio.
            if enabled && model.snapshot.status == .running {
                ClipLampView(model: model)
            }
        }
        .font(.caption)
    }

    private var summary: String {
        guard let profile = model.activeProfile else { return "—" }
        return "\(Formatters.decibels(profile.preampDb)) · \(Formatters.bands(profile.enabledBandCount))"
    }
}

// MARK: - Menu rows

private struct MenuRows: View {
    let model: CoreModel
    let openEditor: () -> Void
    @State private var openAtLogin = LoginItem.isEnabled

    var body: some View {
        VStack(spacing: 0) {
            MenuRow("Edit Bands…", disabled: model.startError != nil, action: openEditor) {
                Text("⌘E")
            }
            .keyboardShortcut("e")

            MenuRow("Limiter", disabled: model.startError != nil) {
                model.setLimiter(!model.snapshot.limiter)
            } trailing: {
                Text(model.snapshot.limiter ? "On" : "Off")
            }

            MenuRow("Open at Login") {
                _ = LoginItem.set(!openAtLogin)
                openAtLogin = LoginItem.isEnabled
            } trailing: {
                if openAtLogin { Image(systemName: "checkmark").accessibilityLabel("On") }
            }

            Divider().padding(.horizontal, 8).padding(.vertical, 5)

            MenuRow("Quit EQ Bar") {
                model.shutdown()
                NSApp.terminate(nil)
            } trailing: {
                Text("⌘Q")
            }
            .keyboardShortcut("q")
        }
        .onAppear { openAtLogin = LoginItem.isEnabled }
    }
}

/// A full-width row that highlights on hover like a menu item.
private struct MenuRow<Trailing: View>: View {
    let title: String
    let disabled: Bool
    let action: () -> Void
    @ViewBuilder var trailing: Trailing
    @State private var hovering = false

    init(_ title: String, disabled: Bool = false, action: @escaping () -> Void,
         @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.disabled = disabled
        self.action = action
        self.trailing = trailing()
    }

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                trailing.foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(hovering && !disabled ? Color.primary.opacity(0.1) : .clear)
            )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { hovering = $0 }
    }
}
