import HAAuthKit
import XCTest

final class HAAuthLoggerTests: XCTestCase {
    func testMessagesReachTheHandlerWithTheirLevel() {
        let received = ReceivedMessages()
        let logger = HAAuthLogger { level, message in received.append(level, message) }

        logger.log(.verbose, "one")
        logger.log(.info, "two")
        logger.log(.error, "three")

        XCTAssertEqual(received.messages, ["one", "two", "three"])
        XCTAssertEqual(received.levels, [.verbose, .info, .error])
    }

    func testDisabledAndUnifiedLoggersTakeEveryLevel() {
        for logger in [HAAuthLogger.disabled, .unified(subsystem: "HAAuthKitTests")] {
            logger.log(.verbose, "one")
            logger.log(.info, "two")
            logger.log(.error, "three")
        }
    }

    private final class ReceivedMessages: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var messages: [String] = []
        private(set) var levels: [HAAuthLogger.Level] = []

        func append(_ level: HAAuthLogger.Level, _ message: String) {
            lock.withLock {
                levels.append(level)
                messages.append(message)
            }
        }
    }
}
