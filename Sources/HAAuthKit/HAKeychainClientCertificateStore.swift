import Foundation
import Security

/// Keeps a client certificate in the Keychain, so the user imports it once.
///
/// The file and its password are kept as one Keychain item and read again on each launch, rather
/// than adding the identity itself to the Keychain, where one certificate used for two servers
/// would be a single shared item.
public final class HAKeychainClientCertificateStore: @unchecked Sendable {
    private struct Stored: Codable {
        let pkcs12: Data
        let password: String
    }

    private let item: HAKeychainItem

    /// - Parameters:
    ///   - service: groups this app's items, typically its bundle identifier followed by a purpose.
    ///   - account: tells one server's certificate from another's.
    ///   - accessGroup: a Keychain access group, to share the certificate with the app's extensions.
    ///   - accessibility: when the certificate can be read. The default lets background work reach
    ///     the server while the device is locked, and keeps the certificate out of backups.
    public convenience init(
        service: String,
        account: String,
        accessGroup: String? = nil,
        accessibility: CFString = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    ) {
        self.init(item: HASecKeychainItem(
            service: service,
            account: account,
            accessGroup: accessGroup,
            accessibility: accessibility as String
        ))
    }

    init(item: HAKeychainItem) {
        self.item = item
    }

    /// The stored certificate, or `nil` when there is none or it can no longer be read.
    public func read() -> HAClientCertificate? {
        guard let data = item.read(), let stored = try? JSONDecoder().decode(Stored.self, from: data) else {
            return nil
        }

        return try? HAClientCertificate(pkcs12: stored.pkcs12, password: stored.password)
    }

    public func save(_ certificate: HAClientCertificate) {
        if let data = try? JSONEncoder().encode(Stored(pkcs12: certificate.pkcs12, password: certificate.password)) {
            item.write(data)
        }
    }

    public func remove() {
        item.delete()
    }
}
