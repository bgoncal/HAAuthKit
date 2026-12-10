import HAAuthKit
import XCTest

final class HATokenInfoTests: XCTestCase {
    func testSameTokensAreEqualWhateverTheExpiration() {
        let token = HATokenInfo.test(expiresIn: 1800)
        var later = token
        later.expiration = .distantPast

        XCTAssertEqual(token, later)
        XCTAssertNotEqual(token, .test(accessToken: "Other"))
        XCTAssertNotEqual(token, .test(refreshToken: "Other"))
    }

    func testExpiresAMinuteEarly() {
        let now = Date()
        let token = HATokenInfo(accessToken: "a", refreshToken: "r", expiration: now.addingTimeInterval(90))

        XCTAssertFalse(token.isExpired(at: now))
        XCTAssertTrue(token.isExpired(at: now.addingTimeInterval(30)))
        XCTAssertFalse(token.isExpired(at: now.addingTimeInterval(30), leeway: 0))
        XCTAssertTrue(token.isExpired(at: now.addingTimeInterval(90), leeway: 0))
        XCTAssertFalse(HATokenInfo.test().isExpired())
    }

    /// Apps keep this value in their own stores, so its coded form must not drift.
    func testCodedFormIsStable() throws {
        let token = HATokenInfo(
            accessToken: "a",
            refreshToken: "r",
            expiration: Date(timeIntervalSinceReferenceDate: 1000)
        )

        let data = try JSONEncoder().encode(token)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(Set(object.keys), ["accessToken", "refreshToken", "expiration"])
        XCTAssertEqual(object["accessToken"] as? String, "a")
        XCTAssertEqual(object["refreshToken"] as? String, "r")
        XCTAssertEqual(object["expiration"] as? Double, 1000)

        let decoded = try JSONDecoder().decode(HATokenInfo.self, from: data)
        XCTAssertEqual(decoded, token)
        XCTAssertEqual(decoded.expiration, token.expiration)
    }
}
