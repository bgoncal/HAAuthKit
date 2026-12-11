import Foundation

/// Hands out a valid access token for one server, refreshing it when needed, and goes quiet once
/// the server has said the session is over.
///
/// Ask it for a token before every request rather than keeping one around:
///
/// ```swift
/// let manager = HATokenManager(serverURL: url, client: client, store: store)
/// manager.onReauthenticationRequired = { _ in showLogin() }
/// request.setValue("Bearer \(try await manager.validToken().accessToken)", forHTTPHeaderField: "Authorization")
/// ```
///
/// What it takes care of:
/// - Every caller that needs a refresh at the same moment shares one request.
/// - A refresh token the server refused is never sent again. Home Assistant logs each refused
///   attempt as a failed login and bans an address that keeps trying, so after a refusal the manager
///   fails with `HATokenError.reauthenticationRequired` without asking the server, until a login
///   stores new tokens.
/// - An access token the server rejected before its expiration (`handleAccessTokenRejected(_:)`) is
///   not handed out again.
/// - An answer that arrives after a new login replaced the session is not written over it.
public final class HATokenManager: @unchecked Sendable {
    public typealias Refresh = @Sendable (HATokenInfo) async throws -> HATokenInfo
    public typealias Revoke = @Sendable (HATokenInfo) async -> Void

    /// Called on the main actor when only a new login can bring the session back: the server
    /// refused the refresh token, or there is none. Called once per dead session, however many
    /// callers run into it; every one of them gets `HATokenError.reauthenticationRequired`.
    ///
    /// Not called for a session this manager ended itself (`revoke()`, `handleTokenRevoked()`).
    public var onReauthenticationRequired: (@MainActor @Sendable (HAReauthenticationReason) -> Void)? {
        get { state.read { $0.onReauthenticationRequired } }
        set { state.mutate { $0.onReauthenticationRequired = newValue } }
    }

    private struct State {
        /// Access tokens the server refused while their stored expiration still said they were valid.
        ///
        /// Tracked in memory because marking the token expired in the store cannot be relied on: a
        /// store is free to treat a write that changes nothing but the expiration as no change at
        /// all (`HATokenInfo` equality ignores it). Without this, every reconnect and every request
        /// keeps re-sending a token the server has already rejected, which Home Assistant logs as
        /// invalid auth and eventually answers with an IP ban.
        var rejectedAccessTokens = Set<String>()
        /// Refresh tokens the server answered with `400...403`, and revoked ones.
        ///
        /// A refresh token dies only when it is gone server-side (the user deleted the session from
        /// their profile, logged out, or the instance was restored from a backup) and nothing but a
        /// new login brings it back, so every retry is guaranteed to fail. Each one costs Home
        /// Assistant a `Login attempt or request with invalid authentication` warning and raises the
        /// "Login attempt failed" notification, because `/auth/token` is decorated with core's
        /// `log_invalid_auth`. Without this, one revoked session became sixteen refusals in
        /// twenty-two seconds in the field: a websocket reconnect, a web view asking for its token
        /// and background timers each drive their own refresh while the login prompt waits for the
        /// user, and sharing one refresh only collapses the ones that overlap.
        ///
        /// Keyed by the refresh token itself so logging back in clears it for free: a login stores
        /// a token minted from a fresh authorization code, which this set does not contain.
        ///
        /// Membership means "the server said to log in again", which is not quite the same as "this
        /// token is gone": the whole `400...403` range lands here, so a reverse proxy answering 403
        /// for its own reasons latches a token that was never revoked. That is deliberate: the user
        /// is sent to the login either way, and going quiet is better than hammering an endpoint
        /// that is refusing us. It is also why the set is in memory rather than persisted: a
        /// relaunch is the escape hatch that asks once more and heals a token that only looked dead.
        var rejectedRefreshTokens = Set<String>()
        /// Whether the missing refresh token was already reported, so it is reported once.
        var missingRefreshTokenReported = false
        /// The refresh every caller shares while it is on its way.
        var refresh: Task<HATokenInfo, Error>?
        var onReauthenticationRequired: (@MainActor @Sendable (HAReauthenticationReason) -> Void)?
    }

    private let tokenStore: HATokenStore
    private let performRefresh: Refresh
    private let performRevoke: Revoke?
    private let history: HARefreshTokenHistory?
    private let historyIdentifier: String
    private let now: @Sendable () -> Date
    private let logger: HAAuthLogger
    private let state = Protected(State())

