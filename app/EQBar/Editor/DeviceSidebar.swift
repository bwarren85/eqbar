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
                if let renaming, !newName.trimmingCharacters(in: .whitespaces).isEmpty {
                    core.rename(renaming.uid, to: newName.trimmingCharacters(in: .whitespaces))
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
            Circle()
                .fill(active ? AnyShapeStyle(.green) : device.connected ? AnyShapeStyle(.secondary) : AnyShapeStyle(.clear))
                .strokeBorder(device.connected ? .clear : .secondary, lineWidth: 1)
                .frame(width: 7, height: 7)
            VStack(alignment: .leading, spacing: 1) {
                Text(device.name).lineLimit(1)
                Text(state)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(active ? "Active output" : device.connected ? "Connected" : "Disconnected")
    }

    private var state: String {
        !device.configured ? "Not set up" : device.enabled ? "EQ" : "Off"
    }
}
