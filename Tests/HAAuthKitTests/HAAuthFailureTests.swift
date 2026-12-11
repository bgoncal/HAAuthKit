import HAAuthKit
import HAAuthKitTestSupport
import XCTest

final class HAAuthFailureTests: XCTestCase {
    // MARK: - What the package throws itself

    func testCancellation() {
        for error: Error in [CancellationError(), URLError(.cancelled), URLError(.userCancelledAuthentication)] {
            guard case .cancelled = HAAuthFailure(error) else {
                return XCTFail("\(error) is a cancellation")
            }
        }
    }

    func testAddressAndLoginAnswerProblems() {
        guard case .invalidServerURL = HAAuthFailure(HAAuthorizationError.invalidServerURL) else {
            return XCTFail("an invalid address")
        }
        guard case .invalidLoginResponse(.missingAuthorizationCode) =
            HAAuthFailure(HAAuthorizationError.missingAuthorizationCode) else {
            return XCTFail("a login answer without a code")
        }
        guard case .invalidLoginResponse(.stateMismatch) = HAAuthFailure(HAAuthorizationError.stateMismatch) else {
            return XCTFail("a login answer for another login")
        }
    }

    func testTokenManagerRefusals() {
        guard case .reauthenticationRequired = HAAuthFailure(HATokenError.reauthenticationRequired) else {
            return XCTFail("a dead session")
        }
        guard case .serverURLUnavailable = HAAuthFailure(HATokenError.serverURLUnavailable) else {
            return XCTFail("no address")
        }
        XCTAssertTrue(HAAuthFailure(HATokenError.reauthenticationRequired).requiresLogin)
        XCTAssertFalse(HAAuthFailure(HATokenError.serverURLUnavailable).requiresLogin)
    }

    func testServerRefusalCarriesItsReasonAsAValue() {
        let failure = HAAuthFailure(
            HAAuthError.serverError(statusCode: 400, errorCode: "invalid_grant", error: "Sign in again")
        )

        guard case let .serverRefused(statusCode, code, description) = failure else {
            return XCTFail("a refusal")
        }
        XCTAssertEqual(statusCode, 400)
        XCTAssertEqual(code, .invalidGrant)
        XCTAssertEqual(description, "Sign in again")
        XCTAssertTrue(failure.requiresLogin)
    }

    func testRefusalFromSomethingThatDoesNotSpeakOAuthHasNoReason() {
        let failure = HAAuthFailure(HAAuthError.serverError(statusCode: 502, errorCode: nil, error: "Bad Gateway"))

        guard case .serverRefused(502, nil, "Bad Gateway") = failure else {
            return XCTFail("a refusal without a reason")
        }
        XCTAssertFalse(failure.requiresLogin)
    }

    func testAnswersThatAreNeitherTokenNorRefusal() {
        guard case .unexpectedResponse(statusCode: 401) = HAAuthFailure(HAAuthError.emptyResponse(statusCode: 401)) else {
            return XCTFail("an empty answer")
        }
        guard case .unexpectedResponse(statusCode: 200) = HAAuthFailure(HAAuthError.invalidTokenResponse) else {
            return XCTFail("an answer that is not a token")
        }
        XCTAssertFalse(HAAuthFailure(HAAuthError.emptyResponse(statusCode: 401)).requiresLogin)
    }

    func testUnreadableCertificateFile() {
        guard case .clientCertificateUnreadable(.wrongPassword) = HAAuthFailure(HAClientCertificateError.wrongPassword) else {
            return XCTFail("a wrong password")
        }
    }

    func testAFailureStaysWhatItIs() {
        guard case .clientCertificateRequired = HAAuthFailure(HAAuthFailure.clientCertificateRequired) else {
            return XCTFail("a failure wrapped twice")
        }
    }

    // MARK: - What the network reports

    func testServerThatCannotBeReached() {
        let codes: [URLError.Code] = [
            .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .timedOut,
            .networkConnectionLost,
        ]
        for code in codes {
            guard case let .serverUnreachable(error) = HAAuthFailure(URLError(code)) else {
                return XCTFail("\(code) means the server was not reached")
            }
            XCTAssertEqual(error.code, code)
        }
    }

