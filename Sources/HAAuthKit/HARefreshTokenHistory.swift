import CryptoKit
import Foundation

/// Detects a server address that two different Home Assistant systems answer, from how they treat this
/// device's refresh token. A refresh token exists on only the system that issued it, and once that system
/// refuses it (`invalid_grant`) it is gone there for good. So a token is flagged as answered by another
/// server when:
/// - it is refused, and a later refresh with it is accepted again; or
/// - it is refused within `quickRefusalWindow` of being issued by a login or accepted by a refresh.
///
/// Only `invalid_grant` counts as a refusal, so a proxy's 403 or a network error never flags a token.
/// The flag belongs to the token it was raised for, so logging in again starts clean. Tokens are kept
/// only as SHA-256 digests, under keys of their own for each server.
public struct HARefreshTokenHistory: @unchecked Sendable {
    static let quickRefusalWindow: TimeInterval = 60

    private let defaults: () -> UserDefaults
    private let now: () -> Date

    /// - Parameters:
    ///   - defaults: where the digests are kept; `.standard` unless the app keeps its settings elsewhere.
    ///   - now: the clock the quick-refusal window is measured with.
    public init(defaults: UserDefaults, now: @escaping () -> Date = { Date() }) {
        self.init(defaultsProvider: { defaults }, now: now)
    }

    /// For an app whose settings store can be swapped while it runs: `defaultsProvider` is asked each
    /// time the history is read or written.
    public init(defaultsProvider: @escaping () -> UserDefaults, now: @escaping () -> Date = { Date() }) {
        self.defaults = defaultsProvider
        self.now = now
    }

    /// Call when a login stored `refreshToken` for the server.
    public func recordIssue(of refreshToken: String, for serverID: String) {
        let lastAccepted: [String: Any] = [
            "digest": Self.digest(of: refreshToken),
            "date": now().timeIntervalSince1970,
        ]
        defaults().set(lastAccepted, forKey: Self.lastAcceptedKey(for: serverID))
    }

    /// Call when the server answered a refresh with `invalid_grant`.
    public func recordRefusal(of refreshToken: String, for serverID: String) {
        let defaults = defaults()
        let digest = Self.digest(of: refreshToken)
        if let lastAccepted = defaults.dictionary(forKey: Self.lastAcceptedKey(for: serverID)),
           lastAccepted["digest"] as? String == digest,
           let date = lastAccepted["date"] as? TimeInterval,
           now().timeIntervalSince1970 - date <= Self.quickRefusalWindow {
            defaults.set(digest, forKey: Self.answeredByAnotherServerKey(for: serverID))
            return
        }
        defaults.set(digest, forKey: Self.refusedKey(for: serverID))
    }

    /// Call when a refresh sent `sentRefreshToken` and its answer left `storedRefreshToken` in the store.
    public func recordAcceptance(
        of sentRefreshToken: String,
        storing storedRefreshToken: String,
        for serverID: String
    ) {
        let defaults = defaults()
        recordIssue(of: storedRefreshToken, for: serverID)
        let refused = defaults.string(forKey: Self.refusedKey(for: serverID))
        guard refused == Self.digest(of: sentRefreshToken) else { return }
        defaults.removeObject(forKey: Self.refusedKey(for: serverID))
        defaults.set(Self.digest(of: storedRefreshToken), forKey: Self.answeredByAnotherServerKey(for: serverID))
    }

    public func isAnsweredByAnotherServer(_ refreshToken: String, for serverID: String) -> Bool {
        !refreshToken.isEmpty
            && defaults().string(forKey: Self.answeredByAnotherServerKey(for: serverID)) == Self
            .digest(of: refreshToken)
    }

    private static func refusedKey(for serverID: String) -> String {
        "refusedRefreshTokenDigest.\(serverID)"
    }

    private static func lastAcceptedKey(for serverID: String) -> String {
        "lastAcceptedRefreshToken.\(serverID)"
    }

    private static func answeredByAnotherServerKey(for serverID: String) -> String {
        "refreshTokenDigestAnsweredByAnotherServer.\(serverID)"
    }

    private static func digest(of refreshToken: String) -> String {
        SHA256.hash(data: Data(refreshToken.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
