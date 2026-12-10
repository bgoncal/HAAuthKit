import Foundation

/// How an app introduces itself to Home Assistant when a user signs in.
///
/// Home Assistant follows IndieAuth, so there is nothing to register on the server: the client ID is
/// the address of a web page you control, and the redirect URI is where the login page sends the
/// authorization code. The server accepts a redirect URI that is on the client ID's own host, or one
/// the page at the client ID advertises with `<link rel="redirect_uri" href="myapp://auth-callback">`,
/// which is how an app gets the code back on a custom URL scheme.
public struct HAAuthClient: Equatable, Sendable {
    public var clientID: String
    public var redirectURI: String

    public init(clientID: String, redirectURI: String) {
        self.clientID = clientID
        self.redirectURI = redirectURI
    }

    /// The scheme of the redirect URI, which is what to register as a URL scheme when the login runs
    /// in the system browser.
    public var callbackScheme: String? {
        URLComponents(string: redirectURI)?.scheme
    }

    /// Whether `url` is the login page handing back control, as opposed to one more page of the login.
    public func isCallback(_ url: URL) -> Bool {
        guard let redirect = URLComponents(string: redirectURI),
              let candidate = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = redirect.scheme else {
            return false
        }

        return candidate.scheme?.lowercased() == scheme.lowercased()
            && candidate.host?.lowercased() == redirect.host?.lowercased()
            && candidate.port == redirect.port
            && Self.normalized(candidate.path) == Self.normalized(redirect.path)
    }

    private static func normalized(_ path: String) -> String {
        path == "/" ? "" : path
    }
}
