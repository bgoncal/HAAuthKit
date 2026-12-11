import Foundation

/// The reason Home Assistant's token endpoint gives for refusing a request, as OAuth 2 names it.
public enum HAOAuthErrorCode: Equatable, Sendable {
    /// The request itself is wrong: an unknown client ID, a missing or already used authorization
    /// code, a refresh token of another client.
    case invalidRequest
    /// The refresh token (or the code's proof) is not one the server has: the session was deleted
    /// there, or the server was restored from a backup. Only a new login helps.
    case invalidGrant
    /// The user the session belongs to may not log in: deactivated, or not allowed from this network.
    case accessDenied
    /// The server does not know the kind of request, which a server that is not Home Assistant, or a
    /// much older one, would answer.
    case unsupportedGrantType
    /// A reason this version does not know by name.
    case unknown(String)

    public init(rawValue: String) {
        switch rawValue {
        case "invalid_request": self = .invalidRequest
        case "invalid_grant": self = .invalidGrant
        case "access_denied": self = .accessDenied
        case "unsupported_grant_type": self = .unsupportedGrantType
        default: self = .unknown(rawValue)
        }
    }

    /// The reason as the server spelled it.
    public var rawValue: String {
        switch self {
        case .invalidRequest: return "invalid_request"
        case .invalidGrant: return "invalid_grant"
        case .accessDenied: return "access_denied"
        case .unsupportedGrantType: return "unsupported_grant_type"
        case let .unknown(rawValue): return rawValue
        }
    }
}
