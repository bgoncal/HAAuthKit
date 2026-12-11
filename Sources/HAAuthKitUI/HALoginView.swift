#if canImport(WebKit)
import HAAuthKit
import SwiftUI

/// The Home Assistant login page, ready to present: loads when it appears, covers itself with a
/// progress indicator while a page loads and once the login finished, says why when the page cannot
/// be loaded and offers to try again, and counts being dismissed without an outcome as a cancellation.
///
/// ```swift
/// .sheet(item: $login) { login in
///     HALoginView(viewModel: login)
///         .task {
///             let code = try? await login.result().authorizationCode()
///         }
/// }
/// ```
///
/// Some failures have a way forward that is the app's to offer, such as choosing a client certificate
/// or trusting the server's. Add those under the explanation:
///
/// ```swift
/// HALoginView(viewModel: login) { failure in
///     if case .clientCertificateRequired = failure {
///         Button("Choose Certificate…") { isChoosingCertificate = true }
///     }
/// }
/// ```
///
/// Its two pieces of text, "Can’t Load the Login Page" and "Try Again", are looked up in the app's
/// own strings, which is where to translate them.
public struct HALoginView<FailureActions: View>: View {
    @ObservedObject private var viewModel: HALoginViewModel
    @Environment(\.openURL) private var openURL
    private let failureActions: (HAAuthFailure) -> FailureActions

    /// - Parameter failureActions: what the app offers to do about a page that cannot be loaded,
    ///   shown above "Try Again".
    public init(
        viewModel: HALoginViewModel,
        @ViewBuilder failureActions: @escaping (HAAuthFailure) -> FailureActions
    ) {
        self.viewModel = viewModel
        self.failureActions = failureActions
    }

    public var body: some View {
        HALoginWebView(viewModel: viewModel)
            .overlay {
                if let loadFailure = viewModel.loadFailure {
                    VStack(spacing: 12) {
                        Image(systemName: "wifi.exclamationmark")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text("Can’t Load the Login Page")
                            .font(.headline)
                        Text(verbatim: loadFailure.localizedDescription)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        VStack(spacing: 8) {
                            failureActions(loadFailure)
                            Button("Try Again") {
                                viewModel.refresh()
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .padding(.top, 4)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.background)
                } else if viewModel.isLoading || viewModel.didCompleteLogin {
                    ZStack {
                        Rectangle()
                            .fill(.background)
                            .opacity(0.8)
                            .ignoresSafeArea()
                        ProgressView()
                    }
                }
            }
            .onAppear {
                if viewModel.onOpenExternalURL == nil {
                    viewModel.onOpenExternalURL = { openURL($0) }
                }
                viewModel.startIfNeeded()
            }
            .onDisappear {
                viewModel.cancelIfUnresolved()
            }
    }
}

public extension HALoginView where FailureActions == EmptyView {
    init(viewModel: HALoginViewModel) {
        self.init(viewModel: viewModel) { _ in EmptyView() }
    }
}

#Preview {
    // swiftlint:disable:next force_try
    HALoginView(viewModel: HALoginViewModel(request: try! HAAuthorizationRequest(
        serverURL: URL(string: "http://homeassistant.local:8123")!,
        client: HAAuthClient(clientID: "https://example.com", redirectURI: "example://auth-callback")
    )))
}
#endif
