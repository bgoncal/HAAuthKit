import HAAuthKit
import XCTest

final class HAAuthErrorTests: XCTestCase {
    func testRefusalsOfTheCredentialsRequireReauthentication() {
        for statusCode in 400 ... 403 {
            XCTAssertTrue(
                HAAuthError.serverError(statusCode: statusCode, errorCode: nil, error: nil)
                    .shouldRequireReauthentication
            )
        }
    }

    func testOtherFailuresDoNot() {
        XCTAssertFalse(
            HAAuthError.serverError(statusCode: 404, errorCode: nil, error: nil)
                .shouldRequireReauthentication
        )
        XCTAssertFalse(
            HAAuthError.serverError(statusCode: 500, errorCode: nil, error: nil)
                .shouldRequireReauthentication
        )
        // Nothing in the answer means it is not Home Assistant speaking about the credentials.
        XCTAssertFalse(HAAuthError.emptyResponse(statusCode: 401).shouldRequireReauthentication)
        XCTAssertFalse(HAAuthError.invalidTokenResponse.shouldRequireReauthentication)
    }

    func testStatusCode() {
        XCTAssertEqual(HAAuthError.invalidGrant.statusCode, 400)
        XCTAssertEqual(HAAuthError.emptyResponse(statusCode: 502).statusCode, 502)
        XCTAssertEqual(HAAuthError.invalidTokenResponse.statusCode, 200)
    }

    func testDescription() {
        XCTAssertEqual(
            HAAuthError.serverError(statusCode: 400, errorCode: "invalid_grant", error: "Gone").errorDescription,
            "400, invalid_grant, Gone"
        )
        XCTAssertEqual(HAAuthError.serverError(statusCode: 403, errorCode: nil, error: nil).errorDescription, "403")
        XCTAssertEqual(HAAuthError.emptyResponse(statusCode: 502).errorDescription, "502")
        XCTAssertNotNil(HAAuthError.invalidTokenResponse.errorDescription)
    }
}
