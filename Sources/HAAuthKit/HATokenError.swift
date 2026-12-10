import Foundation

/// Why `HATokenManager` has no access token to give.
public enum HATokenError: LocalizedError, Equatable, Sendable {
    /// The stored credentials are dead, or there are none, and only a new login replaces them.
    /// Nothing was sent to the server.
    case reauthenticationRequired
    /// The manager was not told where the server is, so there is nowhere to refresh the token.
    case serverURLUnavailable

    public var errorDescription: String? {
        switch self {
        case .reauthenticationRequired:
            return "You need to log in to Home Assistant again."
        case .serverURLUnavailable:
            return "The Home Assistant address is not available."
        }
    }
}