    func testMutualTLS() {
        guard case .clientCertificateRequired = HAAuthFailure(URLError(.clientCertificateRequired)) else {
            return XCTFail("a server asking for a certificate")
        }
        guard case .clientCertificateRejected = HAAuthFailure(URLError(.clientCertificateRejected)) else {
            return XCTFail("a server turning the certificate down")
        }
    }

    func testUntrustedServerCarriesItsCertificate() throws {
        let certificate = try HAClientCertificate(
            pkcs12: ClientCertificateFixture.pkcs12,
            password: ClientCertificateFixture.password
        ).certificate
        let trust = try TestChallenge.serverTrust(presenting: certificate)
        let error = URLError(.serverCertificateUntrusted, userInfo: [NSURLErrorFailingURLPeerTrustErrorKey: trust])

        guard case let .serverCertificateUntrusted(carried) = HAAuthFailure(error) else {
            return XCTFail("an untrusted server")
        }
        XCTAssertTrue(carried === trust)

        for code: URLError.Code in [
            .serverCertificateHasUnknownRoot,
            .serverCertificateHasBadDate,
            .serverCertificateNotYetValid,
        ] {
            guard case .serverCertificateUntrusted(nil) = HAAuthFailure(URLError(code)) else {
                return XCTFail("\(code) is a certificate the system does not trust")
            }
        }
    }

    func testOtherConnectionProblems() {
        guard case .secureConnectionFailed = HAAuthFailure(URLError(.secureConnectionFailed)) else {
            return XCTFail("a failed handshake")
        }
        guard case .insecureConnectionBlocked =
            HAAuthFailure(URLError(.appTransportSecurityRequiresSecureConnection)) else {
            return XCTFail("an address App Transport Security refuses")
        }
    }

    /// WebKit and Objective-C APIs report the same failures as plain `NSError`s.
    func testSystemErrorsThatAreNotURLErrorValues() {
        let error = NSError(domain: NSURLErrorDomain, code: NSURLErrorClientCertificateRequired)

        guard case .clientCertificateRequired = HAAuthFailure(error) else {
            return XCTFail("the same failure as an NSError")
        }
    }

    /// Networking libraries wrap the system's error in one of their own.
    func testWrappedErrorsAreLookedInto() {
        let wrapped = NSError(domain: "SomeNetworkingLibrary", code: 1, userInfo: [
            NSUnderlyingErrorKey: URLError(.timedOut),
        ])

        guard case .serverUnreachable = HAAuthFailure(wrapped) else {
            return XCTFail("a wrapped timeout")
        }
    }

    func testEverythingElseIsKeptAsItCame() {
        let other = NSError(domain: "SomewhereElse", code: 7)

        guard case let .unknown(error) = HAAuthFailure(other) else {
            return XCTFail("an error the package knows nothing about")
        }
        XCTAssertEqual(error as NSError, other)
        guard case .unknown = HAAuthFailure(URLError(.badURL)) else {
            return XCTFail("a network error with no meaning for a login")
        }
    }

    func testEveryFailureDescribesItself() {
        let failures: [HAAuthFailure] = [
            .cancelled, .invalidServerURL, .serverURLUnavailable, .invalidLoginResponse(.missingAuthorizationCode),
            .reauthenticationRequired, .serverRefused(statusCode: 400, code: .invalidGrant, description: "Gone"),
            .serverRefused(statusCode: 403, code: nil, description: nil), .unexpectedResponse(statusCode: 200),
            .serverUnreachable(URLError(.timedOut)), .serverCertificateUntrusted(nil), .clientCertificateRequired,
            .clientCertificateRejected, .clientCertificateUnreadable(.invalidData),
            .secureConnectionFailed(URLError(.secureConnectionFailed)), .insecureConnectionBlocked,
            .unknown(NSError(domain: "SomewhereElse", code: 7)),
        ]

        for failure in failures {
            XCTAssertFalse(failure.localizedDescription.isEmpty, "\(failure)")
        }
        XCTAssertEqual(
            HAAuthFailure.serverRefused(statusCode: 400, code: .invalidGrant, description: "Gone").errorDescription,
            "Home Assistant refused the request (400): invalid_grant: Gone."
        )
        XCTAssertEqual(
            HAAuthFailure.serverRefused(statusCode: 403, code: nil, description: nil).errorDescription,
            "Home Assistant refused the request (403)."
        )
    }
}
