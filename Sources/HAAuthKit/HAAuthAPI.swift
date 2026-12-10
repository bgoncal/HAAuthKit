import Foundation

/// Home Assistant's token endpoint: trades an authorization code for tokens, renews an access token,
/// and ends a session.
public struct HAAuthAPI: Sendable {
    public let client: HAAuthClient
    public let transport: HAAuthTransport
    private let now: @Sendable () -> Date

    /// - Parameter now: the clock a token's expiration is counted from.
    public init(
        client: HAAuthClient,
        transport: HAAuthTransport = HAURLSessionAuthTransport(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.client = client
        self.transport = transport
        self.now = now
    }

    /// Exchanges the authorization code a login ended with for the session's tokens.
    /// - Parameter serverURL: the address the login ran against (`HAAuthorizationRequest.serverURL`).
    public func token(authorizationCode: String, serverURL: URL) async throws -> HATokenInfo {
        try await send(.token(authorizationCode: authorizationCode), serverURL: serverURL, refreshing: nil)
    }

    /// Mints a new access token. Home Assistant normally keeps the refresh token as it is, so the
    /// result carries `tokenInfo`'s unless the server named the one to use next.
    public func refresh(_ tokenInfo: HATokenInfo, serverURL: URL) async throws -> HATokenInfo {
        try await send(.refreshToken(tokenInfo.refreshToken), serverURL: serverURL, refreshing: tokenInfo)
    }

    /// Asks the server to end the session `refreshToken` belongs to, which also kills every access
    /// token minted from it. Best effort: the server answers the same whether or not it knew the
    /// token, and a failure to reach it leaves nothing to do but forget the tokens anyway.
    public func revoke(refreshToken: String, serverURL: URL) async {
        guard !refreshToken.isEmpty else { return }
        _ = try? await transport.data(for: HAAuthRoute.revokeToken(refreshToken).urlRequest(
            serverURL: serverURL,
            client: client
        ))
    }

    private func send(_ route: HAAuthRoute, serverURL: URL, refreshing previous: HATokenInfo?) async throws
        -> HATokenInfo {
        let (data, response) = try await transport.data(for: route.urlRequest(serverURL: serverURL, client: client))

        guard (200 ..< 300).contains(response.statusCode) else {
            throw Self.error(statusCode: response.statusCode, data: data)
        }

        guard let answer = try? JSONDecoder().decode(TokenResponse.self, from: data),
              let refreshToken = answer.refreshToken ?? previous?.refreshToken else {
            throw HAAuthError.invalidTokenResponse
        }

        return HATokenInfo(
            accessToken: answer.accessToken,
            refreshToken: refreshToken,
            expiration: now().addingTimeInterval(answer.expiresIn)
        )
    }

    private static func error(statusCode: Int, data: Data) -> HAAuthError {
        guard !data.isEmpty else {
            return .emptyResponse(statusCode: statusCode)
        }

        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return .serverError(
                statusCode: statusCode,
                errorCode: json["error"] as? String,
                error: json["error_description"] as? String
            )
        }

        return .serverError(statusCode: statusCode, errorCode: nil, error: String(data: data, encoding: .utf8))
    }

    private struct TokenResponse: Decodable {
        let accessToken: String
        let refreshToken: String?
        let expiresIn: TimeInterval

        private enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case refreshToken = "refresh_token"
            case expiresIn = "expires_in"
        }
    }
}
