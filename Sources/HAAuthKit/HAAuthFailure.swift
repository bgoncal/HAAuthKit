import Foundation
import Security

/// Every way logging in or staying logged in can fail, as one value to switch over.
///
/// The package's functions throw what went wrong where it went wrong (`HAAuthError` from the token
/// endpoint, `URLError` from the network, an error from WebKit for the login page, …). Wrap whatever
/// was caught to find out what to do about it:
///
/// ```swift
/// do {
///     let token = try await tokens.validToken()
/// } catch {
///     switch HAAuthFailure(error) {
///     case .reauthenticationRequired, .serverRefused:
///         showLogin()
///     case .clientCertificateRequired:
///         askForCertificate()
///     case let .serverCertificateUntrusted(trust):
///         askWhetherToTrust(trust)
///     case .serverUnreachable:
///         retryLater()
///     default:
///         show(error)
///     }
/// }
/// ```
public enum HAAuthFailure: LocalizedError, @unchecked Sendable {
    /// The user closed the login, or the work was cancelled. Nothing to report.
    case cancelled
    /// The address cannot be that of a Home Assistant server.
    case invalidServerURL
    /// The token manager has no address to reach the server at right now.
    case serverURLUnavailable
    /// The login page handed back control without a usable authorization code.
    case invalidLoginResponse(HAAuthorizationError)
    /// The session is over, or there never was one, and nothing was sent. Show the login.
    case reauthenticationRequired
    /// The token endpoint refused the request. `code` is `nil` when whatever answered did not speak
    /// OAuth, such as a proxy in front of the server. See `requiresLogin`.
    case serverRefused(statusCode: Int, code: HAOAuthErrorCode?, description: String?)
    /// The server answered with something that is neither a token nor a refusal.
    case unexpectedResponse(statusCode: Int)
    /// No answer: no network, an address that does not resolve, nothing listening, a timeout.
    case serverUnreachable(URLError)
    /// The system does not trust the server's certificate. Carries the certificate when the system
    /// handed it over, to show it to the user and, if they agree, trust it from then on with
    /// `HAServerTrustException(trust:)`.
    case serverCertificateUntrusted(SecTrust?)
    /// The server asks for a client certificate (mTLS) and none was given. Ask the user for theirs,
    /// see `HAClientCertificate`.
    case clientCertificateRequired
    /// The server did not accept the client certificate that was presented.
    case clientCertificateRejected
    /// The PKCS#12 file could not be turned into a client certificate.
    case clientCertificateUnreadable(HAClientCertificateError)
    /// The secure connection could not be set up, for a reason the system does not detail.
    case secureConnectionFailed(URLError)
    /// App Transport Security refused a plain `http` address. `localhost`, IP addresses and `.local`
    /// names are allowed as they are; any other host name needs an exception in the app's Info.plist.
    case insecureConnectionBlocked
    /// Something this version does not classify.
    case unknown(Error)

    public init(_ error: Error) {
        self = Self.classify(error) ?? .unknown(error)
    }

    /// Whether only a new login gets past this failure.
    public var requiresLogin: Bool {
        switch self {
        case .reauthenticationRequired:
            return true
        case let .serverRefused(statusCode, _, _):
            return (400 ... 403).contains(statusCode)
        default:
            return false
        }
    }

    public var errorDescription: String? {
        switch self {
        case .cancelled:
            return "The login was cancelled."
        case .invalidServerURL:
            return "The Home Assistant address is not valid."
        case .serverURLUnavailable:
            return "The Home Assistant address is not available."
        case let .invalidLoginResponse(error):
            return error.errorDescription
        case .reauthenticationRequired:
            return "You need to log in to Home Assistant again."
        case let .serverRefused(statusCode, code, description):
            let reason = [code?.rawValue, description].compactMap { $0 }.joined(separator: ": ")
            return "Home Assistant refused the request (\(statusCode))" + (reason.isEmpty ? "." : ": \(reason).")
        case let .unexpectedResponse(statusCode):
            return "The server answered with something unexpected (\(statusCode)). Is this a Home Assistant address?"
        case let .serverUnreachable(error), let .secureConnectionFailed(error):
            return error.localizedDescription
        case .serverCertificateUntrusted:
            return "The server's certificate is not trusted."
        case .clientCertificateRequired:
            return "This server requires a client certificate."
        case .clientCertificateRejected:
            return "The server did not accept the client certificate."
        case let .clientCertificateUnreadable(error):
            return error.errorDescription
        case .insecureConnectionBlocked:
            return "This app does not allow an unencrypted connection to this address."
        case let .unknown(error):
            return error.localizedDescription
        }
    }

    // MARK: - Private helpers

    private static func classify(_ error: Error) -> HAAuthFailure? {
        switch error {
        case let failure as HAAuthFailure:
            return failure
        case is CancellationError:
            return .cancelled
        case let error as HAAuthorizationError:
            return error == .invalidServerURL ? .invalidServerURL : .invalidLoginResponse(error)
        case let error as HATokenError:
            return error == .reauthenticationRequired ? .reauthenticationRequired : .serverURLUnavailable
        case let error as HAAuthError:
            if case let .serverError(statusCode, _, description) = error {
                return .serverRefused(statusCode: statusCode, code: error.code, description: description)
            }
            return .unexpectedResponse(statusCode: error.statusCode)
        case let error as HAClientCertificateError:
            return .clientCertificateUnreadable(error)
        default:
            break
        }

        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            return classify(URLError(URLError.Code(rawValue: nsError.code), userInfo: nsError.userInfo))
        }

        // Networking libraries wrap the system's error in one of their own.
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
            return classify(underlying)
        }

        return nil
    }

    private static func classify(_ error: URLError) -> HAAuthFailure? {
        switch error.code {
        case .cancelled, .userCancelledAuthentication:
            return .cancelled
        case .appTransportSecurityRequiresSecureConnection:
            return .insecureConnectionBlocked
        case .clientCertificateRequired:
            return .clientCertificateRequired
        case .clientCertificateRejected:
            return .clientCertificateRejected
        case .serverCertificateUntrusted, .serverCertificateHasUnknownRoot, .serverCertificateHasBadDate,
             .serverCertificateNotYetValid:
            return .serverCertificateUntrusted(peerTrust(in: error))
        case .secureConnectionFailed:
            return .secureConnectionFailed(error)
        case .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .timedOut,
             .networkConnectionLost, .internationalRoamingOff, .callIsActive, .dataNotAllowed:
            return .serverUnreachable(error)
        default:
            return nil
        }
    }

    private static func peerTrust(in error: URLError) -> SecTrust? {
        guard let value = error.userInfo[NSURLErrorFailingURLPeerTrustErrorKey],
              CFGetTypeID(value as CFTypeRef) == SecTrustGetTypeID() else {
            return nil
        }

        // The type ID check above is what makes this cast safe.
        return unsafeBitCast(value as CFTypeRef, to: SecTrust.self)
    }
}
