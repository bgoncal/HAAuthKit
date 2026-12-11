import Foundation

/// Keeps the main thread busy until released, so that work waiting for the main actor stays queued
/// while a test changes something behind it.
final class BusyMainActor: @unchecked Sendable {
    private let released = DispatchSemaphore(value: 0)

    /// Returns once the main thread is held.
    func occupy() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { [released] in
                continuation.resume()
                released.wait()
            }
        }
    }

    func release() {
        released.signal()
    }
}
