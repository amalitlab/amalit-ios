import SwiftUI
import AmalitKit

/// Account screen: who is signed in and to which server. Changing or deleting
/// the account happens on the portal, which the button opens.
struct AccountView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        List {
            Section {
                if let me = state.me {
                    if let handle = me.handle, !handle.isEmpty {
                        row("Handle", "@\(handle)")
                    }
                    // Often missing: a provider may not share an address.
                    if let email = me.email, !email.isEmpty {
                        row("Email", email)
                    }
                }
                row("Server", AppState.config.serverName)
            }

            // The App Store requires the way to delete an account to be easy
            // to find in the app, so the footer names it.
            Section {
                Link(destination: AppState.config.portalAccountURL) {
                    Label("Manage Account in Portal", systemImage: "safari")
                }
            } footer: {
                Text("Edit your profile or delete your account on the Amalit portal.")
            }
        }
        .navigationTitle("Account")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await state.loadAll() }
    }

    private func row(_ title: LocalizedStringKey, _ value: String) -> some View {
        LabeledContent(title) {
            Text(verbatim: value)
                .textSelection(.enabled)
        }
    }
}
