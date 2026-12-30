import SwiftUI

/// "Restart to update", in Settings and at the foot of the sidebar. A restart stops a running workflow, so it asks first.
struct RestartToUpdateButton: View {
    @State private var asking = false

    var body: some View {
        Button("Restart to update") {
            if MacJobs.shared.running.isEmpty { SelfUpdate.shared.install() } else { asking = true }
        }
        .llButton(prominent: true)
        .help(SelfUpdateFiles.words(SelfUpdate.shared.state))
        .accessibilityIdentifier("updates.restart")
        .confirmationDialog("An agentic workflow is running. Restarting stops it.", isPresented: $asking) {
            Button("Restart anyway", role: .destructive) { SelfUpdate.shared.install() }
            Button("Not now", role: .cancel) {}
        } message: {
            Text("The update is also installed when you quit.")
        }
    }
}

/// Spec section 45, the native Mac app's part of Settings.
struct UpdatesSection: View {
    var body: some View {
        @Bindable var updates = SelfUpdate.shared
        return Section("Updates") {
            Text(MacRootView.versionLabel)
            if updates.state != .unsupported {
                Toggle("Update TIA LahLah OPC automatically", isOn: $updates.auto)
                Text("A newer version is installed when you quit, or at once with Restart to update. It comes from this Mac: this edition is not published.")
                    .font(.ll(.caption))
                    .foregroundStyle(Theme.secondaryText)
            }
            HStack(spacing: 10) {
                switch updates.state {
                case .ready, .available: RestartToUpdateButton()
                case .unsupported: EmptyView()
                default: Button("Check for updates") { updates.check() }.llButton()
                }
                Text(SelfUpdateFiles.words(updates.state)).accessibilityIdentifier("updates.state")
            }
        }
    }
}
