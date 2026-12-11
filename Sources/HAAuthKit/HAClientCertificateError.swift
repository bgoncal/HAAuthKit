import Foundation

/// Why a PKCS#12 file (`.p12`, `.pfx`) could not be turned into a client certificate.
public enum HAClientCertificateError: LocalizedError, Equatable, Sendable {
    /// The password does not open the file.
    case wrongPassword
    /// The data is not a PKCS#12 file, or one in a format the system cannot read. Files written by
    /// OpenSSL 3 need its `-legacy` option to be readable on Apple platforms.
    case invalidData
    /// The file holds no certificate with its private key.
    case noIdentity
    /// The system refused the import for another reason.
    case importFailed(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .wrongPassword:
            return "The password is incorrect."
        case .invalidData:
            return "The certificate file is invalid or in a format that cannot be read."
        case .noIdentity:
            return "The file contains no certificate with a private key."
        case let .importFailed(status):
            return "The certificate could not be imported (\(status))."
        }
    }
}
