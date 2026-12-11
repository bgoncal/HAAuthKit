import HAAuthKit
import HAAuthKitTestSupport
import XCTest

final class HAConnectionSecurityTests: XCTestCase {
    private func certificate() throws -> HAClientCertificate {
        try HAClientCertificate(pkcs12: ClientCertificateFixture.pkcs12, password: ClientCertificateFixture.password)
    }

    // MARK: - Client certificate

    func testClientCertificateIsPresentedWhenAskedFor() throws {
        let security = try HAConnectionSecurity(clientCertificate: certificate())
        let challenge = TestChallenge.make(method: NSURLAuthenticationMethodClientCertificate)

        let (disposition, credential) = security.answer(to: challenge)

        XCTAssertEqual(disposition, .useCredential)
        XCTAssertNotNil(credential?.identity)
        XCTAssertFalse(security.isMissingClientCertificate(for: challenge))
    }

    func testMissingClientCertificateIsNoticed() {
        let security = HAConnectionSecurity()
        let challenge = TestChallenge.make(method: NSURLAuthenticationMethodClientCertificate)

        XCTAssertTrue(security.isMissingClientCertificate(for: challenge))
        XCTAssertEqual(security.answer(to: challenge).0, .performDefaultHandling)
        XCTAssertFalse(security.isMissingClientCertificate(
            for: TestChallenge.make(method: NSURLAuthenticationMethodServerTrust)
        ))
    }

    // MARK: - Server trust

    /// A certificate nobody vouches for is the system's to turn down, with the error that carries it.
    func testUntrustedServerIsLeftToTheSystemWithoutAnException() throws {
        let trust = try TestChallenge.serverTrust(presenting: certificate().certificate)
        let challenge = TestChallenge.make(method: NSURLAuthenticationMethodServerTrust, trust: trust)

        XCTAssertEqual(HAConnectionSecurity().answer(to: challenge).0, .performDefaultHandling)
    }

    func testServerTheUserChoseToTrustIsTrusted() throws {
        let server = try certificate().certificate
        let exception = try XCTUnwrap(HAServerTrustException(trust: TestChallenge.serverTrust(presenting: server)))
        let security = HAConnectionSecurity(serverTrustExceptions: [exception])
        let challenge = try TestChallenge.make(
            method: NSURLAuthenticationMethodServerTrust,
            trust: TestChallenge.serverTrust(presenting: server)
        )

        let (disposition, credential) = security.answer(to: challenge)

        XCTAssertEqual(disposition, .useCredential)
        XCTAssertNotNil(credential)
    }

    /// The exception stands for one certificate, so another server at the same address is not let in.
    func testExceptionDoesNotCoverAnotherCertificate() throws {
        let certificate = try certificate()
        let other = try XCTUnwrap(certificate.intermediateCertificates.first)
        let exception = try XCTUnwrap(
            HAServerTrustException(trust: TestChallenge.serverTrust(presenting: certificate.certificate))
        )
        let security = HAConnectionSecurity(serverTrustExceptions: [exception])
        let challenge = try TestChallenge.make(
            method: NSURLAuthenticationMethodServerTrust,
            trust: TestChallenge.serverTrust(presenting: other)
        )

        XCTAssertEqual(security.answer(to: challenge).0, .performDefaultHandling)
        XCTAssertFalse(try exception.makesTrusted(TestChallenge.serverTrust(presenting: other)))
    }

    func testExceptionSurvivesBeingStored() throws {
        let server = try certificate().certificate
        let exception = try XCTUnwrap(HAServerTrustException(trust: TestChallenge.serverTrust(presenting: server)))

        let restored = try JSONDecoder().decode(
            HAServerTrustException.self,
            from: JSONEncoder().encode(exception)
        )

        XCTAssertEqual(restored, exception)
        XCTAssertEqual(HAServerTrustException(data: exception.data), exception)
        XCTAssertTrue(try restored.makesTrusted(TestChallenge.serverTrust(presenting: server)))
    }

    func testChallengeWithoutATrustOrOfAnotherKindGetsTheDefaultHandling() throws {
        let server = try certificate().certificate
        let exception = try XCTUnwrap(HAServerTrustException(trust: TestChallenge.serverTrust(presenting: server)))
        let security = HAConnectionSecurity(serverTrustExceptions: [exception])

        XCTAssertEqual(
            security.answer(to: TestChallenge.make(method: NSURLAuthenticationMethodServerTrust)).0,
            .performDefaultHandling
        )
        XCTAssertEqual(
            security.answer(to: TestChallenge.make(method: NSURLAuthenticationMethodHTTPBasic)).0,
            .performDefaultHandling
        )
    }

    func testSecurityWithTheSameContentsIsEqual() throws {
        XCTAssertEqual(HAConnectionSecurity(), HAConnectionSecurity())
        XCTAssertEqual(
            try HAConnectionSecurity(clientCertificate: certificate()),
            try HAConnectionSecurity(clientCertificate: certificate())
        )
        XCTAssertNotEqual(try HAConnectionSecurity(clientCertificate: certificate()), HAConnectionSecurity())
    }
}
