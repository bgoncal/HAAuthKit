import Foundation

/// The answer of the login page: the redirect URI with the authorization code in its query.
public struct HAAuthorizationCallback: Equatable, Sendable {
    public let url: URL
    /// Single use and short lived: exchange it with `HAAuthAPI.token(authorizationCode:serverURL:)`.
    public let code: String
    public let state: String?

    /// - Parameter expectedState: the `state` of the request this answers, to refuse the answer of
    ///   another login. Leave `nil` when the request carried none.
    public init(url: URL, expectedState: String? = nil) throws {
        let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? {
            queryItems.first { $0.name == name }?.value
        }

        guard let code = value("code"), !code.isEmpty else {
            throw HAAuthorizationError.missingAuthorizationCode
        }

        let state = value("state")
        if let expectedState, state != expectedState {
            throw HAAuthorizationError.stateMismatch
        }

        self.url = url
        self.code = code
        self.state = state
    }
}
