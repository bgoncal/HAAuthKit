import Foundation

/// The address of a Home Assistant server's login page for one client.
///
/// Load `url` in a web view (`HALoginView` in `HAAuthKitUI` does it) or in the system browser,
/// and wait for a navigation `client.isCallback(_:)` recognizes: that address carries the authorization
/// code `HAAuthorizationCallback` reads and `HAAuthAPI.token(authorizationCode:serverURL:)` exchanges.
public struct HAAuthorizationRequest: Equatable, Sendable {
    /// The server's address without path, query or fragment; the address to exchange the code at.
    public let serverURL: URL
    public let client: HAAuthClient
    /// An opaque value the server hands back with the code. Home Assistant does not require one.
    public let state: String?
    /// The login page.
    public let url: URL

    public init(serverURL: URL, client: HAAuthClient, state: String? = nil) throws {
        // Without a host there is no server to show a login page.
        guard var components = URLComponents(url: serverURL, resolvingAgainstBaseURL: false),
              components.host?.isEmpty == false else {
            throw HAAuthorizationError.invalidServerURL
        }

        components.path = ""
        components.query = nil
        components.fragment = nil

        guard let baseURL = components.url else {
            throw HAAuthorizationError.invalidServerURL
        }

        components.path = "/auth/authorize"
        components.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: client.clientID),
            URLQueryItem(name: "redirect_uri", value: client.redirectURI),
        ] + (state.map { [URLQueryItem(name: "state", value: $0)] } ?? [])

        guard let url = components.url else {
            throw HAAuthorizationError.invalidServerURL
        }

        self.serverURL = baseURL
        self.client = client
        self.state = state
        self.url = url
    }

    /// For an app that builds the login address itself, for instance to keep addresses it has always
    /// produced. Nothing is checked: `url` is loaded as it is, and `serverURL` is where the code is
    /// exchanged.
    public init(url: URL, serverURL: URL, client: HAAuthClient, state: String? = nil) {
        self.url = url
        self.serverURL = serverURL
        self.client = client
        self.state = state
    }
}
