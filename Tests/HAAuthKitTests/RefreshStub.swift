import Foundation
@testable import HAAuthKit
import XCTest

/// Stands in for the server's answer to a refresh: counts the requests, and can hold one back so a
/// test can act while it is in flight.
final class RefreshStub: @unchecked Sendable {
    enum Outcome {
        case success(HATokenInfo)
        case failure(Error)
    }

    private let lock = NSLock()
    private var outcome: Outcome
    private var sent: [HATokenInfo] = []
    private var gate: CheckedContinuation<Void, Never>?
    private var holdsNext = false

    init(_ outcome: Outcome) {
        self.outcome = outcome
    }

    var sentTokens: [HATokenInfo] {
        lock.lock()
        defer { lock.unlock() }
        return sent
    }

    var requestCount: Int { sentTokens.count }

    func answer(_ outcome: Outcome) {
        lock.lock()
        defer { lock.unlock() }
        self.outcome = outcome
    }

    /// Makes the next request wait for `release()`.
    func holdNextRequest() {
        lock.lock()
        defer { lock.unlock() }
        holdsNext = true
    }

    func release() {
        let gate = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            defer { self.gate = nil }
            return self.gate
        }
        gate?.resume()
    }

    /// Waits until a held request is in flight.
    func waitForHeldRequest() async {
        while !lock.withLock({ gate != nil }) {
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
    }

    func refresh(_ tokenInfo: HATokenInfo) async throws -> HATokenInfo {
        let shouldHold = lock.withLock { () -> Bool in
            sent.append(tokenInfo)
            defer { holdsNext = false }
            return holdsNext
        }

        if shouldHold {
            await withCheckedContinuation { continuation in
                lock.withLock { gate = continuation }
            }
        }

        switch lock.withLock({ outcome }) {
        case let .success(tokenInfo): return tokenInfo
        case let .failure(error): throw error
        }
    }
}
