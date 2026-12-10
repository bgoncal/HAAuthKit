import HAAuthKit
import XCTest

final class HARefreshTokenHistoryTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var now = Date(timeIntervalSinceReferenceDate: 10000)
    private var history: HARefreshTokenHistory!

    override func setUpWithError() throws {
        try super.setUpWithError()
        suiteName = "HARefreshTokenHistoryTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        history = HARefreshTokenHistory(defaults: defaults, now: { [weak self] in self?.now ?? Date() })
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testNothingIsFlaggedToBeginWith() {
        XCTAssertFalse(history.isAnsweredByAnotherServer("Token", for: "server"))
        XCTAssertFalse(history.isAnsweredByAnotherServer("", for: "server"))
    }

    func testRefusalAloneIsNotAnotherServer() {
        history.recordRefusal(of: "Token", for: "server")

        XCTAssertFalse(history.isAnsweredByAnotherServer("Token", for: "server"))
    }

    func testTokenAcceptedAgainAfterARefusalIsAnsweredByAnotherServer() {
        history.recordRefusal(of: "Token", for: "server")
        history.recordAcceptance(of: "Token", storing: "Token", for: "server")

        XCTAssertTrue(history.isAnsweredByAnotherServer("Token", for: "server"))
    }

    /// The flag follows the session to the token the acceptance left in the store.
    func testRotatedTokenAcceptedAfterARefusalIsFlaggedUnderTheNewToken() {
        history.recordRefusal(of: "Token", for: "server")
        history.recordAcceptance(of: "Token", storing: "Rotated", for: "server")

        XCTAssertTrue(history.isAnsweredByAnotherServer("Rotated", for: "server"))
        XCTAssertFalse(history.isAnsweredByAnotherServer("Token", for: "server"))
    }

    func testAcceptanceWithoutAnEarlierRefusalFlagsNothing() {
        history.recordAcceptance(of: "Token", storing: "Token", for: "server")

        XCTAssertFalse(history.isAnsweredByAnotherServer("Token", for: "server"))
    }

    func testTokenRefusedRightAfterBeingIssuedIsAnsweredByAnotherServer() {
        history.recordIssue(of: "Token", for: "server")
        now += 60
        history.recordRefusal(of: "Token", for: "server")

        XCTAssertTrue(history.isAnsweredByAnotherServer("Token", for: "server"))
    }

    func testTokenRefusedLongAfterBeingIssuedIsNot() {
        history.recordIssue(of: "Token", for: "server")
        now += 61
        history.recordRefusal(of: "Token", for: "server")

        XCTAssertFalse(history.isAnsweredByAnotherServer("Token", for: "server"))
    }

    func testAnotherTokenRefusedRightAfterAnIssueIsNot() {
        history.recordIssue(of: "Token", for: "server")
        history.recordRefusal(of: "Other", for: "server")

        XCTAssertFalse(history.isAnsweredByAnotherServer("Other", for: "server"))
    }

    func testServersAreKeptApart() {
        history.recordRefusal(of: "Token", for: "one")
        history.recordAcceptance(of: "Token", storing: "Token", for: "one")

        XCTAssertFalse(history.isAnsweredByAnotherServer("Token", for: "two"))
    }

    func testTokensAreStoredOnlyAsDigests() {
        history.recordIssue(of: "SecretToken", for: "server")
        history.recordRefusal(of: "SecretToken", for: "server")

        let stored = String(describing: defaults.persistentDomain(forName: suiteName) ?? [:])
        XCTAssertFalse(stored.contains("SecretToken"))
    }

    /// The defaults are looked up on every use, so a store swapped after the history was made is followed.
    func testFollowsTheDefaultsItIsPointedAt() throws {
        let otherName = "\(suiteName)-other"
        let other = try XCTUnwrap(UserDefaults(suiteName: otherName))
        defer { other.removePersistentDomain(forName: otherName) }
        var current: UserDefaults = defaults
        let history = HARefreshTokenHistory(defaultsProvider: { current })
        history.recordRefusal(of: "Token", for: "server")

        current = other
        history.recordAcceptance(of: "Token", storing: "Token", for: "server")

        XCTAssertFalse(history.isAnsweredByAnotherServer("Token", for: "server"))
    }

    func testDefaultsToTheSystemClock() {
        let history = HARefreshTokenHistory(defaults: defaults)
        history.recordIssue(of: "Token", for: "server")
        history.recordRefusal(of: "Token", for: "server")

        XCTAssertTrue(history.isAnsweredByAnotherServer("Token", for: "server"))
    }
}
