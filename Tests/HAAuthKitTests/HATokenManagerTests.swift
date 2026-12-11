@testable import HAAuthKit
import XCTest

final class HATokenManagerTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!
    private let reauthentication = ReauthenticationRecorder()

    private static let refreshed = HATokenInfo.test(accessToken: "RefreshedAccessToken")
    private static let reauthenticated = HATokenInfo.test(
        accessToken: "ReauthenticatedAccessToken",
        refreshToken: "ReauthenticatedRefreshToken"
    )

    override func setUpWithError() throws {
        try super.setUpWithError()
        suiteName = "HATokenManagerTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private func makeManager(
        store: HATokenStore,
        refresh: RefreshStub,
        revoke: HATokenManager.Revoke? = nil
    ) -> HATokenManager {
        let manager = HATokenManager(
            store: store,
            refresh: refresh.refresh,
            revoke: revoke,
            history: HARefreshTokenHistory(defaults: defaults),
            historyIdentifier: "server"
        )
        manager.onReauthenticationRequired = { [reauthentication] in reauthentication.record($0) }
        return manager
    }

    /// A store whose access token already lapsed, so asking for a token goes through a refresh.
    private func expiredStore() -> HAInMemoryTokenStore {
        HAInMemoryTokenStore(token: .test(expiresIn: -10))
    }

    // MARK: - Handing out the stored token

    func testValidStoredTokenIsHandedOutWithoutAskingTheServer() async throws {
        let refresh = RefreshStub(.success(Self.refreshed))
        let manager = makeManager(store: HAInMemoryTokenStore(token: .test()), refresh: refresh)

        let token = try await manager.validToken()

        XCTAssertEqual(token.accessToken, "AccessToken")
        XCTAssertEqual(manager.currentToken?.accessToken, "AccessToken")
        XCTAssertEqual(refresh.requestCount, 0)
    }

    /// A token with seconds left would lapse while the request it signs is in flight.
    func testTokenInItsLastMinuteIsRefreshed() async throws {
        let refresh = RefreshStub(.success(Self.refreshed))
        let manager = makeManager(store: HAInMemoryTokenStore(token: .test(expiresIn: 30)), refresh: refresh)

        XCTAssertNil(manager.currentToken)
        let token = try await manager.validToken()

        XCTAssertEqual(token.accessToken, "RefreshedAccessToken")
        XCTAssertEqual(refresh.requestCount, 1)
    }

    func testExpiredTokenIsRefreshedAndStored() async throws {
        let store = expiredStore()
        let refresh = RefreshStub(.success(Self.refreshed))
        let manager = makeManager(store: store, refresh: refresh)

        let token = try await manager.validToken()

        XCTAssertEqual(token.accessToken, "RefreshedAccessToken")
        XCTAssertEqual(store.read()?.accessToken, "RefreshedAccessToken")
        XCTAssertEqual(refresh.sentTokens.map(\.refreshToken), ["RefreshToken"])
        // The stored token is good again, so the next caller asks nobody.
        _ = try await manager.validToken()
        XCTAssertEqual(refresh.requestCount, 1)
    }

    func testRefreshAsksTheServerEvenForAValidToken() async throws {
        let store = HAInMemoryTokenStore(token: .test())
        let refresh = RefreshStub(.success(Self.refreshed))
        let manager = makeManager(store: store, refresh: refresh)

        let token = try await manager.refresh()

        XCTAssertEqual(token.accessToken, "RefreshedAccessToken")
        XCTAssertEqual(store.read()?.accessToken, "RefreshedAccessToken")
        XCTAssertEqual(refresh.requestCount, 1)
    }

    func testCallersAtTheSameMomentShareOneRefresh() async throws {
        let refresh = RefreshStub(.success(Self.refreshed))
        refresh.holdNextRequest()
        let manager = makeManager(store: expiredStore(), refresh: refresh)

        async let first = manager.validToken()
        async let second = manager.refresh()
        async let third = manager.externalAuthPayload(forceRefresh: true)
        await refresh.waitForHeldRequest()
        // Let the other callers reach the manager while the first refresh is still out.
        try await Task.sleep(nanoseconds: 50_000_000)
        refresh.release()

        let tokens = try await [first.accessToken, second.accessToken, third.accessToken]
        XCTAssertEqual(tokens, Array(repeating: "RefreshedAccessToken", count: 3))
        XCTAssertEqual(refresh.requestCount, 1)
    }

    // MARK: - A refused refresh token

    /// One revoked session must not turn into a run of refusals at the server: only the first
    /// request can be known to be worth sending.
    func testServerIsAskedOnlyOnceWhateverDrivesTheRefresh() async {
        let refresh = RefreshStub(.failure(HAAuthError.invalidGrant))
        let manager = makeManager(store: expiredStore(), refresh: refresh)

        let first = await assertThrows { try await manager.externalAuthPayload(forceRefresh: true) }
        XCTAssertEqual(first as? HAAuthError, .invalidGrant)
        XCTAssertEqual(refresh.requestCount, 1)

        for _ in 0 ..< 2 {
            let viaToken = await assertThrows { try await manager.validToken() }
            XCTAssertEqual(viaToken as? HATokenError, .reauthenticationRequired)
            let viaPayload = await assertThrows { try await manager.externalAuthPayload(forceRefresh: false) }
            XCTAssertEqual(viaPayload as? HATokenError, .reauthenticationRequired)
            let viaRefresh = await assertThrows { try await manager.refresh() }
            XCTAssertEqual(viaRefresh as? HATokenError, .reauthenticationRequired)
        }

        XCTAssertEqual(refresh.requestCount, 1)
    }

    func testReauthenticationIsRequestedOncePerRejection() async {
        let refresh = RefreshStub(.failure(HAAuthError.invalidGrant))
        let manager = makeManager(store: expiredStore(), refresh: refresh)

        for _ in 0 ..< 5 {
            _ = await assertThrows { try await manager.validToken() }
        }

        XCTAssertEqual(reauthentication.reasons, [.refreshTokenRejected(.invalidGrant)])
    }

    func testReauthenticationIsRequestedOnTheMainThread() async {
        let refresh = RefreshStub(.failure(HAAuthError.invalidGrant))
        let manager = makeManager(store: expiredStore(), refresh: refresh)
        let calledOnMain = expectation(description: "called on the main thread")
        manager.onReauthenticationRequired = { _ in
            XCTAssertTrue(Thread.isMainThread)
            calledOnMain.fulfill()
        }

        _ = await assertThrows { try await manager.validToken() }

        // Already called by the time the caller hears about the failure.
        await fulfillment(of: [calledOnMain], timeout: 0)
    }

    /// A refusal from something in front of Home Assistant reads the same to the caller.
    func testEveryRefusalStatusLatches() async {
        for statusCode in [401, 403] {
            let refresh = RefreshStub(.failure(
                HAAuthError.serverError(statusCode: statusCode, errorCode: nil, error: "Forbidden")
            ))
            let manager = makeManager(store: expiredStore(), refresh: refresh)

            _ = await assertThrows { try await manager.validToken() }
            _ = await assertThrows { try await manager.validToken() }

            XCTAssertEqual(refresh.requestCount, 1, "status \(statusCode)")
        }
    }

    /// A refresh that fails because the server was unreachable or broke recovers on its own, so it
    /// must stay retriable: latching it would strand a working installation behind a login prompt.
    func testTransientFailureIsRetried() async {
        let failures: [Error] = [
            HAAuthError.serverError(statusCode: 500, errorCode: "internal_error", error: nil),
            HAAuthError.emptyResponse(statusCode: 401),
            URLError(.timedOut),
        ]

        for failure in failures {
            let refresh = RefreshStub(.failure(failure))
            let manager = makeManager(store: expiredStore(), refresh: refresh)

            _ = await assertThrows { try await manager.validToken() }
            _ = await assertThrows { try await manager.validToken() }

            XCTAssertEqual(refresh.requestCount, 2, "\(failure)")
        }
        XCTAssertEqual(reauthentication.reasons, [])
    }

    /// Logging back in stores a token minted from a fresh authorization code, which is what lifts
    /// the refusal: the manager outlives the login, so nothing else would.
    func testLoggingInAgainLetsTheNewTokenThrough() async throws {
        let store = expiredStore()
        let refresh = RefreshStub(.failure(HAAuthError.invalidGrant))
        let manager = makeManager(store: store, refresh: refresh)
        _ = await assertThrows { try await manager.validToken() }

        refresh.answer(.success(Self.refreshed))
        var login = Self.reauthenticated
        login.expiration = Date(timeIntervalSinceNow: -10)
        manager.store(login)

        let token = try await manager.validToken()
        XCTAssertEqual(token.accessToken, "RefreshedAccessToken")
        XCTAssertEqual(refresh.sentTokens.map(\.refreshToken), ["RefreshToken", "ReauthenticatedRefreshToken"])
    }

    // MARK: - Answers that arrive late

    /// A login while a refresh of the previous session is in flight stores a new session; the
    /// refresh answering afterwards must not put the previous one back.
    func testRefreshFinishingAfterALoginKeepsTheNewSession() async throws {
        let store = expiredStore()
        let refresh = RefreshStub(.success(Self.refreshed))
        refresh.holdNextRequest()
        let manager = makeManager(store: store, refresh: refresh)

        let pending = Task { try await manager.validToken() }
        await refresh.waitForHeldRequest()
        manager.store(Self.reauthenticated)
        refresh.release()
        _ = try await pending.value

        XCTAssertEqual(store.read(), Self.reauthenticated)
    }

    func testRefreshFinishingAfterRevocationIsNotUsed() async {
        let store = expiredStore()
        let refresh = RefreshStub(.success(Self.refreshed))
        refresh.holdNextRequest()
        let manager = makeManager(store: store, refresh: refresh)

        let pending = Task { try await manager.validToken() }
        await refresh.waitForHeldRequest()
        manager.handleTokenRevoked()
        refresh.release()
        let error = await assertThrows { try await pending.value }

        XCTAssertEqual(error as? HATokenError, .reauthenticationRequired)
        XCTAssertEqual(store.read()?.accessToken, "AccessToken")
        XCTAssertEqual(store.read()?.refreshToken, "")
        XCTAssertEqual(reauthentication.reasons, [])
    }

    /// The previous session being refused after the user already signed in again says nothing about
    /// the new one, so it must not send them back to the login.
    func testRefusalArrivingAfterALoginDoesNotRequestReauthentication() async {
        let store = expiredStore()
        let refresh = RefreshStub(.failure(HAAuthError.invalidGrant))
        refresh.holdNextRequest()
        let manager = makeManager(store: store, refresh: refresh)

        let pending = Task { try await manager.validToken() }
        await refresh.waitForHeldRequest()
        manager.store(Self.reauthenticated)
        refresh.release()
        _ = await assertThrows { try await pending.value }

        XCTAssertEqual(reauthentication.reasons, [])
        XCTAssertEqual(store.read(), Self.reauthenticated)
    }

    /// The callback runs on the main actor, and getting there takes a moment. A login stored in that
    /// moment must not be answered with a request to log in.
    func testLoginStoredWhileTheRefusalWaitsForTheMainActorIsNotAnsweredWithAPrompt() async {
        let store = expiredStore()
        let refresh = RefreshStub(.failure(HAAuthError.invalidGrant))
        let manager = makeManager(store: store, refresh: refresh)
        let main = BusyMainActor()
        await main.occupy()

        let pending = Task { try await manager.validToken() }
        await waitUntil { refresh.requestCount == 1 }
        // Long enough for the refusal to be queued behind the busy main actor.
        try? await Task.sleep(nanoseconds: 100_000_000)
        manager.store(Self.reauthenticated)
        main.release()
        _ = await assertThrows { try await pending.value }

        XCTAssertEqual(reauthentication.reasons, [])
        XCTAssertEqual(store.read(), Self.reauthenticated)
    }

    func testLoginStoredWhileTheMissingTokenReportWaitsForTheMainActorIsNotAnsweredWithAPrompt() async {
        let store = HAInMemoryTokenStore()
        let manager = makeManager(store: store, refresh: RefreshStub(.success(Self.refreshed)))
        let main = BusyMainActor()
        await main.occupy()

        let pending = Task { try await manager.validToken() }
        try? await Task.sleep(nanoseconds: 100_000_000)
        manager.store(Self.reauthenticated)
        main.release()
        _ = await assertThrows { try await pending.value }
        XCTAssertEqual(reauthentication.reasons, [])

        // The session that login started can still lose its credentials, and that is reported.
        store.update { $0 = nil }
        _ = await assertThrows { try await manager.validToken() }
        XCTAssertEqual(reauthentication.reasons, [.missingRefreshToken])
    }

    private func waitUntil(_ condition: () -> Bool) async {
        let deadline = Date(timeIntervalSinceNow: 10)
        while !condition(), Date() < deadline {
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
    }

    // MARK: - No refresh token

    /// With no request going out, the refusal is the only place the user can learn that a login is
    /// needed; and every caller runs into it, so it is reported once rather than per call.
    func testMissingCredentialsAreNeverSentAndReportedOnce() async {
        let stores = [
            HAInMemoryTokenStore(),
            HAInMemoryTokenStore(token: HATokenInfo(accessToken: "", refreshToken: "", expiration: .distantPast)),
        ]

        for store in stores {
            let recorder = ReauthenticationRecorder()
            let refresh = RefreshStub(.success(Self.refreshed))
            let manager = makeManager(store: store, refresh: refresh)
            manager.onReauthenticationRequired = { recorder.record($0) }

            XCTAssertNil(manager.currentToken)
            for _ in 0 ..< 3 {
                let error = await assertThrows { try await manager.validToken() }
                XCTAssertEqual(error as? HATokenError, .reauthenticationRequired)
            }
            _ = await assertThrows { try await manager.externalAuthPayload(forceRefresh: true) }

            XCTAssertEqual(recorder.reasons, [.missingRefreshToken])
            XCTAssertEqual(refresh.requestCount, 0)
        }
    }

    /// Logging out is deliberate and reported to nobody, but the session a later login starts can
    /// lose its credentials like any other.
    func testMissingCredentialsAreReportedAgainForANewSession() async {
        let store = HAInMemoryTokenStore(token: .test())
        let manager = makeManager(store: store, refresh: RefreshStub(.success(Self.refreshed)))
        manager.handleTokenRevoked()
        _ = await assertThrows { try await manager.validToken() }
        XCTAssertEqual(reauthentication.reasons, [])

        manager.store(Self.reauthenticated)
        store.update { $0 = nil }
        _ = await assertThrows { try await manager.validToken() }

        XCTAssertEqual(reauthentication.reasons, [.missingRefreshToken])
    }

    func testManagerWithoutACallbackStillRefuses() async {
        let manager = HATokenManager(
            store: HAInMemoryTokenStore(),
            refresh: RefreshStub(.success(Self.refreshed)).refresh
        )

        let error = await assertThrows { try await manager.validToken() }

        XCTAssertEqual(error as? HATokenError, .reauthenticationRequired)
        XCTAssertNil(manager.onReauthenticationRequired)
        XCTAssertFalse(manager.isAnsweredByAnotherServer)
    }

    // MARK: - Ending the session

    func testRevokeAsksTheServerAndForgetsTheRefreshToken() async {
        let store = HAInMemoryTokenStore(token: .test())
        let refresh = RefreshStub(.success(Self.refreshed))
        let revoked = ReauthenticationRecorder()
        let manager = makeManager(store: store, refresh: refresh, revoke: { tokenInfo in
            revoked.record(.refreshTokenRejected(.serverError(
                statusCode: 0,
                errorCode: tokenInfo.refreshToken,
                error: nil
            )))
        })

        await manager.revoke()

        XCTAssertEqual(revoked.reasons.count, 1)
        XCTAssertEqual(store.read()?.accessToken, "AccessToken")
        XCTAssertEqual(store.read()?.refreshToken, "")
        XCTAssertEqual(store.read()?.expiration, .distantPast)
    }

    /// Logging out revokes the refresh token along with the access token, so neither is sent again,
    /// and a deliberate log out is not answered with a prompt to log in.
    func testRevokedSessionIsNeverSentAndNotReported() async {
        let refresh = RefreshStub(.success(Self.refreshed))
        let manager = makeManager(store: HAInMemoryTokenStore(token: .test()), refresh: refresh)

        manager.handleTokenRevoked()

        XCTAssertNil(manager.currentToken)
        let viaToken = await assertThrows { try await manager.validToken() }
        XCTAssertEqual(viaToken as? HATokenError, .reauthenticationRequired)
        _ = await assertThrows { try await manager.externalAuthPayload(forceRefresh: true) }
        XCTAssertEqual(refresh.requestCount, 0)
        XCTAssertEqual(reauthentication.reasons, [])
    }

    func testRevokeWithoutARevokerOnlyForgets() async {
        let store = HAInMemoryTokenStore(token: .test())
        let manager = makeManager(store: store, refresh: RefreshStub(.success(Self.refreshed)))

        await manager.revoke()

        XCTAssertEqual(store.read()?.refreshToken, "")
    }

    // MARK: - A rejected access token

    /// The server answered 401 for a token whose expiration said it was fine: it is not handed out
    /// again, and the next caller gets a refreshed one.
    func testRejectedAccessTokenIsRefreshedInsteadOfReused() async throws {
        let store = HAInMemoryTokenStore(token: .test())
        let refresh = RefreshStub(.success(Self.refreshed))
        let manager = makeManager(store: store, refresh: refresh)

        manager.handleAccessTokenRejected("AccessToken")

        XCTAssertNil(manager.currentToken)
        XCTAssertEqual(store.read()?.expiration, .distantPast)
        let token = try await manager.validToken()
        XCTAssertEqual(token.accessToken, "RefreshedAccessToken")
        XCTAssertEqual(refresh.requestCount, 1)
    }

    /// A store may drop a write that changes nothing but the expiration; the rejection holds anyway.
    func testRejectionHoldsEvenWhenTheStoreKeepsTheExpiration() async throws {
        let store = ExpirationKeepingStore(token: .test())
        let refresh = RefreshStub(.success(Self.refreshed))
        let manager = makeManager(store: store, refresh: refresh)

        manager.handleAccessTokenRejected("AccessToken")

        XCTAssertNil(manager.currentToken)
        let token = try await manager.validToken()
        XCTAssertEqual(token.accessToken, "RefreshedAccessToken")
    }

    /// A refresh may have already replaced the token by the time the 401 lands.
    func testRejectionOfASupersededTokenLeavesTheCurrentOneAlone() {
        let store = HAInMemoryTokenStore(token: .test())
        let manager = makeManager(store: store, refresh: RefreshStub(.success(Self.refreshed)))

        manager.handleAccessTokenRejected("AnOlderAccessToken")

        XCTAssertEqual(manager.currentToken?.accessToken, "AccessToken")
        XCTAssertNotEqual(store.read()?.expiration, .distantPast)
    }

    // MARK: - The frontend's token

    func testExternalAuthPayloadCarriesTheTokenAndItsRemainingLifetime() async throws {
        let now = Date(timeIntervalSinceReferenceDate: 20000)
        let store = HAInMemoryTokenStore(token: HATokenInfo(
            accessToken: "AccessToken",
            refreshToken: "RefreshToken",
            expiration: now.addingTimeInterval(900)
        ))
        let manager = HATokenManager(
            store: store,
            refresh: RefreshStub(.success(Self.refreshed)).refresh,
            now: { now }
        )

        let payload = try await manager.externalAuthPayload(forceRefresh: false)

        XCTAssertEqual(payload, HAExternalAuthPayload(accessToken: "AccessToken", expiresIn: 900))
        XCTAssertEqual(payload.dictionary["access_token"] as? String, "AccessToken")
        XCTAssertEqual(payload.dictionary["expires_in"] as? Int, 900)
    }

    func testForcedExternalAuthPayloadRefreshes() async throws {
        let refresh = RefreshStub(.success(Self.refreshed))
        let manager = makeManager(store: HAInMemoryTokenStore(token: .test()), refresh: refresh)

        let payload = try await manager.externalAuthPayload(forceRefresh: true)

        XCTAssertEqual(payload.accessToken, "RefreshedAccessToken")
        XCTAssertEqual(refresh.requestCount, 1)
    }

    // MARK: - Two servers at one address

    func testTokenAcceptedAgainAfterARefusalIsAnsweredByAnotherServer() async throws {
        let store = expiredStore()
        let refresh = RefreshStub(.failure(HAAuthError.invalidGrant))
        let firstLaunch = makeManager(store: store, refresh: refresh)
        _ = await assertThrows { try await firstLaunch.validToken() }
        XCTAssertFalse(makeManager(store: store, refresh: refresh).isAnsweredByAnotherServer)

        // A relaunch forgets the refusal and asks again, and this time the token is taken.
        refresh.answer(.success(Self.refreshed))
        let relaunched = makeManager(store: store, refresh: refresh)
        _ = try await relaunched.validToken()

        XCTAssertTrue(relaunched.isAnsweredByAnotherServer)
    }

    func testTokenRefusedRightAfterALoginIsAnsweredByAnotherServer() async {
        let store = HAInMemoryTokenStore()
        let refresh = RefreshStub(.failure(HAAuthError.invalidGrant))
        let manager = makeManager(store: store, refresh: refresh)
        manager.store(.test(expiresIn: -10))

        _ = await assertThrows { try await manager.validToken() }

        XCTAssertTrue(manager.isAnsweredByAnotherServer)
    }

    /// Only `invalid_grant` is the server saying it does not have the token.
    func testOtherRefusalsAreNotCountedAgainstTheAddress() async {
        let store = HAInMemoryTokenStore()
        let refresh = RefreshStub(.failure(HAAuthError.serverError(statusCode: 403, errorCode: nil, error: nil)))
        let manager = makeManager(store: store, refresh: refresh)
        manager.store(.test(expiresIn: -10))

        _ = await assertThrows { try await manager.validToken() }

        XCTAssertFalse(manager.isAnsweredByAnotherServer)
    }

    // MARK: - Talking to the server itself

    func testManagerBuiltFromAnAddressRefreshesAndRevokesThere() async throws {
        let transport = MockTransport { _ in MockTransport.json(["access_token": "New", "expires_in": 1800]) }
        let store = expiredStore()
        let manager = HATokenManager(serverURL: .testServer, client: .test, store: store, transport: transport)

        let token = try await manager.validToken()
        await manager.revoke()

        XCTAssertEqual(token.accessToken, "New")
        XCTAssertEqual(transport.requests.map(\.url?.absoluteString), Array(
            repeating: "http://127.0.0.1:9/auth/token",
            count: 2
        ))
        XCTAssertEqual(transport.lastForm, ["action": "revoke", "token": "RefreshToken"])
        XCTAssertEqual(store.read()?.refreshToken, "")
    }

    func testManagerWithoutAnAddressSendsNothing() async {
        let transport = MockTransport()
        let store = expiredStore()
        let manager = HATokenManager(serverURL: { nil }, client: .test, store: store, transport: transport)

        let error = await assertThrows { try await manager.validToken() }
        await manager.revoke()

        XCTAssertEqual(error as? HATokenError, .serverURLUnavailable)
        XCTAssertTrue(transport.requests.isEmpty)
        XCTAssertEqual(store.read()?.refreshToken, "")
    }

    func testErrorsDescribeThemselves() {
        XCTAssertNotNil(HATokenError.reauthenticationRequired.errorDescription)
        XCTAssertNotNil(HATokenError.serverURLUnavailable.errorDescription)
        XCTAssertNotEqual(
            HATokenError.reauthenticationRequired.errorDescription,
            HATokenError.serverURLUnavailable.errorDescription
        )
    }
}
