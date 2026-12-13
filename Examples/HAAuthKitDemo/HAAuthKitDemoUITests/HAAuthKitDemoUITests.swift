import XCTest

/// Drives the demo against a real Home Assistant: logs in through the web page, checks that a signed
/// request works, that the session survives a relaunch, that a refresh works, and that signing out
/// ends it.
///
/// Needs an instance started from the Home Assistant app's E2E fixture, at `DEMO_HOME_ASSISTANT_URL`
/// (default `http://localhost:8123`). `xcodebuild` forwards `TEST_RUNNER_`-prefixed variables.
final class HAAuthKitDemoUITests: XCTestCase {
    private enum Instance {
        static let url = value("DEMO_HOME_ASSISTANT_URL", default: "http://localhost:8123")
        static let username = value("DEMO_HOME_ASSISTANT_USERNAME", default: "citest")
        static let password = value("DEMO_HOME_ASSISTANT_PASSWORD", default: "h7jk99&U")
        static let locationName = value("DEMO_HOME_ASSISTANT_LOCATION_NAME", default: "HAAuthKit Demo Fixture")
        /// The same instance behind a proxy that asks for a client certificate, with a certificate of
        /// its own that the simulator does not trust. Empty skips the test that needs it.
        static let mutualTLSURL = value("DEMO_MTLS_URL", default: "")
        static let clientCertificateFile = value("DEMO_CLIENT_CERTIFICATE_FILE", default: "")
        static let clientCertificatePassword = value("DEMO_CLIENT_CERTIFICATE_PASSWORD", default: "e2ep12pass")

        private static func value(_ key: String, default fallback: String) -> String {
            let value = ProcessInfo.processInfo.environment[key] ?? ""
            return value.isEmpty ? fallback : value
        }
    }

    private let timeout: TimeInterval = 60

