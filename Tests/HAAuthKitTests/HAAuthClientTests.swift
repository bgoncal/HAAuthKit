import HAAuthKit
import XCTest

final class HAAuthClientTests: XCTestCase {
    func testCallbackSchemeComesFromTheRedirectURI() {
        XCTAssertEqual(HAAuthClient.test.callbackScheme, "example")
        XCTAssertNil(HAAuthClient(clientID: "https://example.com", redirectURI: "").callbackScheme)
    }

    func testRecognizesItsRedirectURI() throws {
        let client = HAAuthClient.test

        XCTAssertTrue(try client.isCallback(XCTUnwrap(URL(string: "example://auth-callback?code=abc"))))
        XCTAssertTrue(try client.isCallback(XCTUnwrap(URL(string: "EXAMPLE://Auth-Callback/?code=abc"))))
    }

    func testOtherAddressesAreNotTheCallback() throws {
        let client = HAAuthClient.test

        XCTAssertFalse(try client.isCallback(XCTUnwrap(URL(string: "example://somewhere-else?code=abc"))))
        XCTAssertFalse(try client.isCallback(XCTUnwrap(URL(string: "example-dev://auth-callback?code=abc"))))
        XCTAssertFalse(try client.isCallback(XCTUnwrap(URL(string: "example://auth-callback/more?code=abc"))))
        XCTAssertFalse(try client.isCallback(XCTUnwrap(URL(string: "http://127.0.0.1:9/auth/authorize"))))
    }

    /// A web redirect URI shares its scheme with every page of the login, so the whole address counts.
    func testWebRedirectURIMatchesOnlyItsOwnAddress() throws {
        let client = HAAuthClient(clientID: "https://example.com", redirectURI: "https://example.com:8443/callback")

        XCTAssertTrue(try client.isCallback(XCTUnwrap(URL(string: "https://example.com:8443/callback?code=abc"))))
        XCTAssertFalse(try client.isCallback(XCTUnwrap(URL(string: "https://example.com/callback?code=abc"))))
        XCTAssertFalse(try client.isCallback(XCTUnwrap(URL(string: "https://example.com:8443/auth/authorize"))))
    }

    func testClientWithoutARedirectSchemeRecognizesNothing() throws {
        let client = HAAuthClient(clientID: "https://example.com", redirectURI: "auth-callback")

        XCTAssertFalse(try client.isCallback(XCTUnwrap(URL(string: "example://auth-callback?code=abc"))))
    }
}
