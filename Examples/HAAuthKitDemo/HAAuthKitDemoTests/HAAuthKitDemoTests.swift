import Foundation
import HAAuthKit
@testable import HAAuthKitDemo
import HAAuthKitUI
import XCTest

final class HAAuthKitDemoTests: XCTestCase {
    /// The demo's redirect URI is on its client ID's host, which is what lets Home Assistant accept
    /// it without a web page behind it; the login web view has to recognize it as the callback.
    func testTheDemoClientRecognizesItsOwnCallback() throws {
        let callback = try XCTUnwrap(URL(string: "https://github.com/bgoncal/HAAuthKit/auth-callback?code=abc"))
        let loginPage = try XCTUnwrap(URL(string: "https://github.com/bgoncal/HAAuthKit"))

        XCTAssertTrue(DemoSession.client.isCallback(callback))
        XCTAssertFalse(DemoSession.client.isCallback(loginPage))
        XCTAssertEqual(try HAAuthorizationCallback(url: callback).code, "abc")
    }

    @MainActor
    func testANewSessionStartsSignedOut() throws {
        let suiteName = "HAAuthKitDemoTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let session = DemoSession(defaults: defaults)

        XCTAssertFalse(session.isSignedIn)
        XCTAssertNil(session.login)

        session.serverAddress = "http://127.0.0.1:9"
        session.startLogin()

        XCTAssertEqual(session.login?.request.serverURL.absoluteString, "http://127.0.0.1:9")
    }
}
