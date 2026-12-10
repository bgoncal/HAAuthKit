import Foundation
import HAAuthKit

/// A store that, like one comparing tokens for equality before writing, drops a write that changes
/// nothing but the expiration.
final class ExpirationKeepingStore: HATokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var token: HATokenInfo?

    init(token: HATokenInfo?) {
        self.token = token
    }

    func read() -> HATokenInfo? {
        lock.withLock { token }
    }

    func update(_ body: (inout HATokenInfo?) -> Void) {
        lock.withLock {
            var updated = token
            body(&updated)
            if updated != token {
                token = updated
            }
        }
    }
}
