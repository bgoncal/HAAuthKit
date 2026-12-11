import Foundation
import Security

/// The user's decision to trust a server whose certificate the system does not: a self-signed one,
/// or one from a private authority. It stands for that one certificate with those problems, so a
/// different certificate at the same address is not trusted by it.
///
/// Made from the `SecTrust` that `HAAuthFailure.serverCertificateUntrusted` carries, once the user
/// agreed, and kept with the server's other settings (it is `Codable`).
public struct HAServerTrustException: Codable, Equatable, Sendable {
    public let data: Data

    public init(data: Data) {
        self.data = data
    }

    /// `nil` when the system cannot describe what it would have to overlook.
    public init?(trust: SecTrust) {
        // The exceptions are computed from an evaluation.
        _ = SecTrustEvaluateWithError(trust, nil)
        guard let data = SecTrustCopyExceptions(trust) as Data? else {
            return nil
        }

        self.data = data
    }

    /// Whether the server presenting `trust` is the one this exception was made for. Leaves the
    /// exception applied to `trust`, which is what makes it usable as a credential afterwards.
    public func makesTrusted(_ trust: SecTrust) -> Bool {
        SecTrustSetExceptions(trust, data as CFData) && SecTrustEvaluateWithError(trust, nil)
    }
}