    /// A manager whose requests go wherever the app's own networking sends them.
    ///
    /// - Parameters:
    ///   - store: the server's tokens.
    ///   - refresh: mints a new token from the one given, typically `HAAuthAPI.refresh(_:serverURL:)`.
    ///     Throw `HAAuthError` for the server's refusals: that is how a dead session is recognized.
    ///   - revoke: ends the session server-side, typically `HAAuthAPI.revoke(refreshToken:serverURL:)`.
    ///   - history: detects two Home Assistant systems answering one address; see
    ///     `HARefreshTokenHistory`. Off when `nil`.
    ///   - historyIdentifier: what `history` files this server under.
    ///   - now: the clock expirations are compared with.
    public init(
        store: HATokenStore,
        refresh: @escaping Refresh,
        revoke: Revoke? = nil,
        history: HARefreshTokenHistory? = nil,
        historyIdentifier: String = "default",
        now: @escaping @Sendable () -> Date = { Date() },
        logger: HAAuthLogger = .disabled
    ) {
        self.tokenStore = store
        self.performRefresh = refresh
        self.performRevoke = revoke
        self.history = history
        self.historyIdentifier = historyIdentifier
        self.now = now
        self.logger = logger
    }

    /// A manager that talks to the server itself.
    ///
    /// - Parameter serverURL: where the server is right now. Asked before each request, for apps that
    ///   reach a server at one address at home and another one away.
    public convenience init(
        serverURL: @escaping @Sendable () -> URL?,
        client: HAAuthClient,
        store: HATokenStore,
        transport: HAAuthTransport = HAURLSessionAuthTransport(),
        history: HARefreshTokenHistory? = nil,
        historyIdentifier: String = "default",
        logger: HAAuthLogger = .disabled
    ) {
        let api = HAAuthAPI(client: client, transport: transport)
        self.init(
            store: store,
            refresh: { tokenInfo in
                guard let serverURL = serverURL() else {
                    throw HATokenError.serverURLUnavailable
                }
                return try await api.refresh(tokenInfo, serverURL: serverURL)
            },
            revoke: { tokenInfo in
                guard let serverURL = serverURL() else { return }
                await api.revoke(refreshToken: tokenInfo.refreshToken, serverURL: serverURL)
            },
            history: history,
            historyIdentifier: historyIdentifier,
            logger: logger
        )
    }

    /// A manager that talks to a server at a fixed address.
    public convenience init(
        serverURL: URL,
        client: HAAuthClient,
        store: HATokenStore,
        transport: HAAuthTransport = HAURLSessionAuthTransport(),
        history: HARefreshTokenHistory? = nil,
        logger: HAAuthLogger = .disabled
    ) {
        self.init(
            serverURL: { serverURL },
            client: client,
            store: store,
            transport: transport,
            history: history,
            historyIdentifier: serverURL.absoluteString,
            logger: logger
        )
    }

    // MARK: - Getting a token

    /// The stored token when it can still be used as it is, without asking the server: it exists,
    /// has more than a minute left, and the server has not rejected it.
    public var currentToken: HATokenInfo? {
        let tokenInfo = storedToken

        // Signing a request with an empty token only asks the server to log an invalid
        // authentication, so the caller goes to the refresh path, which reports that a login is needed.
        if tokenInfo.accessToken.isEmpty {
            logger.log(.error, "No access token stored, refusing to sign with it")
            return nil
        }

        if state.read({ $0.rejectedAccessTokens.contains(tokenInfo.accessToken) }) {
            logger.log(.error, "Token \(tokenInfo.accessToken.hash) was rejected by the server, refusing to reuse it")
            return nil
        }

        // A full minute early, so a token never lapses while the request it signs is in flight.
        if tokenInfo.isExpired(at: now()) {
            let seconds = Int(now().timeIntervalSince(tokenInfo.expiration))
            logger.log(.error, "Token \(tokenInfo.accessToken.hash) is expired by \(seconds) seconds")
            return nil
        }

        return tokenInfo
    }

    /// A token that is good to sign a request with: the stored one, or a refreshed one when the
    /// stored one is no longer usable.
    public func validToken() async throws -> HATokenInfo {
        if let currentToken {
            return currentToken
        }

        let refreshed = try await refresh()
        logger.log(.info, "providing token \(refreshed.accessToken.hash)")
        return refreshed
    }

