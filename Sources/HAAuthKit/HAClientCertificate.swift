import Foundation
import Security

/// A certificate with its private key that identifies this device to a server set up for mutual TLS
/// (mTLS), read from the PKCS#12 file (`.p12`, `.pfx`) the user was given.
///
/// ```swift
/// let certificate = try HAClientCertificate(pkcs12: data, password: password)
/// let security = HAConnectionSecurity(clientCertificate: certificate)
/// ```
///
/// Hand the `HAConnectionSecurity` to everything that talks to the server: the login page
/// (`HALoginViewModel.security`), the token requests (`HAURLSessionAuthTransport(security:)`), and
/// the app's own requests (`security.answer(to:)` from its `URLSession` delegate).
public struct HAClientCertificate: Equatable, @unchecked Sendable {
    /// The certificate and its private key.
    public let identity: SecIdentity
    /// The certificate alone, to show its details.
    public let certificate: SecCertificate
    /// The certificates between this one and its root, which the server needs to verify a
    /// certificate that an intermediate authority signed.
    public let intermediateCertificates: [SecCertificate]
    /// The certificate's subject, such as its common name.
    public let displayName: String

    let pkcs12: Data
    let password: String

    /// - Throws: `HAClientCertificateError`.
    public init(pkcs12 data: Data, password: String) throws {
        // An explicit empty passphrase makes macOS refuse a file that has none.
        var options: [String: Any] = password.isEmpty ? [:] : [kSecImportExportPassphrase as String: password]
        if #available(iOS 18.0, macOS 15.0, tvOS 18.0, watchOS 11.0, visionOS 2.0, *) {
            // Otherwise macOS also adds the identity to the user's login keychain.
            options[kSecImportToMemoryOnly as String] = true
        }

        var items: CFArray?
        let status = SecPKCS12Import(data as CFData, options as CFDictionary, &items)

        switch status {
        case errSecSuccess:
            break
        case errSecAuthFailed, errSecPkcs12VerifyFailure:
            throw HAClientCertificateError.wrongPassword
        case errSecDecode, errSecUnknownFormat:
            throw HAClientCertificateError.invalidData
        default:
            throw HAClientCertificateError.importFailed(status)
        }

        guard let item = (items as? [[String: Any]])?.first,
              let importedIdentity = item[kSecImportItemIdentity as String] else {
            throw HAClientCertificateError.noIdentity
        }

        // The dictionary's value is documented to be a `SecIdentity`; a Core Foundation type cannot
        // be cast conditionally.
        // swiftlint:disable:next force_cast
        let identity = importedIdentity as! SecIdentity
        var leaf: SecCertificate?
        guard SecIdentityCopyCertificate(identity, &leaf) == errSecSuccess, let leaf else {
            throw HAClientCertificateError.noIdentity
        }

        // The chain is ordered leaf first; what follows the leaf is what signed it.
        let chain = item[kSecImportItemCertChain as String] as? [SecCertificate] ?? []

        self.identity = identity
        self.certificate = leaf
        self.intermediateCertificates = Array(chain.dropFirst())
        self.displayName = SecCertificateCopySubjectSummary(leaf) as String? ?? "Client Certificate"
        self.pkcs12 = data
        self.password = password
    }

    /// What to answer a client-certificate challenge with.
    public var credential: URLCredential {
        URLCredential(
            identity: identity,
            certificates: intermediateCertificates.isEmpty ? nil : intermediateCertificates,
            persistence: .forSession
        )
    }

    /// Two values are the same certificate when they were read from the same file.
    public static func == (lhs: HAClientCertificate, rhs: HAClientCertificate) -> Bool {
        lhs.pkcs12 == rhs.pkcs12 && lhs.password == rhs.password
    }
}
