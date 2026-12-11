import HAAuthKit
import XCTest

final class HAOAuthErrorCodeTests: XCTestCase {
    func testKnownReasonsHaveNames() {
        XCTAssertEqual(HAOAuthErrorCode(rawValue: "invalid_request"), .invalidRequest)
        XCTAssertEqual(HAOAuthErrorCode(rawValue: "invalid_grant"), .invalidGrant)
        XCTAssertEqual(HAOAuthErrorCode(rawValue: "access_denied"), .accessDenied)
        XCTAssertEqual(HAOAuthErrorCode(rawValue: "unsupported_grant_type"), .unsupportedGrantType)
    }

    /// A server may add reasons, and one this version has no name for must not be lost.
    func testOtherReasonsAreKeptAsTheyWereSpelled() {
        XCTAssertEqual(HAOAuthErrorCode(rawValue: "server_error"), .unknown("server_error"))
        XCTAssertEqual(HAOAuthErrorCode(rawValue: "server_error").rawValue, "server_error")
    }

    func testReasonsSpellBackAsTheServerSentThem() {
        for rawValue in ["invalid_request", "invalid_grant", "access_denied", "unsupported_grant_type"] {
            XCTAssertEqual(HAOAuthErrorCode(rawValue: rawValue).rawValue, rawValue)
        }
    }

    func testRefusalExposesItsReason() {
        XCTAssertEqual(HAAuthError.invalidGrant.code, .invalidGrant)
        XCTAssertNil(HAAuthError.serverError(statusCode: 403, errorCode: nil, error: "Forbidden").code)
        XCTAssertNil(HAAuthError.emptyResponse(statusCode: 401).code)
        XCTAssertNil(HAAuthError.invalidTokenResponse.code)
    }
}
