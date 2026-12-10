import HAAuthKit
import XCTest

final class HAAuthorizationCallbackTests: XCTestCase {
    func testReadsTheCode() throws {
        let url = try XCTUnwrap(URL(string: "example://auth-callback?code=abc123&state=xyz"))

        let callback = try HAAuthorizationCallback(url: url)

        XCTAssertEqual(callback.code, "abc123")
        XCTAssertEqual(callback.state, "xyz")
        XCTAssertEqual(callback.url, url)
    }

    func testAnswerWithoutACodeIsRefused() throws {
        for address in ["example://auth-callback", "example://auth-callback?code=", "example://auth-callback?error=x"] {
            XCTAssertThrowsError(try HAAuthorizationCallback(url: XCTUnwrap(URL(string: address)))) { error in
                XCTAssertEqual(error as? HAAuthorizationError, .missingAuthorizationCode)
            }
        }
    }

    func testStateIsCheckedWhenExpected() throws {
        let url = try XCTUnwrap(URL(string: "example://auth-callback?code=abc123&state=xyz"))

        XCTAssertEqual(try HAAuthorizationCallback(url: url, expectedState: "xyz").code, "abc123")
        XCTAssertThrowsError(try HAAuthorizationCallback(url: url, expectedState: "other")) { error in
            XCTAssertEqual(error as? HAAuthorizationError, .stateMismatch)
        }
    }

    func testErrorsDescribeThemselves() {
        let errors: [HAAuthorizationError] = [.invalidServerURL, .missingAuthorizationCode, .stateMismatch]

        XCTAssertEqual(Set(errors.compactMap(\.errorDescription)).count, errors.count)
    }
}
