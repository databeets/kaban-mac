import Foundation

/// The time source for every delay, deadline and timer in the core, so that tests can run them on a fake clock.
public protocol KabanClock: Sendable {
    /// Monotonic time since an arbitrary origin.
    func now() -> Duration
    /// Suspends for the duration; throws `CancellationError` when the task is cancelled.
    func sleep(for duration: Duration) async throws
}

/// The real clock.
public struct SystemClock: KabanClock {
    private let origin = ContinuousClock.now

    public init() {}

    public func now() -> Duration {
        ContinuousClock.now - origin
    }

    /// Sleeps with a tolerance of 50 ms. Without one the system may coalesce the timer by a fraction of its
    /// length (measured on 2026-11-28: 0.23 s late on a 4-second delay), and the retry timing allows 0.5 s.
    public static let tolerance: Duration = .milliseconds(50)

    public func sleep(for duration: Duration) async throws {
        try await Task.sleep(for: duration, tolerance: SystemClock.tolerance)
    }
}

extension Duration {
    /// The duration in seconds, as a `Double`.
    public var seconds: Double {
        let parts = components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }
}
