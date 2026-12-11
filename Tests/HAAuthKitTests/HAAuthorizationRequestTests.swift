import HAAuthKit
import XCTest

final class HAAuthorizationRequestTests: XCTestCase {
    private func queryItems(of url: URL) -> [String: String] {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    }

    func testLoginPageAddress() throws {
        let request = try HAAuthorizationRequest(
            serverURL: XCTUnwrap(URL(string: "http://homeassistant.local:8123")),
            client: .test
        )

        XCTAssertEqual(request.url.scheme, "http")
        XCTAssertEqual(request.url.host, "homeassistant.local")
        XCTAssertEqual(request.url.port, 8123)
        XCTAssertEqual(request.url.path, "/auth/authorize")
        XCTAssertEqual(queryItems(of: request.url), [
            "response_type": "code",
            "client_id": "https://example.com/app",
            "redirect_uri": "example://auth-callback",
        ])
        XCTAssertNil(request.state)
        XCTAssertEqual(request.client, .test)
    }

    func testPathQueryAndFragmentOfTheServerAddressAreDropped() throws {
        let request = try HAAuthorizationRequest(
            serverURL: XCTUnwrap(URL(string: "https://example.org/lovelace/0?edit=1#top")),
            client: .test
        )

        XCTAssertEqual(request.serverURL, URL(string: "https://example.org"))
        XCTAssertEqual(request.url.path, "/auth/authorize")
        XCTAssertNil(queryItems(of: request.url)["edit"])
        XCTAssertNil(request.url.fragment)
    }

    func testStateIsSentWhenGiven() throws {
        let request = try HAAuthorizationRequest(serverURL: .testServer, client: .test, state: "abc 123")

        XCTAssertEqual(request.state, "abc 123")
        XCTAssertEqual(queryItems(of: request.url)["state"], "abc 123")
    }

    func testAddressWithoutAHostIsRefused() throws {
        for address in ["mailto:someone@example.com", "http://", "/just/a/path"] {
            let url = try XCTUnwrap(URL(string: address))

            XCTAssertThrowsError(try HAAuthorizationRequest(serverURL: url, client: .test)) { error in
                XCTAssertEqual(error as? HAAuthorizationError, .invalidServerURL)
            }
        }
    }

    func testAddressBuiltByTheAppIsTakenAsItIs() throws {
        let url = try XCTUnwrap(URL(string: "https://example.org/ha/auth/authorize?response_type=code"))
        let serverURL = try XCTUnwrap(URL(string: "https://example.org/ha"))

        let request = HAAuthorizationRequest(url: url, serverURL: serverURL, client: .test, state: "abc")

        XCTAssertEqual(request.url, url)
        XCTAssertEqual(request.serverURL, serverURL)
        XCTAssertEqual(request.client, .test)
        XCTAssertEqual(request.state, "abc")
    }
}
