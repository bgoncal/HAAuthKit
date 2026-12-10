import Foundation

/// Keeps the tokens for as long as the process lives. For tests, previews, and sessions that are not
/// meant to survive a relaunch.
public final class HAInMemoryTokenStore: HATokenStore, @unchecked Sendable {
    private let token: Protected<HATokenInfo?>

    public init(token: HATokenInfo? = nil) {
        self.token = Protected(token)
    }

    public func read() -> HATokenInfo? {
        token.read { $0 }
    }

    public func update(_ body: (inout HATokenInfo?) -> Void) {
        token.mutate { body(&$0) }
    }
}
