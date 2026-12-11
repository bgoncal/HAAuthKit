import Foundation

/// The default transport: a `URLSession` of its own, optionally answering TLS challenges.
public struct HAURLSessionAuthTransport: HAAuthTransport {
    /// Answers a server-trust or client-certificate challenge. Return `.performDefaultHandling` for
    /// the ones you have no opinion on.
    public typealias ChallengeHandler = @Sendable (URLAuthenticationChallenge)
        -> (URLSession.AuthChallengeDisposition, URLCredential?)

    private let session: URLSession
    private let challengeHandler: ChallengeHandler?
    private let security: HAConnectionSecurity?

    /// - Parameters:
    ///   - configuration: ephemeral by default, since nothing about a token request is worth caching.
    ///   - challengeHandler: for an app that already has its own way of deciding what to trust and
    ///     which certificate to present. Otherwise use `init(configuration:security:)`.
    public init(
        configuration: URLSessionConfiguration = .ephemeral,
        challengeHandler: ChallengeHandler? = nil
    ) {
        self.session = URLSession(configuration: configuration)
        self.challengeHandler = challengeHandler
        self.security = nil
    }

    /// A transport that presents `security`'s client certificate and trusts the servers it lists.
    ///
    /// When the server asks for a client certificate and `security` has none, the request fails
    /// with `URLError.clientCertificateRequired` (`HAAuthFailure.clientCertificateRequired`) rather
    /// than going through without one, which a server in front of Home Assistant may answer in a
    /// way that reads like a refusal of the tokens.
    public init(configuration: URLSessionConfiguration = .ephemeral, security: HAConnectionSecurity) {
        self.session = URLSession(configuration: configuration)
        self.challengeHandler = nil
        self.security = security
    }

    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let delegate = ChallengeDelegate(handler: challengeHandler, security: security)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request, delegate: delegate)
        } catch {
            throw delegate.wasAskedForMissingClientCertificate ? URLError(.clientCertificateRequired) : error
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }

        return (data, httpResponse)
    }

    private final class ChallengeDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let handler: ChallengeHandler?
        private let security: HAConnectionSecurity?
        private let missingClientCertificate = Protected(false)

        init(handler: ChallengeHandler?, security: HAConnectionSecurity?) {
            self.handler = handler
            self.security = security
        }

        var wasAskedForMissingClientCertificate: Bool {
            missingClientCertificate.read { $0 }
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            didReceive challenge: URLAuthenticationChallenge
        ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
            if let handler {
                return handler(challenge)
            }

            guard let security else {
                return (.performDefaultHandling, nil)
            }

            if security.isMissingClientCertificate(for: challenge) {
                missingClientCertificate.mutate { $0 = true }
                return (.cancelAuthenticationChallenge, nil)
            }

            return security.answer(to: challenge)
        }
    }
}
