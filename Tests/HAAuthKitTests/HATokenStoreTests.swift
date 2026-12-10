@testable import HAAuthKit
import XCTest

final class HATokenStoreTests: XCTestCase {
    /// A Keychain item that lives in memory, for a test bundle that has no Keychain to write to.
    private final class FakeKeychainItem: HAKeychainItem, @unchecked Sendable {
        var data: Data?

        func read() -> Data? { data }
        func write(_ data: Data) { self.data = data }
        func delete() { data = nil }
    }

    func testInMemoryStoreStartsEmptyAndKeepsWhatItIsGiven() {
        let store = HAInMemoryTokenStore()
        XCTAssertNil(store.read())

        store.update { $0 = .test(accessToken: "First") }
        XCTAssertEqual(store.read()?.accessToken, "First")

        store.update { $0?.accessToken = "Second" }
        XCTAssertEqual(store.read()?.accessToken, "Second")

        store.update { $0 = nil }
        XCTAssertNil(store.read())
    }

    func testInMemoryStoreStartsWithTheTokenItIsCreatedWith() {
        XCTAssertEqual(HAInMemoryTokenStore(token: .test()).read(), .test())
    }

    func testKeychainStoreKeepsTheTokenInItsItem() throws {
        let item = FakeKeychainItem()
        let store = HAKeychainTokenStore(item: item)
        XCTAssertNil(store.read())

        let token = HATokenInfo.test()
        store.update { $0 = token }

        XCTAssertEqual(store.read(), token)
        XCTAssertEqual(store.read()?.expiration, token.expiration)
        // Another store on the same item reads what the first one wrote.
        XCTAssertEqual(HAKeychainTokenStore(item: item).read(), token)
        XCTAssertEqual(try JSONDecoder().decode(HATokenInfo.self, from: XCTUnwrap(item.data)), token)
    }

    func testKeychainStoreUpdatesWhatIsStored() {
        let store = HAKeychainTokenStore(item: FakeKeychainItem())
        store.update { $0 = .test() }

        store.update { $0?.refreshToken = "" }

        XCTAssertEqual(store.read()?.accessToken, "AccessToken")
        XCTAssertEqual(store.read()?.refreshToken, "")
    }

    func testKeychainStoreDeletesItsItemWhenEmptied() {
        let item = FakeKeychainItem()
        let store = HAKeychainTokenStore(item: item)
        store.update { $0 = .test() }

        store.update { $0 = nil }

        XCTAssertNil(item.data)
        XCTAssertNil(store.read())
    }

    func testKeychainStoreTreatsUnreadableDataAsEmpty() {
        let item = FakeKeychainItem()
        item.data = Data("not a token".utf8)

        XCTAssertNil(HAKeychainTokenStore(item: item).read())
    }

    /// Against the real Keychain where the test process may use one. A test bundle without a host app
    /// on a simulator may not, and then every operation fails quietly and the store reads as empty.
    func testKeychainStoreOnTheSystemKeychain() {
        let store = HAKeychainTokenStore(
            service: "HAAuthKitTests.\(UUID().uuidString)",
            account: "http://127.0.0.1:9"
        )
        defer { store.update { $0 = nil } }
        XCTAssertNil(store.read())

        store.update { $0 = .test() }
        store.update { $0?.accessToken = "Updated" }

        if let stored = store.read() {
            XCTAssertEqual(stored.accessToken, "Updated")
            XCTAssertEqual(stored.refreshToken, "RefreshToken")
        }

        store.update { $0 = nil }
        XCTAssertNil(store.read())
    }

    func testKeychainItemScopedToAnAccessGroupFailsQuietlyWithoutTheEntitlement() {
        let item = HASecKeychainItem(
            service: "HAAuthKitTests.\(UUID().uuidString)",
            account: "account",
            accessGroup: "group.invalid.haauthentication.tests",
            accessibility: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String
        )

        item.write(Data("data".utf8))
        item.delete()

        XCTAssertNil(item.read())
    }
}
