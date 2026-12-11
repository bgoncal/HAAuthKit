#if canImport(WebKit)
import HAAuthKit
import HAAuthKitUI
import SwiftUI
import WebKit
import XCTest

@MainActor
final class HALoginViewTests: XCTestCase {
    #if canImport(UIKit)
    private typealias HostingController = UIHostingController
    #else
    private typealias HostingController = NSHostingController
    #endif

    /// Counts the page loads the web view began, since a page that cannot be reached leaves no
    /// other trace on it.
    private final class LoadCountingViewModel: HALoginViewModel {
        private(set) var startedLoads = 0

        override func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            startedLoads += 1
            super.webView(webView, didStartProvisionalNavigation: navigation)
        }
    }

    private func makeViewModel() throws -> LoadCountingViewModel {
        try LoadCountingViewModel(request: HAAuthorizationRequest(
            serverURL: XCTUnwrap(URL(string: "http://127.0.0.1:9")),
            client: HAAuthClient(clientID: "https://example.com/app", redirectURI: "example://auth-callback")
        ))
    }

    /// Puts the view on screen long enough for SwiftUI to build it and run its `onAppear`.
    private func show(_ view: some View) async throws -> AnyObject {
        let controller = HostingController(rootView: view)
        #if canImport(UIKit)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = controller
        window.isHidden = false
        controller.view.layoutIfNeeded()
        #else
        let window = NSWindow(contentViewController: controller)
        window.setContentSize(NSSize(width: 390, height: 844))
        window.orderFrontRegardless()
        controller.view.layoutSubtreeIfNeeded()
        #endif
        try await Task.sleep(nanoseconds: 100_000_000)
        return window
    }

    func testAppearingStartsTheLoginAndOpensNewWindowsInTheBrowser() async throws {
        let viewModel = try makeViewModel()

        let window = try await show(HALoginView(viewModel: viewModel))

        let deadline = Date(timeIntervalSinceNow: 10)
        while viewModel.startedLoads == 0, Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }

        XCTAssertEqual(viewModel.startedLoads, 1)
        XCTAssertNotNil(viewModel.onOpenExternalURL)
        XCTAssertNotNil(viewModel.webView.superview)
        viewModel.webView.stopLoading()
        _ = window
    }

    func testAHandlerForNewWindowsThatIsAlreadySetIsKept() async throws {
        let viewModel = try makeViewModel()
        var opened: [URL] = []
        viewModel.onOpenExternalURL = { opened.append($0) }

        let window = try await show(HALoginView(viewModel: viewModel))
        try viewModel.onOpenExternalURL?(XCTUnwrap(URL(string: "https://www.home-assistant.io")))

        XCTAssertEqual(opened.count, 1)
        viewModel.webView.stopLoading()
        _ = window
    }

    /// The page says why it is empty and offers another try, instead of staying blank. The failure is
    /// handed to the view model as WebKit would, so the test does not depend on how the machine it
    /// runs on treats a connection nobody answers.
    func testAPageThatCannotBeLoadedIsReportedOnThePage() async throws {
        let viewModel = try makeViewModel()

        let window = try await show(HALoginView(viewModel: viewModel))
        viewModel.webView.stopLoading()
        try await Task.sleep(nanoseconds: 100_000_000)
        viewModel.webView(viewModel.webView, didStartProvisionalNavigation: nil)
        viewModel.webView(
            viewModel.webView,
            didFailProvisionalNavigation: nil,
            withError: URLError(.cannotConnectToHost)
        )
        // Long enough for the page to draw its explanation.
        try await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertEqual((viewModel.loadError as? URLError)?.code, .cannotConnectToHost)
        guard case .serverUnreachable = viewModel.loadFailure else {
            return XCTFail("a server that was not reached")
        }
        XCTAssertFalse(viewModel.isResolved)
        _ = window
    }

    /// What to do about a failure can be the app's to offer, such as choosing a client certificate.
    func testTheAppCanOfferAWayForwardForAFailure() async throws {
        let viewModel = try makeViewModel()
        var offeredFor: [String] = []

        let window = try await show(HALoginView(viewModel: viewModel) { failure in
            let _ = offeredFor.append(failure.localizedDescription)
            Button("Choose Certificate…") {}
        })
        viewModel.webView.stopLoading()
        try await Task.sleep(nanoseconds: 100_000_000)
        viewModel.webView(viewModel.webView, didStartProvisionalNavigation: nil)
        viewModel.webView(
            viewModel.webView,
            didFailProvisionalNavigation: nil,
            withError: URLError(.clientCertificateRequired)
        )
        try await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertEqual(offeredFor.last, HAAuthFailure.clientCertificateRequired.localizedDescription)
        _ = window
    }

    func testTheWebViewAloneDoesNotStartTheLogin() async throws {
        let viewModel = try makeViewModel()

        let window = try await show(HALoginWebView(viewModel: viewModel))

        XCTAssertEqual(viewModel.startedLoads, 0)
        XCTAssertNotNil(viewModel.webView.superview)
        _ = window
    }
}
#endif
