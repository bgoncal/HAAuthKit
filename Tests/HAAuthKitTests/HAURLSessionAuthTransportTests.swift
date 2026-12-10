import HAAuthKit
import XCTest

final class HAURLSessionAuthTransportTests: XCTestCase {
    private func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return configuration
    }

    private func request(_ path: String) throws -> URLRequest {
        try URLRequest(url: XCTUnwrap(URL(string: "https://stub.invalid/\(path)")))
    }

    override func tearDown() {
        StubProtocol.reset()
        super.tearDown()
    }

    func testReturnsTheAnswerWhateverItsStatus() async throws {
        StubProtocol.answer = .http(statusCode: 403, body: Data("Forbidden".utf8))
        let transport = HAURLSessionAuthTransport(configuration: configuration())

        let (data, response) = try await transport.data(for: request("auth/token"))

        XCTAssertEqual(response.statusCode, 403)
        XCTAssertEqual(String(data: data, encoding: .utf8), "Forbidden")
    }

    func testAnswerThatIsNotHTTPIsAFailure() async throws {
        StubProtocol.answer = .notHTTP
        let transport = HAURLSessionAuthTransport(configuration: configuration())

        let request = try request("auth/token")
        let error = await assertThrows { try await transport.data(for: request) }

        XCTAssertEqual((error as? URLError)?.code, .badServerResponse)
    }

    func testChallengesGoToTheHandler() async throws {
        StubProtocol.answer = .challengeThenHTTP(statusCode: 200, body: Data("ok".utf8))
        let challenged = expectation(description: "challenge handled")
        let transport = HAURLSessionAuthTransport(configuration: configuration()) { challenge in
            XCTAssertEqual(challenge.protectionSpace.host, "stub.invalid")
            challenged.fulfill()
            return (.performDefaultHandling, nil)
        }

        let (data, response) = try await transport.data(for: request("auth/token"))

        await fulfillment(of: [challenged], timeout: 10)
        XCTAssertEqual(response.statusCode, 200)
        XCTAssertEqual(String(data: data, encoding: .utf8), "ok")
    }
}
