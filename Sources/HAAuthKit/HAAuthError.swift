import Foundation

/// An answer of the token endpoint that is not a token.
public enum HAAuthError: LocalizedError, Equatable, Sendable {
    /// The server refused the request and said why. `errorCode` is the OAuth 2 error (`invalid_grant`,
    /// `invalid_request`, …) and `error` its description, when the answer was the JSON Home Assistant
    /// sends; otherwise `error` is the answer's text.
    case serverError(statusCode: Int, errorCode: String?, error: String?)
    /// A failure status with nothing in the answer. Home Assistant always explains a refusal, so this
    /// is something in between answering, and says nothing about the credentials.
    case emptyResponse(statusCode: Int)
    /// A success status whose answer is not a token.
    case invalidTokenResponse

    public var errorDescription: String? {
        switch self {
        case let .serverError(statusCode: statusCode, errorCode: errorCode, error: error):
            return [String(describing: statusCode), errorCode, error].compactMap { $0 }.joined(separator: ", ")
        case let .emptyResponse(statusCode: statusCode):
            return String(describing: statusCode)
        case .invalidTokenResponse:
            return "Home Assistant answered with something that is not a token."
        }
    }

    /// Whether the credentials that were sent are dead, so only a new login helps. Retrying is
    /// pointless, and each retry makes Home Assistant log a failed login attempt.
    public var shouldRequireReauthentication: Bool {
        if case let .serverError(statusCode, _, _) = self {
            return (400 ... 403).contains(statusCode)
        }

        return false
    }

    /// The server's reason as a value to switch over, when it gave one.
    public var code: HAOAuthErrorCode? {
        if case let .serverError(_, errorCode?, _) = self {
            return HAOAuthErrorCode(rawValue: errorCode)
        }

        return nil
    }

    /// The HTTP status of the answer.
    public var statusCode: Int {
        switch self {
        case let .serverError(statusCode, _, _), let .emptyResponse(statusCode):
            return statusCode
        case .invalidTokenResponse:
            return 200
        }
    }
}
