import HAAuthKitUI
import SwiftUI

struct ContentView: View {
    @State private var session = DemoSession()

    var body: some View {
        NavigationStack {
            Group {
                if session.isSignedIn {
                    SignedInView(session: session)
                } else {
                    ServerEntryView(session: session)
                }
            }
            .navigationTitle("HAAuthKit Demo")
        }
        .sheet(item: $session.login) { login in
            LoginSheet(session: session, login: login)
        }
    }
}

#Preview {
    ContentView()
}
