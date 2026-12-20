import SwiftUI

/// Placeholder while the build setup is checked: proves the Rust core links.
struct PanelView: View {
    var body: some View {
        Text("EQ Bar")
            .padding()
            .onAppear { uniffiEnsureEqcoreInitialized() }
    }
}
