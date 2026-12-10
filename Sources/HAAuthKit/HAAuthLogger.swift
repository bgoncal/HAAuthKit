import Foundation
import os

/// Where the package reports what it does. Silent unless told otherwise.
///
/// Messages never contain a token, only a hash that tells one token from another within a process.
public struct HAAuthLogger: Sendable {
    public enum Level: Sendable {
        case verbose
        case info
        case error
    }

    private let handler: @Sendable (Level, String) -> Void

    public init(_ handler: @escaping @Sendable (Level, String) -> Void) {
        self.handler = handler
    }

    public func log(_ level: Level, _ message: @autoclosure () -> String) {
        handler(level, message())
    }

    public static let disabled = HAAuthLogger { _, _ in }

    /// Logs to the unified logging system.
    public static func unified(subsystem: String, category: String = "HAAuthKit") -> HAAuthLogger {
        let logger = Logger(subsystem: subsystem, category: category)
        return HAAuthLogger { level, message in
            switch level {
            case .verbose: logger.debug("\(message, privacy: .public)")
            case .info: logger.info("\(message, privacy: .public)")
            case .error: logger.error("\(message, privacy: .public)")
            }
        }
    }
}
