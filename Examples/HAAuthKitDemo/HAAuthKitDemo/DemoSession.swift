import Foundation
import HAAuthKitUI
import Observation

/// The whole of the demo's logic: one Home Assistant server, logged in to with HAAuthKit.
@Observable
final class DemoSession {
    /// A redirect URI on the client ID's own host needs no web page behind it: Home Assistant accepts
    /// it as is, and the login web view recognizes the address without ever loading it.
    static let client = HAAuthClient(
        clientID: "https://github.com/bgoncal/HAAuthKit",
        redirectURI: "https://github.com/bgoncal/HAAuthKit/auth-callback"
    )

    var serverAddress: String
    /// The login in progress; the login sheet is up while there is one.
    var login: HALoginViewModel?
    private(set) var tokens: HATokenManager?
    private(set) var serverURL: URL?
    private(set) var details: ServerDetails?
    private(set) var tokenExpiration: Date?
    private(set) var message: String?
    /// The client certificate and the trusted servers, for everything that connects.
    private(set) var security = HAConnectionSecurity()

    var isSignedIn: Bool { tokens != nil }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.serverAddress = defaults.string(forKey: Keys.serverAddress) ?? "http://homeassistant.local:8123"

        // A session from an earlier launch: its tokens and its certificate are still in the Keychain.
        if let saved = defaults.url(forKey: Keys.signedInServer), Self.tokenStore(for: saved).read() != nil {
            security = storedSecurity(for: saved)
            tokens = makeTokenManager(for: saved)
            serverURL = saved
            tokenExpiration = Self.tokenStore(for: saved).read()?.expiration
        }
    }

    // MARK: - Logging in

    func startLogin() {
        message = nil
        let address = serverAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        defaults.set(address, forKey: Keys.serverAddress)

        do {
            guard let url = URL(string: address) else {
                throw HAAuthorizationError.invalidServerURL
            }
            let request = try HAAuthorizationRequest(serverURL: url, client: Self.client)
            security = storedSecurity(for: request.serverURL)

            let login = HALoginViewModel(request: request)
            login.security = security
            self.login = login
        } catch {
            message = HAAuthFailure(error).localizedDescription
        }
    }

    /// Waits for the login page to hand back its code, and trades it for the session's tokens.
    func finish(_ login: HALoginViewModel) async {
        defer { self.login = nil }

        do {
            let result = try await login.result()
            let serverURL = login.request.serverURL
            let tokenInfo = try await HAAuthAPI(client: Self.client, transport: transport).token(
                authorizationCode: result.authorizationCode(),
                serverURL: serverURL
            )

            let manager = makeTokenManager(for: serverURL)
            manager.store(tokenInfo)
            defaults.set(serverURL, forKey: Keys.signedInServer)
            tokens = manager
            self.serverURL = serverURL
            tokenExpiration = tokenInfo.expiration
        } catch {
            report(error)
        }
    }

    // MARK: - What the server may need first

    /// The user chose to trust the certificate the system turned down.
    func trustServer(presenting trust: SecTrust, for login: HALoginViewModel) {
        guard let exception = HAServerTrustException(trust: trust) else { return }

        security.serverTrustExceptions.append(exception)
        if let data = try? JSONEncoder().encode(security.serverTrustExceptions) {
            defaults.set(data, forKey: Keys.trustExceptions(for: login.request.serverURL))
        }
        retry(login)
    }

    /// The user picked the certificate file the server asks for.
    /// - Returns: whether the file could be read with that password.
    func importClientCertificate(_ pkcs12: Data, password: String, for login: HALoginViewModel) -> Bool {
        do {
            let certificate = try HAClientCertificate(pkcs12: pkcs12, password: password)
            security.clientCertificate = certificate
            Self.certificateStore(for: login.request.serverURL).save(certificate)
            message = nil
            retry(login)
            return true
        } catch {
            message = HAAuthFailure(error).localizedDescription
            return false
        }
    }

    private func retry(_ login: HALoginViewModel) {
        login.security = security
        login.refresh()
    }

    // MARK: - Using the session

    /// Asks the server about itself, with a request signed by a token that is valid right now.
    func loadDetails() async {
        guard let tokens, let serverURL else { return }

        do {
            let token = try await tokens.validToken()
            var request = URLRequest(url: serverURL.appendingPathComponent("api/config"))
            request.setValue("Bearer \(token.accessToken)", forHTTPHeaderField: "Authorization")

            let session = URLSession(
                configuration: .ephemeral,
                delegate: APISessionDelegate(security: security),
                delegateQueue: nil
            )
            defer { session.finishTasksAndInvalidate() }
            let (data, response) = try await session.data(for: request)
            if (response as? HTTPURLResponse)?.statusCode == 401 {
                // The server no longer takes this token; the next request refreshes it.
                tokens.handleAccessTokenRejected(token.accessToken)
                message = "The server rejected the access token."
                return
            }

            details = try JSONDecoder().decode(ServerDetails.self, from: data)
            tokenExpiration = token.expiration
            message = nil
        } catch {
            report(error)
        }
    }

    func refreshToken() async {
        guard let tokens else { return }

        do {
            tokenExpiration = try await tokens.refresh().expiration
            message = nil
        } catch {
            report(error)
        }
    }

    func signOut() async {
        await tokens?.revoke()
        endSession()
    }

    // MARK: - Private helpers

    private enum Keys {
        static let serverAddress = "serverAddress"
        static let signedInServer = "signedInServer"

        static func trustExceptions(for serverURL: URL) -> String {
            "trustExceptions.\(serverURL.absoluteString)"
        }
    }

    private var transport: HAURLSessionAuthTransport {
        HAURLSessionAuthTransport(security: security)
    }

    private static var bundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? "HAAuthKitDemo"
    }

    private static func tokenStore(for serverURL: URL) -> HAKeychainTokenStore {
        HAKeychainTokenStore(service: bundleIdentifier, account: serverURL.absoluteString)
    }

    private static func certificateStore(for serverURL: URL) -> HAKeychainClientCertificateStore {
        HAKeychainClientCertificateStore(
            service: "\(bundleIdentifier).certificate",
            account: serverURL.absoluteString
        )
    }

    /// What the user settled for this server before: its certificate, and whether to trust it.
    private func storedSecurity(for serverURL: URL) -> HAConnectionSecurity {
        let exceptions = defaults.data(forKey: Keys.trustExceptions(for: serverURL))
            .flatMap { try? JSONDecoder().decode([HAServerTrustException].self, from: $0) }
        return HAConnectionSecurity(
            clientCertificate: Self.certificateStore(for: serverURL).read(),
            serverTrustExceptions: exceptions ?? []
        )
    }

    private func makeTokenManager(for serverURL: URL) -> HATokenManager {
        let manager = HATokenManager(
            serverURL: serverURL,
            client: Self.client,
            store: Self.tokenStore(for: serverURL),
            transport: transport,
            history: HARefreshTokenHistory(defaults: defaults),
            logger: .unified(subsystem: Self.bundleIdentifier)
        )
        manager.onReauthenticationRequired = { [weak self] _ in
            self?.endSession()
            self?.message = "The session ended. Log in again."
        }
        return manager
    }

    /// Says what went wrong, in the terms of what can be done about it.
    private func report(_ error: Error) {
        switch HAAuthFailure(error) {
        case .cancelled:
            // The user closed the login page.
            break
        case .reauthenticationRequired:
            // The token manager already ended the session.
            break
        case let failure where failure.requiresLogin:
            endSession()
            message = "The session ended. Log in again."
        case let failure:
            message = failure.localizedDescription
        }
    }

    private func endSession() {
        defaults.removeObject(forKey: Keys.signedInServer)
        tokens = nil
        serverURL = nil
        details = nil
        tokenExpiration = nil
    }
}
