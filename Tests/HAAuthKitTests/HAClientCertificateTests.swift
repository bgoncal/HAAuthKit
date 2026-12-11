@testable import HAAuthKit
import HAAuthKitTestSupport
import XCTest

final class HAClientCertificateTests: XCTestCase {
    private func fixture() throws -> HAClientCertificate {
        try HAClientCertificate(pkcs12: ClientCertificateFixture.pkcs12, password: ClientCertificateFixture.password)
    }

    func testReadsTheCertificateAndWhatSignedIt() throws {
        let certificate = try fixture()

        XCTAssertEqual(certificate.displayName, ClientCertificateFixture.displayName)
        XCTAssertEqual(
            SecCertificateCopySubjectSummary(certificate.certificate) as String?,
            ClientCertificateFixture.displayName
        )
        XCTAssertEqual(
            certificate.intermediateCertificates.map { SecCertificateCopySubjectSummary($0) as String? },
            ["HAAuthKit Test Authority"]
        )
    }

    func testCredentialPresentsTheIdentityWithItsChain() throws {
        let certificate = try fixture()

        let credential = certificate.credential

        XCTAssertNotNil(credential.identity)
        XCTAssertEqual(credential.certificates.count, 1)
        XCTAssertEqual(credential.persistence, .forSession)
    }

    func testWrongPasswordIsToldApartFromABadFile() {
        XCTAssertThrowsError(try HAClientCertificate(pkcs12: ClientCertificateFixture.pkcs12, password: "wrong")) {
            XCTAssertEqual($0 as? HAClientCertificateError, .wrongPassword)
        }
        XCTAssertThrowsError(try HAClientCertificate(pkcs12: ClientCertificateFixture.pkcs12, password: "")) {
            XCTAssertEqual($0 as? HAClientCertificateError, .wrongPassword)
        }
        XCTAssertThrowsError(try HAClientCertificate(pkcs12: Data("not a certificate".utf8), password: "secret")) {
            XCTAssertEqual($0 as? HAClientCertificateError, .invalidData)
        }
    }

    func testSameFileIsTheSameCertificate() throws {
        XCTAssertEqual(try fixture(), try fixture())
    }

    func testErrorsDescribeThemselves() {
        let errors: [HAClientCertificateError] = [.wrongPassword, .invalidData, .noIdentity, .importFailed(-1)]

        XCTAssertEqual(Set(errors.compactMap(\.errorDescription)).count, errors.count)
    }

    // MARK: - Keeping it

    func testStoreKeepsTheCertificateAcrossInstances() throws {
        let item = FakeKeychainItem()
        let store = HAKeychainClientCertificateStore(item: item)
        XCTAssertNil(store.read())

        try store.save(fixture())

        XCTAssertEqual(store.read(), try fixture())
        XCTAssertEqual(HAKeychainClientCertificateStore(item: item).read()?.displayName, "HAAuthKit Test Client")
    }

    func testStoreForgetsTheCertificate() throws {
        let item = FakeKeychainItem()
        let store = HAKeychainClientCertificateStore(item: item)
        try store.save(fixture())

        store.remove()

        XCTAssertNil(item.data)
        XCTAssertNil(store.read())
    }

    func testStoreTreatsUnreadableDataAsEmpty() {
        let item = FakeKeychainItem()
        item.data = Data("not a certificate".utf8)

        XCTAssertNil(HAKeychainClientCertificateStore(item: item).read())
    }

    /// Against the real Keychain where the test process may use one; without one every operation
    /// fails quietly and the store reads as empty.
    func testStoreOnTheSystemKeychain() throws {
        let store = HAKeychainClientCertificateStore(
            service: "HAAuthKitTests.\(UUID().uuidString)",
            account: "https://haauthkit.test"
        )
        defer { store.remove() }

        try store.save(fixture())

        if let stored = store.read() {
            XCTAssertEqual(stored, try fixture())
        }
        store.remove()
        XCTAssertNil(store.read())
    }
}
