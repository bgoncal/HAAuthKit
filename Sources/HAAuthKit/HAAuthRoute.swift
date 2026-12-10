import Foundation

/// The three requests Home Assistant's `auth/token` endpoint takes, as the form posts it expects.
enum HAAuthRoute: Equatable {
    case token(authorizationCode: String)
    case refreshToken(String)
    case revokeToken(String)

    func urlRequest(serverURL: URL, client: HAAuthClient) -> URLRequest {
        var request = URLRequest(url: serverURL.appendingPathComponent("auth/token"))
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(Self.formEncoded(parameters(client: client)).utf8)
        return request
    }

    private func parameters(client: HAAuthClient) -> [String: String] {
        switch self {
        case let .token(authorizationCode):
            return ["client_id": client.clientID, "grant_type": "authorization_code", "code": authorizationCode]
        case let .refreshToken(token):
            return ["client_id": client.clientID, "grant_type": "refresh_token", "refresh_token": token]
        case let .revokeToken(token):
            return ["action": "revoke", "token": token]
        }
    }

    /// Sorted by name, so the same request always has the same body.
    private static func formEncoded(_ parameters: [String: String]) -> String {
        parameters
            .sorted { $0.key < $1.key }
            .map { "\(escaped($0.key))=\(escaped($0.value))" }
            .joined(separator: "&")
    }

    private static func escaped(_ string: String) -> String {
        // RFC 3986 unreserved characters; everything else has a meaning in a form body or a URL.
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return string.addingPercentEncoding(withAllowedCharacters: allowed) ?? string
    }
}
