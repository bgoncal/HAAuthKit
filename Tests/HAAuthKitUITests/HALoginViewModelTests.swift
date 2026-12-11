#if canImport(WebKit)
import HAAuthKit
import HAAuthKitTestSupport
import HAAuthKitUI
import WebKit
import XCTest

@MainActor
final class HALoginViewModelTests: XCTestCase {
    private let client = HAAuthClient(clientID: "https://example.com/app", redirectURI: "example://auth-callback")
    private var viewModel: HALoginViewModel!
    private var completions: [Result<HALoginResult, Error>] = []

    override func setUp() async throws {
        try await super.setUp()
        completions = []
        viewModel = try HALoginViewModel(request: HAAuthorizationRequest(
            serverURL: XCTUnwrap(URL(string: "http://127.0.0.1:9")),
            client: client
        ))
        viewModel.onCompletion = { [weak self] in self?.completions.append($0) }
    }

    private func navigate(to address: String) throws -> WKNavigationActionPolicy {
        var decision: WKNavigationActionPolicy?
        try viewModel.webView(
            viewModel.webView,
            decidePolicyFor: FakeNavigationAction(url: XCTUnwrap(URL(string: address))),
            decisionHandler: { decision = $0 }
        )
        return try XCTUnwrap(decision)
    }

    func testOwnsTheWebViewAsItsDelegate() {
        XCTAssertTrue(viewModel.webView.navigationDelegate === viewModel)
        XCTAssertTrue(viewModel.webView.uiDelegate === viewModel)
        XCTAssertFalse(viewModel.isResolved)
        XCTAssertFalse(viewModel.isLoading)
        XCTAssertFalse(viewModel.didCompleteLogin)
    }

    func testPagesOfTheLoginAreAllowed() throws {
        XCTAssertEqual(try navigate(to: "http://127.0.0.1:9/auth/authorize"), .allow)
        XCTAssertEqual(try navigate(to: "about:blank"), .allow)

        XCTAssertFalse(viewModel.isResolved)
        XCTAssertTrue(completions.isEmpty)
    }

    func testCallbackEndsTheLoginWithItsCode() async throws {
        XCTAssertEqual(try navigate(to: "example://auth-callback?code=code_123"), .cancel)

        XCTAssertTrue(viewModel.isResolved)
        XCTAssertTrue(viewModel.didCompleteLogin)
        let result = try await viewModel.result()
        XCTAssertEqual(result.callbackURL.absoluteString, "example://auth-callback?code=code_123")
        XCTAssertEqual(try result.authorizationCode(), "code_123")
        XCTAssertEqual(try completions.first?.get(), result)
        XCTAssertEqual(completions.count, 1)
    }

    /// The server may redirect its login page to another port before handing back control; the
    /// web view has no page in a test, so the last address it was sent to stands in for it.
    func testResolvedServerURLIsTheLastPageOfTheLogin() async throws {
        _ = try navigate(to: "http://127.0.0.1:8124/auth/authorize")
        _ = try navigate(to: "example://auth-callback?code=code_123")

        let result = try await viewModel.result()
        XCTAssertEqual(result.resolvedServerURL?.absoluteString, "http://127.0.0.1:8124/auth/authorize")
        XCTAssertEqual(viewModel.resolvedServerURL, result.resolvedServerURL)
    }

    func testCallbackWithoutACodeHasNoAuthorizationCode() async throws {
        _ = try navigate(to: "example://auth-callback")

        let result = try await viewModel.result()
        XCTAssertThrowsError(try result.authorizationCode()) { error in
            XCTAssertEqual(error as? HAAuthorizationError, .missingAuthorizationCode)
        }
    }

    func testResultWaitsForTheLoginToEnd() async throws {
        let waiting = Task { try await viewModel.result() }
        // Let the task reach the view model before the login ends.
        await Task.yield()
        try await Task.sleep(nanoseconds: 10_000_000)

        _ = try navigate(to: "example://auth-callback?code=later")

        let result = try await waiting.value
        XCTAssertEqual(try result.authorizationCode(), "later")
    }