    /// Asks the server for a new access token whatever the state of the stored one, and stores it.
    @discardableResult
    public func refresh() async throws -> HATokenInfo {
        switch nextRefresh() {
        case let .refused(reportingMissingRefreshToken):
            if reportingMissingRefreshToken {
                await requireReauthentication(.missingRefreshToken) { [self] in
                    // A login may have been stored while this waited for the main actor.
                    guard storedToken.refreshToken.isEmpty else {
                        state.mutate { $0.missingRefreshTokenReported = false }
                        return false
                    }
                    return true
                }
            }
            throw HATokenError.reauthenticationRequired
        case let .running(task):
            return try await task.value
        }
    }

    /// What to answer the Home Assistant frontend's `getExternalAuth` message with.
    /// - Parameter forceRefresh: the `force` field of the message, set when the frontend's token
    ///   was rejected.
    public func externalAuthPayload(forceRefresh: Bool) async throws -> HAExternalAuthPayload {
        let tokenInfo: HATokenInfo
        if forceRefresh {
            logger.log(.info, "forcing a refresh of token")
            tokenInfo = try await refresh()
        } else {
            logger.log(.info, "using existing token")
            tokenInfo = try await validToken()
        }

        logger.log(.info, "creating webview token with \(tokenInfo.accessToken.hash)")
        return HAExternalAuthPayload(
            accessToken: tokenInfo.accessToken,
            expiresIn: Int(tokenInfo.expiration.timeIntervalSince(now()))
        )
    }

    // MARK: - Telling the manager what happened

    /// Call once a login produced tokens, to store them as the server's session.
    public func store(_ tokenInfo: HATokenInfo) {
        tokenStore.update { $0 = tokenInfo }
        // A new session, so losing its refresh token would be news again.
        state.mutate { $0.missingRefreshTokenReported = false }
        history?.recordIssue(of: tokenInfo.refreshToken, for: historyIdentifier)
    }

    /// Call when the server answered a request with HTTP 401 for an access token this manager handed
    /// out. The expiration said the token was still valid, yet the server rejected it, typically
    /// because the session was deleted server-side or the server was restored from a backup.
    ///
    /// From then on the token is never handed out again: the next `validToken()` goes through a
    /// refresh, which either mints a working token or ends in `onReauthenticationRequired`.
    public func handleAccessTokenRejected(_ rejectedToken: String) {
        // A refresh may have already replaced the token by the time the 401 lands; only the
        // currently stored token must be invalidated, never its fresh successor.
        guard storedToken.accessToken == rejectedToken else { return }
        logger.log(.error, "Server rejected access token \(rejectedToken.hash) before its expiration; forcing refresh")
        state.mutate { $0.rejectedAccessTokens.insert(rejectedToken) }
        tokenStore.update { stored in
            guard stored?.accessToken == rejectedToken else { return }
            stored?.expiration = .distantPast
        }
    }

    /// Ends the session: asks the server to revoke it, then forgets the refresh token whatever the
    /// server answered.
    public func revoke() async {
        await performRevoke?(storedToken)
        handleTokenRevoked()
    }

    /// Call when the session was ended by other means than `revoke()`, such as the frontend logging
    /// out. Home Assistant drops the refresh token and with it every access token minted from it, so
    /// neither is sent again.
    ///
    /// The stored refresh token is cleared so the revocation outlives this process. The access token
    /// stays, which tells a logged-out session from a store that never held one.
    public func handleTokenRevoked() {
        let revokedToken = storedToken
        logger.log(.info, "Access token \(revokedToken.accessToken.hash) was revoked")
        state.mutate { state in
            state.rejectedAccessTokens.insert(revokedToken.accessToken)
            state.rejectedRefreshTokens.insert(revokedToken.refreshToken)
            // Logging out is deliberate, so nothing needs to tell the user to log in again.
            state.missingRefreshTokenReported = true
        }
        tokenStore.update {
            $0 = HATokenInfo(
                accessToken: revokedToken.accessToken,
                refreshToken: "",
                expiration: .distantPast
            )
        }
    }

    /// Whether the stored refresh token has been both accepted and refused by whatever answers the
    /// server's address, meaning two Home Assistant systems answer it. Always `false` without a
    /// `history`.
    public var isAnsweredByAnotherServer: Bool {
        history?.isAnsweredByAnotherServer(storedToken.refreshToken, for: historyIdentifier) ?? false
    }

