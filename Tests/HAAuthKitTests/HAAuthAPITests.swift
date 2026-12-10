import HAAuthKit
import XCTest

final class HAAuthAPITests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 5000)

    private func api(_ transport: MockTransport) -> HAAuthAPI {
        HAAuthAPI(client: .test, transport: transport, now: { [now] in now })
    }

    // MARK: - Exchanging the code

    func testExchangesTheAuthorizationCode() async throws {
        let transport = MockTransport { _ in
            MockTransport.json(["access_token": "Access", "refresh_token": "Refresh", "expires_in": 1800])
        }

        let token = try await api(transport).token(authorizationCode: "code 1/2", serverURL: .testServer)

        XCTAssertEqual(token.accessToken, "Access")
        XCTAssertEqual(token.refreshToken, "Refresh")
        XCTAssertEqual(token.expiration, now.addingTimeInterval(1800))

        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "http://127.0.0.1:9/auth/token")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(
            request.value(forHTTPHeaderField: "Content-Type"),
            "application/x-www-form-urlencoded; charset=utf-8"
        )
        XCTAssertEqual(transport.lastForm, [
            "client_id": "https://example.com/app",
            "grant_type": "authorization_code",
            "code": "code 1/2",
        ])
    }

    /// Whatever a value contains, it must not be able to add a field to the form.
    func testFormValuesAreEscaped() async throws {
        let transport = MockTransport { _ in
            MockTransport.json(["access_token": "Access", "refresh_token": "Refresh", "expires_in": 1800])
        }

        _ = try await api(transport).token(authorizationCode: "a&b=c+d", serverURL: .testServer)

        let body = try XCTUnwrap(transport.requests.first?.httpBody.flatMap { String(data: $0, encoding: .utf8) })
        XCTAssertEqual(
            body,
            "client_id=https%3A%2F%2Fexample.com%2Fapp&code=a%26b%3Dc%2Bd&grant_type=authorization_code"
        )
    }

    func testServerAddressWithAPathKeepsIt() async throws {
        let transport = MockTransport { _ in
            MockTransport.json(["access_token": "Access", "refresh_token": "Refresh", "expires_in": 1800])
        }

        _ = try await api(transport).token(
            authorizationCode: "code",
            serverURL: XCTUnwrap(URL(string: "https://example.org/ha"))
        )

        XCTAssertEqual(transport.requests.first?.url?.absoluteString, "https://example.org/ha/auth/token")
    }

    func testExchangeAnswerWithoutARefreshTokenIsNotAToken() async {
        let transport = MockTransport { _ in MockTransport.json(["access_token": "Access", "expires_in": 1800]) }

        let api = api(transport)
        let error = await assertThrows { try await api.token(authorizationCode: "c", serverURL: .testServer) }

        XCTAssertEqual(error as? HAAuthError, .invalidTokenResponse)
    }

    func testSuccessWithSomethingElseThanATokenIsRefused() async {
        let transport = MockTransport { _ in (200, Data("<html>".utf8)) }

        let api = api(transport)
        let error = await assertThrows { try await api.token(authorizationCode: "c", serverURL: .testServer) }

        XCTAssertEqual(error as? HAAuthError, .invalidTokenResponse)
    }

    // MARK: - Refreshing

    func testRefreshKeepsTheRefreshTokenWhenTheAnswerNamesNone() async throws {
        let transport = MockTransport { _ in MockTransport.json(["access_token": "New", "expires_in": 600]) }

        let token = try await api(transport).refresh(.test(refreshToken: "Stored"), serverURL: .testServer)

        XCTAssertEqual(token.accessToken, "New")
        XCTAssertEqual(token.refreshToken, "Stored")
        XCTAssertEqual(token.expiration, now.addingTimeInterval(600))
        XCTAssertEqual(transport.lastForm, [
            "client_id": "https://example.com/app",
            "grant_type": "refresh_token",
            "refresh_token": "Stored",
        ])
    }

    /// The server may answer a refresh with the refresh token to use next (RFC 6749 section 6).
    func testRefreshTakesTheRefreshTokenTheAnswerNames() async throws {
        let transport = MockTransport { _ in
            MockTransport.json(["access_token": "New", "refresh_token": "Rotated", "expires_in": 600.5])
        }

        let token = try await api(transport).refresh(.test(refreshToken: "Stored"), serverURL: .testServer)

        XCTAssertEqual(token.refreshToken, "Rotated")
        XCTAssertEqual(token.expiration, now.addingTimeInterval(600.5))
    }

    // MARK: - Refusals

    func testRefusalCarriesTheServersReason() async {
        let transport = MockTransport { _ in
            MockTransport.json(["error": "invalid_grant", "error_description": "Gone"], statusCode: 400)
        }

        let api = api(transport)
        let error = await assertThrows { try await api.refresh(.test(), serverURL: .testServer) }

        XCTAssertEqual(
            error as? HAAuthError,
            .serverError(statusCode: 400, errorCode: "invalid_grant", error: "Gone")
        )
    }

    func testRefusalThatIsNotJSONCarriesItsText() async {
        let transport = MockTransport { _ in (403, Data("Forbidden".utf8)) }

        let api = api(transport)
        let error = await assertThrows { try await api.refresh(.test(), serverURL: .testServer) }

        XCTAssertEqual(error as? HAAuthError, .serverError(statusCode: 403, errorCode: nil, error: "Forbidden"))
    }

    func testRefusalWithoutAnAnswerSaysNothingAboutTheCredentials() async {
        let transport = MockTransport { _ in (401, Data()) }

        let api = api(transport)
        let error = await assertThrows { try await api.refresh(.test(), serverURL: .testServer) }

        XCTAssertEqual(error as? HAAuthError, .emptyResponse(statusCode: 401))
    }

    func testTransportFailureIsPassedOn() async {
        let transport = MockTransport { _ in throw URLError(.notConnectedToInternet) }

        let api = api(transport)
        let error = await assertThrows { try await api.refresh(.test(), serverURL: .testServer) }

        XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet)
    }

    // MARK: - Revoking

    func testRevokeSendsTheRefreshToken() async {
        let transport = MockTransport()

        await api(transport).revoke(refreshToken: "Stored", serverURL: .testServer)

        XCTAssertEqual(transport.requests.first?.url?.absoluteString, "http://127.0.0.1:9/auth/token")
        XCTAssertEqual(transport.lastForm, ["action": "revoke", "token": "Stored"])
    }

    func testRevokeWithoutARefreshTokenSendsNothing() async {
        let transport = MockTransport()

        await api(transport).revoke(refreshToken: "", serverURL: .testServer)

        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testRevokeSettlesWhenTheServerCannotBeReached() async {
        let transport = MockTransport { _ in throw URLError(.timedOut) }

        await api(transport).revoke(refreshToken: "Stored", serverURL: .testServer)

        XCTAssertEqual(transport.requests.count, 1)
    }

    func testDefaultsToItsOwnSessionAndTheSystemClock() {
        let api = HAAuthAPI(client: .test)

        XCTAssertTrue(api.transport is HAURLSessionAuthTransport)
        XCTAssertEqual(api.client, .test)
    }
}
