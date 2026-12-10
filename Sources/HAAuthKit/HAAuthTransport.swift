import Foundation

/// Sends the token endpoint's requests. `HAURLSessionAuthTransport` is the default; conform your own
/// type to route them through the networking stack an app already has, with its TLS and proxy setup.
///
/// A transport reports only that the exchange happened: it returns whatever status the server
/// answered and leaves judging it to `HAAuthAPI`, throwing only when no answer arrived.
public protocol HAAuthTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
}
