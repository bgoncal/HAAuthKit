#if canImport(WebKit)
import Foundation
import HAAuthKit
import Security
import WebKit

/// Owns the web view a user logs in to Home Assistant with, and catches the authorization code the
/// login page hands back. `HALoginView` shows it; `result()` or `onCompletion` deliver the outcome.
///
/// Home Assistant's login page is a web page on purpose: it carries whatever the server is set up
/// with (several users, two-factor codes, trusted networks), which a native form could not follow.
///
/// Use it from the main thread, like the web view it owns. One view model is one login attempt: make a
/// new one for the next.
open class HALoginViewModel: NSObject, ObservableObject, Identifiable, WKNavigationDelegate, WKUIDelegate {
    /// Answers an authentication challenge of the login page.
    public typealias ChallengeHandler = (URLAuthenticationChallenge)
        -> (URLSession.AuthChallengeDisposition, URLCredential?)

    public let request: HAAuthorizationRequest
    public let webView: WKWebView

    /// True while the web view loads a page.
    @Published public private(set) var isLoading = false

    /// True once the login page handed back control; what follows (exchanging the code) is the
    /// caller's, and a good moment to cover the web view with a progress indicator.
    @Published public private(set) var didCompleteLogin = false

    /// Why the login page is not showing: the server could not be reached, its certificate was not
    /// trusted, or the system refused the address (a plain `http` address of a public host name
    /// needs an App Transport Security exception in the app's Info.plist). The login is still on;
    /// `refresh()` tries again, and loading a page clears this.
    @Published public private(set) var loadError: Error?

    /// `loadError` as a value to switch over.
    public var loadFailure: HAAuthFailure? {
        loadError.map(HAAuthFailure.init)
    }

    /// The page the web view was on when the login finished. See `HALoginResult.resolvedServerURL`.
    public private(set) var resolvedServerURL: URL?

    /// Called once, when the login finishes, fails or is cancelled (`CancellationError`).
    public var onCompletion: ((Result<HALoginResult, Error>) -> Void)? {
        didSet {
            if let outcome, let onCompletion {
                onCompletion(outcome)
            }
        }
    }

    /// The client certificate to present (mTLS) and the servers to trust although the system does
    /// not. When the server asks for a client certificate and there is none here, the page does not
    /// load and `loadFailure` is `.clientCertificateRequired`: ask the user for theirs, set it here,
    /// and call `refresh()`.
    public var security = HAConnectionSecurity()

    /// For an app that already has its own way of deciding what to trust and which certificate to
    /// present: answers every challenge of the login page instead of `security`.
    public var challengeHandler: ChallengeHandler?

    /// Called for a link of the login page that asks for a new window, such as its help links.
    /// `HALoginView` opens them in the browser unless this is set.
    public var onOpenExternalURL: ((URL) -> Void)?

    private var outcome: Result<HALoginResult, Error>?
    private var continuations: [CheckedContinuation<HALoginResult, Error>] = []
    private var lastNavigatedURL: URL?
    /// The certificate of the server the page is being loaded from, kept in case the system turns
    /// it down: WebKit's error for that does not always carry it.
    private var serverTrustLeftToTheSystem: SecTrust?
    private var hasStartedLoading = false

    /// - Parameter configuration: the web view's configuration, to set a user agent or a content
    ///   mode. The view model sets itself as the web view's delegates.
    public init(request: HAAuthorizationRequest, configuration: WKWebViewConfiguration = WKWebViewConfiguration()) {
        self.request = request
        self.webView = WKWebView(frame: .zero, configuration: configuration)

        super.init()

        webView.navigationDelegate = self
        webView.uiDelegate = self
    }

    // MARK: - Driving the login

    /// Loads the login page the first time it is called; later calls keep the current page.
    public func startIfNeeded() {
        guard !hasStartedLoading else { return }
        hasStartedLoading = true
        refresh()
    }

