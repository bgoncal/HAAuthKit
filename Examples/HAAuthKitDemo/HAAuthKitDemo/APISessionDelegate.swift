import Foundation
import HAAuthKit

/// Lets the demo's own requests through the same way as the login and the token requests: with the
/// client certificate, and to the servers the user chose to trust.
final class APISessionDelegate: NSObject, URLSessionDelegate {
    private let security: HAConnectionSecurity

    init(security: HAConnectionSecurity) {
        self.security = security
    }

    nonisolated func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge
    ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        security.answer(to: challenge)
    }
}