    // MARK: - Private helpers

    private enum NextRefresh {
        case refused(reportingMissingRefreshToken: Bool)
        case running(Task<HATokenInfo, Error>)
    }

    /// An empty store behaves like one holding empty tokens: nothing to sign with, nothing to refresh.
    private var storedToken: HATokenInfo {
        tokenStore.read() ?? HATokenInfo(accessToken: "", refreshToken: "", expiration: .distantPast)
    }

    private func nextRefresh() -> NextRefresh {
        state.mutate { state in
            let tokenInfo = storedToken

            // Both reasons mean the same to the caller: the user has to log in again, and until they
            // do, the quietest thing to do at the server is nothing.
            if tokenInfo.refreshToken.isEmpty {
                logger.log(.error, "Not refreshing: no refresh token stored")
                let alreadyReported = state.missingRefreshTokenReported
                state.missingRefreshTokenReported = true
                return .refused(reportingMissingRefreshToken: !alreadyReported)
            }

            if state.rejectedRefreshTokens.contains(tokenInfo.refreshToken) {
                logger.log(
                    .error,
                    "Not refreshing: refresh token \(tokenInfo.refreshToken.hash) was already refused by the server"
                )
                return .refused(reportingMissingRefreshToken: false)
            }

            if let refresh = state.refresh {
                logger.log(.info, "using the refresh already running")
                return .running(refresh)
            }

            logger.log(.info, "starting a refresh")
            let refresh = Task { try await self.refresh(tokenInfo) }
            state.refresh = refresh
            return .running(refresh)
        }
    }

    private func refresh(_ tokenInfo: HATokenInfo) async throws -> HATokenInfo {
        do {
            let refreshed = try await performRefresh(tokenInfo)

            // Revoked while the refresh was on its way: its answer belongs to a session that is over.
            if state.read({ $0.rejectedRefreshTokens.contains(tokenInfo.refreshToken) }) {
                throw HATokenError.reauthenticationRequired
            }

            // A login while this refresh was in flight stored a new session; writing this answer
            // would put the previous one back.
            var didStore = false
            tokenStore.update { stored in
                guard stored?.refreshToken == tokenInfo.refreshToken else { return }
                stored = refreshed
                didStore = true
            }

            if didStore {
                logger.log(.info, "stored the refreshed token")
                history?.recordAcceptance(
                    of: tokenInfo.refreshToken,
                    storing: refreshed.refreshToken,
                    for: historyIdentifier
                )
            } else {
                logger.log(.info, "not storing the refreshed token, the session was replaced")
            }

            state.mutate { $0.refresh = nil }
            return refreshed
        } catch {
            let refusal = (error as? HAAuthError).flatMap { $0.shouldRequireReauthentication ? $0 : nil }

            // The refusal is on record before the shared refresh is cleared, so a caller arriving in
            // between is refused instead of sending the token the server just turned down.
            if let refusal {
                state.mutate { $0.rejectedRefreshTokens.insert(tokenInfo.refreshToken) }
                if case let .serverError(_, errorCode, _) = refusal, errorCode == "invalid_grant" {
                    history?.recordRefusal(of: tokenInfo.refreshToken, for: historyIdentifier)
                }
            }
            state.mutate { $0.refresh = nil }

            logger.log(.error, "refresh token got error: \(error)")

            // A refusal of a session that a login has since replaced says nothing about the new one,
            // so it must not send the user back to the login. Looked at on the main actor, where the
            // callback runs, so that a login stored while this waited for it still counts.
            if let refusal {
                await requireReauthentication(.refreshTokenRejected(refusal)) { [self] in
                    storedToken.refreshToken == tokenInfo.refreshToken
                }
            }

            throw error
        }
    }

    /// Runs the callback on the main actor and waits for it, so it has run by the time any caller
    /// learns that its token request failed.
    /// - Parameter isStillTrue: asked on the main actor right before the callback, since getting
    ///   there takes a moment in which the session may have been replaced.
    private func requireReauthentication(
        _ reason: HAReauthenticationReason,
        if isStillTrue: @escaping @Sendable () -> Bool
    ) async {
        let callback = onReauthenticationRequired
        await MainActor.run {
            guard isStillTrue() else { return }
            callback?(reason)
        }
    }
}
