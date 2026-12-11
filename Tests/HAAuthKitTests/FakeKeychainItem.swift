import Foundation
@testable import HAAuthKit

/// A Keychain item that lives in memory, for a test bundle that has no Keychain to write to.
final class FakeKeychainItem: HAKeychainItem, @unchecked Sendable {
    var data: Data?

    func read() -> Data? { data }
    func write(_ data: Data) { self.data = data }
    func delete() { data = nil }
}
