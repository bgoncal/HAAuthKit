#if canImport(WebKit)
import HAAuthKit
import SwiftUI

/// The Home Assistant login page, ready to present: loads when it appears, covers itself with a
/// progress indicator while a page loads and once the login finished, and counts being dismissed
/// without an outcome as a cancellation.
///
/// ```swift
/// .sheet(isPresented: $isLoggingIn) {
///     HALoginView(viewModel: viewModel)
/// }
/// .task {
///     let code = try await viewModel.result().authorizationCode()
///     let tokenInfo = try await api.token(authorizationCode: code, serverURL: viewModel.request.serverURL)
/// }
/// ```
public struct HALoginView: View {
    @ObservedObject private var viewModel: HALoginViewModel
    @Environment(\.openURL) private var openURL

    public init(viewModel: HALoginViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        HALoginWebView(viewModel: viewModel)
            .overlay {
                if viewModel.isLoading || viewModel.didCompleteLogin {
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

#Preview {
    // swiftlint:disable:next force_try
    HALoginView(viewModel: HALoginViewModel(request: try! HAAuthorizationRequest(
        serverURL: URL(string: "http://homeassistant.local:8123")!,
        client: HAAuthClient(clientID: "https://example.com", redirectURI: "example://auth-callback")
    )))
}
#endif
