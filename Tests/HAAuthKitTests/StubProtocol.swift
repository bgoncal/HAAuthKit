import Foundation

/// Answers a `URLSession`'s requests without a network, optionally raising an authentication
/// challenge first.
final class StubProtocol: URLProtocol, URLAuthenticationChallengeSender {
    enum Answer {
        case http(statusCode: Int, body: Data)
        case notHTTP
        case challengeThenHTTP(statusCode: Int, body: Data)
        case clientCertificateChallengeThenHTTP(statusCode: Int, body: Data)
    }

    private static let lock = NSLock()
    private static var storedAnswer: Answer = .http(statusCode: 200, body: Data())

    static var answer: Answer {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storedAnswer
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            storedAnswer = newValue
        }
    }

    static func reset() {
        answer = .http(statusCode: 200, body: Data())
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        switch Self.answer {
        case let .http(statusCode, body):
            respond(statusCode: statusCode, body: body)
        case .notHTTP:
            guard let url = request.url else { return }
            let response = URLResponse(url: url, mimeType: nil, expectedContentLength: 0, textEncodingName: nil)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        case .challengeThenHTTP, .clientCertificateChallengeThenHTTP:
            let method: String
            if case .challengeThenHTTP = Self.answer {
                method = NSURLAuthenticationMethodHTTPBasic
            } else {
                method = NSURLAuthenticationMethodClientCertificate
            }
            let space = URLProtectionSpace(
                host: request.url?.host ?? "",
                port: 443,
                protocol: NSURLProtectionSpaceHTTPS,
                realm: nil,
                authenticationMethod: method
            )
            client?.urlProtocol(self, didReceive: URLAuthenticationChallenge(
                protectionSpace: space,
                proposedCredential: nil,
                previousFailureCount: 0,
                failureResponse: nil,
                error: nil,
                sender: self
            ))
        }
    }

    override func stopLoading() {}

    private func respond(statusCode: Int, body: Data) {
        guard let url = request.url, let response = HTTPURLResponse(
            url: url,
            statusCode: statusCode,
            httpVersion: nil,
            headerFields: nil
        ) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    private func respondAfterChallenge() {
        switch Self.answer {
        case let .challengeThenHTTP(statusCode, body), let .clientCertificateChallengeThenHTTP(statusCode, body):
            respond(statusCode: statusCode, body: body)
        case .http, .notHTTP:
            break
        }
    }

    // MARK: - URLAuthenticationChallengeSender

    func use(_ credential: URLCredential, for challenge: URLAuthenticationChallenge) {
        respondAfterChallenge()
    }

    func continueWithoutCredential(for challenge: URLAuthenticationChallenge) {
        respondAfterChallenge()
    }

    func cancel(_ challenge: URLAuthenticationChallenge) {
        client?.urlProtocol(self, didFailWithError: URLError(.userCancelledAuthentication))
    }

    func performDefaultHandling(for challenge: URLAuthenticationChallenge) {
        respondAfterChallenge()
    }

    func rejectProtectionSpaceAndContinue(with challenge: URLAuthenticationChallenge) {
        respondAfterChallenge()
    }
}
