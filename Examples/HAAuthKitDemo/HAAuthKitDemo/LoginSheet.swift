import HAAuthKitUI
import SwiftUI
import UniformTypeIdentifiers

/// Home Assistant's login page, with a way out of it, and with what the demo offers when the server
/// wants more than a login: trusting its certificate, or presenting one.
struct LoginSheet: View {
    let session: DemoSession
    let login: HALoginViewModel

    @State private var isChoosingCertificate = false
    @State private var certificateData: Data?
    @State private var certificatePassword = ""

    var body: some View {
        NavigationStack {
            HALoginView(viewModel: login) { failure in
                switch failure {
                case let .serverCertificateUntrusted(trust?):
                    Button("Trust This Server") {
                        session.trustServer(presenting: trust, for: login)
                    }
                    .accessibilityIdentifier("trust-server")
                case .clientCertificateRequired, .clientCertificateRejected:
                    Button("Choose Certificate…") {
                        chooseCertificate()
                    }
                    .accessibilityIdentifier("choose-certificate")
                default:
                    EmptyView()
                }
            }
            .navigationTitle(login.request.serverURL.host() ?? "Log In")
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") {
                            login.cancel()
                        }
                    }
                }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 640)
        #endif
        .fileImporter(
            isPresented: $isChoosingCertificate,
            allowedContentTypes: [.pkcs12, UTType(filenameExtension: "pfx") ?? .data]
        ) { result in
            if case let .success(url) = result {
                let isScoped = url.startAccessingSecurityScopedResource()
                defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
                certificateData = try? Data(contentsOf: url)
            }
        }
        .alert("Certificate Password", isPresented: isAskingForPassword) {
            SecureField("Password", text: $certificatePassword)
            Button("Import") {
                importCertificate()
            }
            Button("Cancel", role: .cancel) {
                certificateData = nil
            }
        } message: {
            Text(session.message ?? "Enter the password for this certificate.")
        }
        .task {
            await session.finish(login)
        }
    }

    private var isAskingForPassword: Binding<Bool> {
        Binding(
            get: { certificateData != nil },
            set: { isPresented in
                if !isPresented {
                    certificateData = nil
                }
            }
        )
    }

    /// The file picker runs in another process, which a UI test cannot drive: a test names the file
    /// in the launch arguments instead, and everything after the picker is the real thing.
    private func chooseCertificate() {
        if let path = UserDefaults.standard.string(forKey: "clientCertificateFile") {
            certificateData = try? Data(contentsOf: URL(fileURLWithPath: path))
        } else {
            isChoosingCertificate = true
        }
    }

    private func importCertificate() {
        guard let data = certificateData else { return }

        let password = certificatePassword
        certificatePassword = ""
        if session.importClientCertificate(data, password: password, for: login) {
            certificateData = nil
        } else {
            // Keep the file and ask again; the reason is shown in the prompt.
            certificateData = data
        }
    }
}
