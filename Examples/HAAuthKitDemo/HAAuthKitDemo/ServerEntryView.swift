import SwiftUI

/// Where the server's address is typed in, before anyone is logged in.
struct ServerEntryView: View {
    @Bindable var session: DemoSession

    var body: some View {
        Form {
            Section {
                TextField("http://homeassistant.local:8123", text: $session.serverAddress)
                    .autocorrectionDisabled()
                #if os(iOS)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                #endif
                    .accessibilityIdentifier("server-address")
            } header: {
                Text("Home Assistant Address")
            } footer: {
                if let message = session.message {
                    Text(message)
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("message")
                }
            }

            Section {
                Button("Log In") {
                    session.startLogin()
                }
                .accessibilityIdentifier("log-in")
            }
        }
        .formStyle(.grouped)
    }
}

#Preview {
    NavigationStack {
        ServerEntryView(session: DemoSession())
    }
}
