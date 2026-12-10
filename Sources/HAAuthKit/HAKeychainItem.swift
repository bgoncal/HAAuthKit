import Foundation
import Security

/// One generic password in the Keychain. Split from `HAKeychainTokenStore` so the store's own logic
/// can be exercised where no Keychain is available, such as a test bundle without a host app.
protocol HAKeychainItem: Sendable {
    func read() -> Data?
    func write(_ data: Data)
    func delete()
}
