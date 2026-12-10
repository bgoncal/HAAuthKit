import Foundation

/// Why `HATokenManager` asks for a new login.
public enum HAReauthenticationReason: Equatable, Sendable {
    /// The server refused the refresh token.
    case refreshTokenRejected(HAAuthError)
    /// There is no refresh token to send: nobody logged in yet, or the session was restored without
    /// its credentials.
    case missingRefreshToken
}
