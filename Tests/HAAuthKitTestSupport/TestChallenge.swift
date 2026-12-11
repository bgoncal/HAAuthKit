import Foundation
import Security

/// Authentication challenges as `URLSession` and `WKWebView` hand them over, for a server that was
/// never connected to.
public enum TestChallenge {
    /// A protection space that reports a server trust, which the real one only gets from a handshake.
    private final class ProtectionSpace: URLProtectionSpace, @unchecked Sendable {
        private let trust: SecTrust?

        init(method: String, trust: SecTrust?) {
            self.trust = trust
            super.init(
                host: "haauthkit.test",
                port: 443,
                protocol: NSURLProtectionSpaceHTTPS,
                realm: nil,
                authenticationMethod: method
            )
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("not decoded in tests")
        }

        override var serverTrust: SecTrust? { trust }
    }

    private final class Sender: NSObject, URLAuthenticationChallengeSender {
        func use(_ credential: URLCredential, for challenge: URLAuthenticationChallenge) {}
        func continueWithoutCredential(for challenge: URLAuthenticationChallenge) {}
        func cancel(_ challenge: URLAuthenticationChallenge) {}
    }

    public static func make(method: String, trust: SecTrust? = nil) -> URLAuthenticationChallenge {
        URLAuthenticationChallenge(
            protectionSpace: ProtectionSpace(method: method, trust: trust),
            proposedCredential: nil,
            previousFailureCount: 0,
            failureResponse: nil,
            error: nil,
            sender: Sender()
        )
    }

    /// What a handshake with a server presenting `certificate` would produce.
    public static func serverTrust(presenting certificate: SecCertificate) throws -> SecTrust {
        var trust: SecTrust?
        let status = SecTrustCreateWithCertificates(
            certificate,
            SecPolicyCreateSSL(true, "haauthkit.test" as CFString),
            &trust
        )
        guard status == errSecSuccess, let trust else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        return trust
    }
}
