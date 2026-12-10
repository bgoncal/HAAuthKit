import Foundation
@testable import HAAuthKit
import XCTest

/// Counts what `onReauthenticationRequired` reported.
final class ReauthenticationRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [HAReauthenticationReason] = []

    var reasons: [HAReauthenticationReason] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func record(_ reason: HAReauthenticationReason) {
        lock.lock()
        defer { lock.unlock() }
        recorded.append(reason)
    }
}
