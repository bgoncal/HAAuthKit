import Foundation
@testable import HAAuthKit
import XCTest

/// Answers the token endpoint's requests from a closure and keeps what was sent.
final class MockTransport: HAAuthTransport, @unchecked Sendable {
    typealias Answer = (statusCode: Int, body: Data)

    private let lock = NSLock()
    private var sent: [URLRequest] = []
    private var handler: (URLRequest) throws -> Answer

    init(_ handler: @escaping (URLRequest) throws -> Answer = { _ in (200, Data()) }) {
        self.handler = handler
    }

    var requests: [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return sent
    }

    /// The form fields of the last request.
    var lastForm: [String: String] {
        guard let body = requests.last?.httpBody, let form = String(data: body, encoding: .utf8) else {
            return [:]
        }
        let items = URLComponents(string: "?\(form)")?.queryItems ?? []
        return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let handler = record(request)
        let answer = try handler(request)
        let response = try XCTUnwrap(HTTPURLResponse(
            url: XCTUnwrap(request.url),
            statusCode: answer.statusCode,
            httpVersion: nil,
            headerFields: nil
        ))
        return (answer.body, response)
    }

    private func record(_ request: URLRequest) -> (URLRequest) throws -> Answer {
        lock.lock()
        defer { lock.unlock() }
        sent.append(request)
        return handler
    }

    static func json(_ object: [String: Any], statusCode: Int = 200) -> Answer {
        // swiftlint:disable:next force_try
        (statusCode, try! JSONSerialization.data(withJSONObject: object))
    }
}
