import SwiftUI

/// The logged-in state: what the server says about itself, and the session's controls.
struct SignedInView: View {
    let session: DemoSession

    var body: some View {
        Form {
            Section("Server") {
                LabeledContent("Name", value: session.details?.locationName ?? "…")
                    .accessibilityIdentifier("server-name")
                LabeledContent("Version", value: session.details?.version ?? "…")
                    .accessibilityIdentifier("server-version")
                LabeledContent("Address", value: session.serverURL?.absoluteString ?? "")
            }

            Section {
                if let expiration = session.tokenExpiration {
                    LabeledContent("Access Token Expires") {
                        Text(expiration, style: .time)
                    }
                }
                Button("Refresh Token Now") {
                    Task { await session.refreshToken() }
                }
                .accessibilityIdentifier("refresh-token")
                Button("Reload Server Details") {
                    Task { await session.loadDetails() }
                }
                .accessibilityIdentifier("reload-details")
            } header: {
                Text("Session")
            } footer: {
                if let message = session.message {
                    Text(message)
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("message")
                }
            }

            Section {
                Button("Sign Out", role: .destructive) {
                    Task { await session.signOut() }
                }
                .accessibilityIdentifier("sign-out")
            }
        }
        .formStyle(.grouped)
        .task {
            await session.loadDetails()
        }
    }
}
