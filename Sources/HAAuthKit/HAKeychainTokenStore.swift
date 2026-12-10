import Foundation
import Security

/// Keeps a server's tokens in the Keychain, so a login survives relaunches and reinstalls of the
/// same app.
public final class HAKeychainTokenStore: HATokenStore, @unchecked Sendable {
    private let item: HAKeychainItem
    private let lock = NSLock()

    /// - Parameters:
    ///   - service: groups this app's items, typically its bundle identifier.
    ///   - account: tells one server's tokens from another's, such as the server's address or an
    ///     identifier the app gave it.
    ///   - accessGroup: a Keychain access group, to share the login with the app's extensions.
    ///   - accessibility: when the tokens can be read. The default lets background work refresh a
    ///     token while the device is locked, and keeps the tokens out of backups and other devices.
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

    public func read() -> HATokenInfo? {
        lock.lock()
        defer { lock.unlock() }
        return storedToken()
    }

    public func update(_ body: (inout HATokenInfo?) -> Void) {
        lock.lock()
        defer { lock.unlock() }

        var token = storedToken()
        body(&token)

        if let token, let data = try? JSONEncoder().encode(token) {
            item.write(data)
        } else {
            item.delete()
        }
    }

    private func storedToken() -> HATokenInfo? {
        item.read().flatMap { try? JSONDecoder().decode(HATokenInfo.self, from: $0) }
    }
}
