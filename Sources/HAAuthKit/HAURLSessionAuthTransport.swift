import Foundation

/// The default transport: a `URLSession` of its own, optionally answering TLS challenges.
public struct HAURLSessionAuthTransport: HAAuthTransport {
    /// Answers a server-trust or client-certificate challenge. Return `.performDefaultHandling` for
    /// the ones you have no opinion on.
    public typealias ChallengeHandler = @Sendable (URLAuthenticationChallenge)
        -> (URLSession.AuthChallengeDisposition, URLCredential?)

    private let session: URLSession
    private let challengeHandler: ChallengeHandler?

    /// - Parameters:
    ///   - configuration: ephemeral by default, since nothing about a token request is worth caching.
    ///   - challengeHandler: where a server with a self-signed certificate is trusted, or a client
    ///     certificate (mTLS) is presented.
    public init(
        configuration: URLSessionConfiguration = .ephemeral,
        challengeHandler: ChallengeHandler? = nil
    ) {
        self.session = URLSession(configuration: configuration)
        self.challengeHandler = challengeHandler
    }

    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(
            for: request,
            delegate: challengeHandler.map(ChallengeDelegate.init(handler:))
        )

        guard let httpResponse = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }

        return (data, httpResponse)
    }

    private final class ChallengeDelegate: NSObject, URLSessionTaskDelegate {
        private let handler: ChallengeHandler

        init(handler: @escaping ChallengeHandler) {
            self.handler = handler
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            didReceive challenge: URLAuthenticationChallenge
        ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
            handler(challenge)
        }
    }
}
