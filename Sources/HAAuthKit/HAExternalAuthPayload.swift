import Foundation

/// The answer to the Home Assistant frontend's `getExternalAuth` message, for apps that show the
/// frontend in a web view and sign it in themselves (`?external_auth=1`).
public struct HAExternalAuthPayload: Equatable, Sendable {
    public let accessToken: String
    /// Seconds until the access token expires.
    public let expiresIn: Int

    public init(accessToken: String, expiresIn: Int) {
        self.accessToken = accessToken
        self.expiresIn = expiresIn
    }

    /// The payload as the frontend's callback takes it.
    public var dictionary: [String: Any] {
        ["access_token": accessToken, "expires_in": expiresIn]
    }
}
