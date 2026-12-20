import SwiftUI

/// Every device EQ Bar knows, connected ones first.
struct DeviceSidebar: View {
    let core: CoreModel
    @Binding var selection: String?
    @State private var renaming: DeviceInfo?
    @State private var newName = ""
    @State private var forgetting: DeviceInfo?

    var body: some View {
        List(selection: $selection) {
            ForEach(devices, id: \.uid) { device in
                DeviceRow(device: device, active: device.uid == core.snapshot.activeUid)
                    .tag(device.uid)
                    .contextMenu { menu(for: device) }
            }
        }
        .alert("Rename Device", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Rename") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                if let renaming, !name.isEmpty {
                    core.rename(renaming.uid, to: name)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog(
            "Forget \(forgetting?.name ?? "this device")?",
            isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }),
            presenting: forgetting
        ) { device in
            Button("Forget Device", role: .destructive) { core.forget(device.uid) }
        } message: { _ in
            Text("Its EQ is deleted. If it’s connected, it comes back as a new device with EQ off.")
        }
    }

    private var devices: [DeviceInfo] {
        core.snapshot.devices.filter(\.connected) + core.snapshot.devices.filter { !$0.connected }
    }

    @ViewBuilder
    private func menu(for device: DeviceInfo) -> some View {
        Menu("Copy EQ to") {
            ForEach(devices.filter { $0.uid != device.uid }, id: \.uid) { target in
                Button(target.name) { core.copyProfile(from: device.uid, to: target.uid) }
            }
        }
        .disabled(!device.configured || devices.count < 2)
        Button("Rename…") {
            newName = device.name
            renaming = device
        }
        Divider()
        Button("Forget Device", role: .destructive) { forgetting = device }
    }
}

private struct DeviceRow: View {
    let device: DeviceInfo
    let active: Bool

    var body: some View {
        HStack(spacing: 8) {
            // The same symbol the panel shows, leading the row as sidebar icons do.
            Image(systemName: Transport.symbol(device.transport, deviceName: device.name))
                .font(.system(size: 15))
                .foregroundStyle(device.connected ? .primary : .tertiary)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(device.name).lineLimit(1)
                Text(state)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Circle()
                .fill(dotFill)
                .strokeBorder(device.connected ? .clear : .secondary, lineWidth: 1)
                .frame(width: 7, height: 7)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(connection)
    }

    private var dotFill: AnyShapeStyle {
        if active { return AnyShapeStyle(.green) }
        if device.connected { return AnyShapeStyle(.secondary) }
        return AnyShapeStyle(.clear)
    }

    private var connection: String {
        if active { return "Active output" }
        if device.connected { return "Connected" }
        return "Disconnected"
    }

    private var state: String {
        if !device.configured { return "Not set up" }
        return device.enabled ? "EQ" : "Off"
    }
}
