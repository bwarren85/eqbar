import SwiftUI

/// Placeholder: the band editor arrives in Phase 3.
struct EditorView: View {
    let model: CoreModel

    var body: some View {
        ContentUnavailableView {
            Label(model.activeDevice?.name ?? "No Output Device", systemImage: "slider.vertical.3")
        } description: {
            Text("Band editing arrives in the next build.")
        }
        .frame(minWidth: 480, minHeight: 300)
    }
}