    func testCancelEndsTheLoginAsCancelled() async {
        viewModel.cancel()

        XCTAssertTrue(viewModel.isResolved)
        do {
            _ = try await viewModel.result()
            XCTFail("a cancelled login has no result")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(completions.count, 1)
    }

    func testDismissalAfterTheLoginEndedKeepsItsResult() async throws {
        _ = try navigate(to: "example://auth-callback?code=code_123")

        viewModel.cancelIfUnresolved()
        viewModel.cancel()

        let result = try await viewModel.result()
        XCTAssertEqual(try result.authorizationCode(), "code_123")
        XCTAssertEqual(completions.count, 1)
    }

    func testDismissalWithoutAnOutcomeIsACancellation() async {
        viewModel.cancelIfUnresolved()

        do {
            _ = try await viewModel.result()
            XCTFail("a dismissed login has no result")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }

    func testFailedNavigationEndsTheLogin() async {
        viewModel.webView(viewModel.webView, didStartProvisionalNavigation: nil)
        XCTAssertTrue(viewModel.isLoading)

        viewModel.webView(viewModel.webView, didFail: nil, withError: URLError(.badServerResponse))

        XCTAssertFalse(viewModel.isLoading)
        do {
            _ = try await viewModel.result()
            XCTFail("a failed login has no result")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .badServerResponse)
        }
    }

    /// The page did not load, which loading it again may fix; the login is still on.
    func testPageThatDidNotLoadLeavesTheLoginOpen() {
        viewModel.webView(viewModel.webView, didStartProvisionalNavigation: nil)
        viewModel.webView(
            viewModel.webView,
            didFailProvisionalNavigation: nil,
            withError: URLError(.cannotConnectToHost)
        )

        XCTAssertFalse(viewModel.isLoading)
        XCTAssertFalse(viewModel.isResolved)
    }

    /// A page that cannot be loaded would otherwise leave the user looking at a blank web view.
    func testPageThatDidNotLoadSaysWhyUntilTheNextAttempt() {
        viewModel.webView(viewModel.webView, didStartProvisionalNavigation: nil)
        viewModel.webView(
            viewModel.webView,
            didFailProvisionalNavigation: nil,
            withError: URLError(.cannotConnectToHost)
        )
        XCTAssertEqual((viewModel.loadError as? URLError)?.code, .cannotConnectToHost)

        viewModel.webView(viewModel.webView, didStartProvisionalNavigation: nil)
        XCTAssertNil(viewModel.loadError)

        viewModel.webView(viewModel.webView, didFailProvisionalNavigation: nil, withError: URLError(.timedOut))
        viewModel.refresh()
        XCTAssertNil(viewModel.loadError)
        viewModel.webView.stopLoading()
    }

    /// Catching the callback cancels its navigation, which WebKit reports as a failed one.
    func testNavigationsStoppedOnPurposeAreNotLoadErrors() throws {
        viewModel.webView(viewModel.webView, didFailProvisionalNavigation: nil, withError: URLError(.cancelled))
        XCTAssertNil(viewModel.loadError)
        viewModel.webView(
            viewModel.webView,
            didFailProvisionalNavigation: nil,
            withError: NSError(domain: "WebKitErrorDomain", code: 102)
        )
        XCTAssertNil(viewModel.loadError)

        _ = try navigate(to: "example://auth-callback?code=code_123")
        viewModel.webView(
            viewModel.webView,
            didFailProvisionalNavigation: nil,
            withError: URLError(.cannotConnectToHost)
        )
        XCTAssertNil(viewModel.loadError)
    }

    /// Each login attempt is a value of its own to SwiftUI, as `sheet(item:)` needs.
    func testEachLoginHasAnIdentityOfItsOwn() throws {
        let other = try HALoginViewModel(request: viewModel.request)

        XCTAssertEqual(viewModel.id, viewModel.id)
        XCTAssertNotEqual(viewModel.id, other.id)
    }

    func testLoadingEndsWhenThePageFinished() {
        viewModel.webView(viewModel.webView, didStartProvisionalNavigation: nil)
        viewModel.webView(viewModel.webView, didFinish: nil)

        XCTAssertFalse(viewModel.isLoading)
    }

    func testCompletionSetAfterTheLoginEndedIsCalledRightAway() throws {
        _ = try navigate(to: "example://auth-callback?code=code_123")

        var late: Result<HALoginResult, Error>?
        viewModel.onCompletion = { late = $0 }

        XCTAssertEqual(try late?.get().authorizationCode(), "code_123")
    }

    func testStartLoadsTheLoginPageOnce() {
        viewModel.startIfNeeded()
        XCTAssertEqual(viewModel.webView.url, viewModel.request.url)

        // A second appearance keeps whatever page the login is on.
        viewModel.webView.stopLoading()
        viewModel.webView.loadHTMLString("", baseURL: URL(string: "about:blank"))
        viewModel.startIfNeeded()
        XCTAssertNotEqual(viewModel.webView.url, viewModel.request.url)

        viewModel.refresh()
        XCTAssertEqual(viewModel.webView.url, viewModel.request.url)
        viewModel.webView.stopLoading()
    }

    // MARK: - Challenges

    private final class ChallengeSender: NSObject, URLAuthenticationChallengeSender {
        func use(_ credential: URLCredential, for challenge: URLAuthenticationChallenge) {}
        func continueWithoutCredential(for challenge: URLAuthenticationChallenge) {}
        func cancel(_ challenge: URLAuthenticationChallenge) {}
    }

    private func answer(to method: String) -> URLSession.AuthChallengeDisposition? {
        let challenge = URLAuthenticationChallenge(
            protectionSpace: URLProtectionSpace(
                host: "127.0.0.1",
                port: 9,
                protocol: NSURLProtectionSpaceHTTPS,
                realm: nil,
                authenticationMethod: method
            ),
            proposedCredential: nil,
            previousFailureCount: 0,
            failureResponse: nil,
            error: nil,
            sender: ChallengeSender()
        )
        var disposition: URLSession.AuthChallengeDisposition?
        viewModel.webView(viewModel.webView, didReceive: challenge) { result, _ in disposition = result }
        return disposition
    }

    func testChallengesGetTheDefaultHandlingWithoutAHandler() {
        XCTAssertEqual(answer(to: NSURLAuthenticationMethodServerTrust), .performDefaultHandling)
    }

    func testChallengesGoToTheHandler() {
        var methods: [String] = []
        viewModel.challengeHandler = { challenge in
            methods.append(challenge.protectionSpace.authenticationMethod)
            return (.cancelAuthenticationChallenge, nil)
        }

        XCTAssertEqual(answer(to: NSURLAuthenticationMethodClientCertificate), .cancelAuthenticationChallenge)
        XCTAssertEqual(methods, [NSURLAuthenticationMethodClientCertificate])
    }

    // MARK: - Mutual TLS

    /// Going on without a certificate would show whatever the server answers a client it does not
    /// know; the page stops instead and says what is missing.
    func testServerAskingForACertificateThereIsNoneOfIsReported() {
        viewModel.webView(viewModel.webView, didStartProvisionalNavigation: nil)

        XCTAssertEqual(answer(to: NSURLAuthenticationMethodClientCertificate), .cancelAuthenticationChallenge)
        // Turning the challenge down fails the navigation, which must not replace the reason.
        viewModel.webView(
            viewModel.webView,
            didFailProvisionalNavigation: nil,
            withError: URLError(.secureConnectionFailed)
        )

        guard case .clientCertificateRequired = viewModel.loadFailure else {
            return XCTFail("the page did not say that a certificate is needed")
        }
        XCTAssertFalse(viewModel.isResolved)
    }

    func testCertificateGivenAfterwardsIsPresentedOnTheNextTry() throws {
        _ = answer(to: NSURLAuthenticationMethodClientCertificate)

        viewModel.security.clientCertificate = try HAClientCertificate(
            pkcs12: ClientCertificateFixture.pkcs12,
            password: ClientCertificateFixture.password
        )
        viewModel.refresh()
        viewModel.webView.stopLoading()

        XCTAssertNil(viewModel.loadFailure)
        XCTAssertEqual(answer(to: NSURLAuthenticationMethodClientCertificate), .useCredential)
    }

    func testOtherChallengesAreAnsweredFromTheSecuritySettings() {
        XCTAssertEqual(answer(to: NSURLAuthenticationMethodServerTrust), .performDefaultHandling)
        XCTAssertNil(viewModel.loadFailure)
    }

    /// The user can only be asked whether to trust a certificate that is at hand.
    func testUntrustedServerIsReportedWithItsCertificate() throws {
        let server = try HAClientCertificate(
            pkcs12: ClientCertificateFixture.pkcs12,
            password: ClientCertificateFixture.password
        ).certificate
        let trust = try TestChallenge.serverTrust(presenting: server)
        viewModel.webView(viewModel.webView, didStartProvisionalNavigation: nil)

        var disposition: URLSession.AuthChallengeDisposition?
        viewModel.webView(
            viewModel.webView,
            didReceive: TestChallenge.make(method: NSURLAuthenticationMethodServerTrust, trust: trust)
        ) { result, _ in disposition = result }
        viewModel.webView(
            viewModel.webView,
            didFailProvisionalNavigation: nil,
            withError: URLError(.serverCertificateUntrusted)
        )

        XCTAssertEqual(disposition, .performDefaultHandling)
        guard case let .serverCertificateUntrusted(carried) = viewModel.loadFailure else {
            return XCTFail("the page did not say that the server is not trusted")
        }
        XCTAssertTrue(carried === trust)
    }

    func testServerTheUserChoseToTrustLoads() throws {
        let server = try HAClientCertificate(
            pkcs12: ClientCertificateFixture.pkcs12,
            password: ClientCertificateFixture.password
        ).certificate
        let exception = try XCTUnwrap(HAServerTrustException(trust: TestChallenge.serverTrust(presenting: server)))
        viewModel.security.serverTrustExceptions = [exception]

        var disposition: URLSession.AuthChallengeDisposition?
        try viewModel.webView(
            viewModel.webView,
            didReceive: TestChallenge.make(
                method: NSURLAuthenticationMethodServerTrust,
                trust: TestChallenge.serverTrust(presenting: server)
            )
        ) { result, _ in disposition = result }

        XCTAssertEqual(disposition, .useCredential)
    }

    /// An app with its own handling keeps the last word, on every challenge.
    func testChallengeHandlerTakesPrecedenceOverTheSecuritySettings() {
        viewModel.challengeHandler = { _ in (.rejectProtectionSpace, nil) }

        XCTAssertEqual(answer(to: NSURLAuthenticationMethodClientCertificate), .rejectProtectionSpace)
        XCTAssertNil(viewModel.loadFailure)
    }

    // MARK: - New windows

    func testLinkAskingForANewWindowIsHandedOver() throws {
        var opened: [URL] = []
        viewModel.onOpenExternalURL = { opened.append($0) }
        let link = try XCTUnwrap(URL(string: "https://www.home-assistant.io/docs/"))
        // Never released, like `FakeNavigationAction`.
        let features = WKWindowFeatures()
        _ = Unmanaged.passRetained(features)

        let created = viewModel.webView(
            viewModel.webView,
            createWebViewWith: WKWebViewConfiguration(),
            for: FakeNavigationAction(url: link),
            windowFeatures: features
        )

        XCTAssertNil(created)
        XCTAssertEqual(opened, [link])
    }

    // MARK: - A subclass's own idea of the callback

    private final class AnySchemeViewModel: HALoginViewModel {
        override func isCallback(_ url: URL) -> Bool {
            url.scheme?.hasPrefix("example") == true
        }
    }

    func testSubclassDecidesWhatTheCallbackIs() async throws {
        let viewModel = try AnySchemeViewModel(request: HAAuthorizationRequest(
            serverURL: XCTUnwrap(URL(string: "http://127.0.0.1:9")),
            client: client
        ))
        var decision: WKNavigationActionPolicy?

        try viewModel.webView(
            viewModel.webView,
            decidePolicyFor: FakeNavigationAction(url: XCTUnwrap(URL(string: "example-dev://anything"))),
            decisionHandler: { decision = $0 }
        )

        XCTAssertEqual(decision, .cancel)
        XCTAssertTrue(viewModel.isResolved)
    }
}
#endif
