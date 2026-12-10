#if canImport(WebKit)
import Foundation
import HAAuthKit

/// How a login in the web view ended.
public struct HALoginResult: Equatable, Sendable {
    /// The address the login page handed back control with.
    public let callbackURL: URL
    /// The page the web view was on when the login finished. A server may redirect its login page to
    /// another port or scheme, and this is then the address that actually reaches it.
    public let resolvedServerURL: URL?

    public init(callbackURL: URL, resolvedServerURL: URL?) {
        self.callbackURL = callbackURL
        self.resolvedServerURL = resolvedServerURL
    }

    /// The authorization code to exchange with `HAAuthAPI.token(authorizationCode:serverURL:)`.
    public func authorizationCode(expectedState: String? = nil) throws -> String {
        try HAAuthorizationCallback(url: callbackURL, expectedState: expectedState).code
    }
}
#endif