    /// The row showing the name the server reports. A labeled row is one element whose value is the
    /// name, so it is found by what it says rather than as a text of its own.
    @MainActor
    private func serverName(in app: XCUIApplication) -> XCUIElement {
        let showsName = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", Instance.locationName, Instance.locationName)
        return app.descendants(matching: .any).matching(showsName).firstMatch
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// Home Assistant's own login form, in the web view.
    @MainActor
    private func fillInTheLoginPage(of app: XCUIApplication) {
        let webView = app.webViews.firstMatch
        let username = webView.textFields.firstMatch
        XCTAssertTrue(username.waitForExistence(timeout: timeout), "The login page did not load")
        username.tap()
        username.typeText(Instance.username)
        let password = webView.secureTextFields.firstMatch
        XCTAssertTrue(password.waitForExistence(timeout: timeout), "The login page has no password field")
        password.tap()
        password.typeText(Instance.password)
        // Return submits the form; its button renders inside a shadow root and cannot be tapped.
        password.typeText("\n")
    }

    @MainActor
    func testLogsInKeepsTheSessionAcrossLaunchesRefreshesAndSignsOut() throws {
        let app = XCUIApplication()
        // The argument domain overrides the stored address, which saves typing it.
        app.launchArguments = ["-serverAddress", Instance.url]
        app.launch()

        // Logging in through Home Assistant's own page.
        let logIn = app.buttons["log-in"]
        XCTAssertTrue(logIn.waitForExistence(timeout: timeout), "The demo did not start logged out")
        logIn.tap()

        fillInTheLoginPage(of: app)

        // Signed in, and a request signed with the token got an answer.
        let signOut = app.buttons["sign-out"]
        XCTAssertTrue(signOut.waitForExistence(timeout: timeout), "Logging in did not end in a session")
        XCTAssertTrue(
            serverName(in: app).waitForExistence(timeout: timeout),
            "The server's details did not load"
        )

        // A refresh the user asks for.
        app.buttons["refresh-token"].tap()
        app.buttons["reload-details"].tap()
        XCTAssertTrue(serverName(in: app).waitForExistence(timeout: timeout))
        XCTAssertFalse(app.staticTexts["message"].exists, "Refreshing or reloading reported a problem")

        // The tokens are in the Keychain, so a new launch is still signed in.
        app.terminate()
        app.launch()
        XCTAssertTrue(signOut.waitForExistence(timeout: timeout), "The session did not survive a relaunch")
        XCTAssertTrue(
            serverName(in: app).waitForExistence(timeout: timeout),
            "The restored session could not sign a request"
        )

        // Signing out ends it, for this launch and the next.
        signOut.tap()
        XCTAssertTrue(logIn.waitForExistence(timeout: timeout), "Signing out did not end the session")
        app.terminate()
        app.launch()
        XCTAssertTrue(logIn.waitForExistence(timeout: timeout), "The signed-out state did not survive a relaunch")
    }

    /// Nobody answers at this address, so the login page says so and offers another try rather than
    /// staying blank, and cancelling leads back to where the address is typed.
    @MainActor
    func testALoginPageThatCannotBeLoadedIsExplained() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-serverAddress", "http://127.0.0.1:9"]
        app.launch()

        let logIn = app.buttons["log-in"]
        XCTAssertTrue(logIn.waitForExistence(timeout: timeout), "The demo did not start logged out")
        logIn.tap()

        XCTAssertTrue(app.buttons["Try Again"].waitForExistence(timeout: timeout), "The failure was not shown")
        XCTAssertTrue(app.staticTexts["Can’t Load the Login Page"].exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Login page that cannot be loaded"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        app.buttons["Cancel"].tap()
        XCTAssertTrue(logIn.waitForExistence(timeout: timeout), "Cancelling did not close the login")
    }

    /// A server behind a proxy that only lets in clients with a certificate, and whose own
    /// certificate the system does not know: the login page says what is in the way each time, the
    /// user settles it, and the session then works like any other, including after a relaunch.
    @MainActor
    func testLogsInToAServerThatNeedsToBeTrustedAndAsksForAClientCertificate() throws {
        try XCTSkipIf(Instance.mutualTLSURL.isEmpty, "No mutual TLS proxy to test against")

        let app = XCUIApplication()
        app.launchArguments = [
            "-serverAddress", Instance.mutualTLSURL,
            "-clientCertificateFile", Instance.clientCertificateFile,
        ]
        app.launch()

        let logIn = app.buttons["log-in"]
        XCTAssertTrue(logIn.waitForExistence(timeout: timeout), "The demo did not start logged out")
        logIn.tap()

        // The server's certificate is not one the system trusts.
        let trustServer = app.buttons["trust-server"]
        XCTAssertTrue(trustServer.waitForExistence(timeout: timeout), "The untrusted server was not reported")
        trustServer.tap()

        // Trusted now, the server asks who is connecting.
        let chooseCertificate = app.buttons["choose-certificate"]
        XCTAssertTrue(chooseCertificate.waitForExistence(timeout: timeout), "No certificate was asked for")
        chooseCertificate.tap()

        let prompt = app.alerts["Certificate Password"]
        XCTAssertTrue(prompt.waitForExistence(timeout: timeout), "The certificate's password was not asked for")
        let passwordField = prompt.secureTextFields.firstMatch
        passwordField.tap()
        passwordField.typeText(Instance.clientCertificatePassword)
        prompt.buttons["Import"].tap()

        fillInTheLoginPage(of: app)

        // Signed in: the token requests and the demo's own request went through the proxy.
        let signOut = app.buttons["sign-out"]
        XCTAssertTrue(signOut.waitForExistence(timeout: timeout), "Logging in did not end in a session")
        XCTAssertTrue(serverName(in: app).waitForExistence(timeout: timeout), "The server's details did not load")
        app.buttons["refresh-token"].tap()
        app.buttons["reload-details"].tap()
        XCTAssertTrue(serverName(in: app).waitForExistence(timeout: timeout))
        XCTAssertFalse(app.staticTexts["message"].exists, "Refreshing or reloading reported a problem")

        // The certificate and the decision to trust the server are kept with the session.
        app.terminate()
        app.launch()
        XCTAssertTrue(signOut.waitForExistence(timeout: timeout), "The session did not survive a relaunch")
        XCTAssertTrue(
            serverName(in: app).waitForExistence(timeout: timeout),
            "The restored session could not get through the proxy"
        )

        signOut.tap()
        XCTAssertTrue(logIn.waitForExistence(timeout: timeout), "Signing out did not end the session")
    }
}
