import Foundation

/// What can go wrong before a token exists: building the login address, and reading its answer.
public enum HAAuthorizationError: LocalizedError, Equatable, Sendable {
    /// The server address cannot be turned into a login page address.
    case invalidServerURL
    /// The login page handed back control without an authorization code.
    case missingAuthorizationCode
    /// The answer carries another `state` than the request sent, so it belongs to another login.
    case stateMismatch

    public var errorDescription: String? {
        switch self {
        case .invalidServerURL:
            return "The Home Assistant address is not valid."
        case .missingAuthorizationCode:
            return "Home Assistant did not return an authorization code."
        case .stateMismatch:
            return "The login answer does not belong to this login attempt."
        }
    }
}
