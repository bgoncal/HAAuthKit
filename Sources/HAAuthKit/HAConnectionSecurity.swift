import Foundation
import Security

/// How this app proves itself to a server and how far it trusts one, in one value to hand to
/// everything that connects: the login page, the token requests, and the app's own requests.
///
/// Empty by default, which is right for a server with a public certificate and no mutual TLS.
public struct HAConnectionSecurity: Equatable, Sendable {
    /// Presented when the server asks for a client certificate (mTLS).
    public var clientCertificate: HAClientCertificate?
    /// Servers the user chose to trust although the system does not.
    public var serverTrustExceptions: [HAServerTrustException]

    public init(
        clientCertificate: HAClientCertificate? = nil,
        serverTrustExceptions: [HAServerTrustException] = []
    ) {
        self.clientCertificate = clientCertificate
        self.serverTrustExceptions = serverTrustExceptions
    }

    /// The answer to a challenge from `URLSession` or `WKWebView`. Use it from the app's own session
    /// delegate so its requests get through the same way the login and the token requests do:
    ///
    /// ```swift
    /// func urlSession(
    ///     _ session: URLSession,
    ///     didReceive challenge: URLAuthenticationChallenge
    /// ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
    ///     security.answer(to: challenge)
    /// }
    /// ```
    public func answer(
        to challenge: URLAuthenticationChallenge
    ) -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        switch challenge.protectionSpace.authenticationMethod {
        case NSURLAuthenticationMethodClientCertificate:
            guard let clientCertificate else {
                return (.performDefaultHandling, nil)
            }
            return (.useCredential, clientCertificate.credential)
        case NSURLAuthenticationMethodServerTrust:
            guard let trust = challenge.protectionSpace.serverTrust,
                  serverTrustExceptions.contains(where: { $0.makesTrusted(trust) }) else {
                // The system's own verdict: a trusted server goes through, and an untrusted one
                // fails with an error that carries its certificate.
                return (.performDefaultHandling, nil)
            }
            return (.useCredential, URLCredential(trust: trust))
        default:
            return (.performDefaultHandling, nil)
        }
    }

    /// Whether the server is asking for a client certificate and there is none to give, which is the
    /// moment to ask the user for one.
    public func isMissingClientCertificate(for challenge: URLAuthenticationChallenge) -> Bool {
        clientCertificate == nil
            && challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodClientCertificate
    }
}
