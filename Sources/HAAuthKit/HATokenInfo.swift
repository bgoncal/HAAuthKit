import Foundation

/// What Home Assistant hands out for a login: a short-lived access token to sign requests with, and
/// the refresh token that mints the next one.
public struct HATokenInfo: Codable, Equatable, Sendable {
    public var accessToken: String
    public var refreshToken: String
    /// When the access token stops working. The refresh token has no expiration of its own.
    public var expiration: Date

    public init(accessToken: String, refreshToken: String, expiration: Date) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiration = expiration
    }

    /// Whether the access token is past its expiration, or will be within `leeway`. The default
    /// leeway keeps a token from lapsing while the request it signs is still on its way.
    public func isExpired(at date: Date = Date(), leeway: TimeInterval = 60) -> Bool {
        expiration.addingTimeInterval(-leeway) <= date
    }

    /// Two values are the same credentials when their tokens match; the expiration is bookkeeping
    /// about them and takes no part.
    public static func == (lhs: HATokenInfo, rhs: HATokenInfo) -> Bool {
        lhs.refreshToken == rhs.refreshToken
            && lhs.accessToken == rhs.accessToken
    }
}
