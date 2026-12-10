import Foundation
@testable import HAAuthKit
import XCTest

extension HAAuthClient {
    static let test = HAAuthClient(clientID: "https://example.com/app", redirectURI: "example://auth-callback")
}

extension HATokenInfo {
    static func test(
        accessToken: String = "AccessToken",
        refreshToken: String = "RefreshToken",
        expiresIn: TimeInterval = 1800
    ) -> HATokenInfo {
        HATokenInfo(
            accessToken: accessToken,
            refreshToken: refreshToken,
            expiration: Date(timeIntervalSinceNow: expiresIn)
        )
    }
}

extension URL {
    static let testServer = URL(string: "http://127.0.0.1:9")!
}

extension HAAuthError {
    /// What Home Assistant answers for a refresh token it no longer has.
    static let invalidGrant = HAAuthError.serverError(statusCode: 400, errorCode: "invalid_grant", error: nil)
}

/// The error `expression` throws; fails the test when it throws none.
func assertThrows(
    file: StaticString = #filePath,
    line: UInt = #line,
    _ expression: () async throws -> some Any
) async -> Error? {
    do {
        let value = try await expression()
        XCTFail("expected an error, got \(value)", file: file, line: line)
        return nil
    } catch {
        return error
    }
}