    /// Loads the login page again from the start.
    public func refresh() {
        loadError = nil
        webView.load(URLRequest(url: request.url))
    }

    /// Ends the login as cancelled, unless it already ended.
    public func cancel() {
        finish(.failure(CancellationError()))
    }

    /// For the view showing the web view going away: a dismissal without an outcome is a cancellation.
    public func cancelIfUnresolved() {
        cancel()
    }

    /// Whether the login already finished, failed or was cancelled.
    public var isResolved: Bool {
        outcome != nil
    }

    /// Waits for the login to end. Throws `CancellationError` when it was cancelled.
    @MainActor
    public func result() async throws -> HALoginResult {
        if let outcome {
            return try outcome.get()
        }

        return try await withCheckedThrowingContinuation { continuations.append($0) }
    }

    /// Whether `url` is the login page handing back control. Override to recognize more than the
    /// client's exact redirect URI.
    open func isCallback(_ url: URL) -> Bool {
        request.client.isCallback(url)
    }

    /// A navigation that was stopped on purpose rather than one that failed.
    private static func isCancellation(_ error: Error) -> Bool {
        let error = error as NSError
        let frameLoadInterruptedByPolicyChange = 102
        return (error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled)
            || (error.domain == NSURLErrorDomain && error.code == NSURLErrorUserCancelledAuthentication)
            || (error.domain == "WebKitErrorDomain" && error.code == frameLoadInterruptedByPolicyChange)
    }

    private func finish(_ result: Result<HALoginResult, Error>) {
        guard outcome == nil else { return }
        outcome = result
        onCompletion?(result)
        let waiting = continuations
        continuations = []
        waiting.forEach { $0.resume(with: result) }
    }

    // MARK: - WKNavigationDelegate

    open func webView(
        _ webView: WKWebView,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if let challengeHandler {
            let answer = challengeHandler(challenge)
            completionHandler(answer.0, answer.1)
        } else if security.isMissingClientCertificate(for: challenge) {
            // Going on without one would show whatever the server answers a client it does not
            // know, typically an error page of the proxy in front of Home Assistant.
            loadError = URLError(.clientCertificateRequired)
            completionHandler(.cancelAuthenticationChallenge, nil)
        } else {
            let answer = security.answer(to: challenge)
            if answer.0 == .performDefaultHandling {
                serverTrustLeftToTheSystem = challenge.protectionSpace.serverTrust
            }
            completionHandler(answer.0, answer.1)
        }
    }

    open func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isLoading = true
        loadError = nil
        serverTrustLeftToTheSystem = nil
    }

    open func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoading = false
    }

    open func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        // The page did not load, which `refresh()` may fix; the login is still on.
        isLoading = false

        // Catching the callback cancels its navigation, which WebKit reports here as a failure too,
        // and so does turning down a challenge, whose reason is already on record.
        guard !isResolved, !Self.isCancellation(error), loadError == nil else { return }

        if case .serverCertificateUntrusted(nil) = HAAuthFailure(error), let serverTrustLeftToTheSystem {
            loadError = HAAuthFailure.serverCertificateUntrusted(serverTrustLeftToTheSystem)
        } else {
            loadError = error
        }
    }

    open func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        finish(.failure(error))
    }

    open func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        if let url = navigationAction.request.url, isCallback(url) {
            // The web view may have been redirected to a different port/scheme during login; capture
            // where it actually ended up so the caller can keep the address that reaches the server.
            resolvedServerURL = webView.url ?? lastNavigatedURL
            didCompleteLogin = true
            finish(.success(HALoginResult(callbackURL: url, resolvedServerURL: resolvedServerURL)))
            decisionHandler(.cancel)
        } else {
            if let url = navigationAction.request.url, url.scheme == "http" || url.scheme == "https" {
                lastNavigatedURL = url
            }
            decisionHandler(.allow)
        }
    }

    // MARK: - WKUIDelegate

    open func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            onOpenExternalURL?(url)
        }
        return nil
    }
}
#endif
