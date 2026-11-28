import Foundation

/// When to read the overview (design decision 3): at most one request open, at most one waiting, whatever the
/// number of events. A pure value with no clock and no network; the supervisor keeps one per connection attempt,
/// and starts the read it is told to whenever a call returns a reason.
///
/// "Calls for a read" is spec `waiting-cards`, "Which events call for a read": an event's own id sorts after the
/// `last_event` of the latest applied answer, or that is `null`. While a request is open an event cannot be
/// compared with the answer not received yet, so only the newest id is kept, and decided on once the answer comes
/// ("Events during a read").
public struct ReadScheduler: Sendable {
    /// An overview request is open.
    public private(set) var isOpen = false
    /// The interval fell due while a request was open.
    private var periodicWanted = false
    /// The applied answer's `last_event`: `.none` before the first answer, `.some(nil)` for `null`.
    private var lastEvent: String?? = .none
    /// The newest event id received while the current request is open.
    private var newestSeen: String?

    public init() {}

    /// The read of a connection attempt, which opens the first request.
    public mutating func connect() -> RereadReason {
        isOpen = true
        return .connect
    }

    /// A stream message with its own id: `.event` when it calls for a read now, `nil` otherwise.
    public mutating func event(_ id: String) -> RereadReason? {
        if isOpen {
            if newestSeen.map({ EventID.isAfter(id, $0) }) ?? true { newestSeen = id }
            return nil
        }
        guard callsForRead(id) else { return nil }
        isOpen = true
        return .event
    }

    /// The open request was answered and its answer applied: the read that must follow, or `nil`.
    public mutating func answered(lastEvent answered: String?) -> RereadReason? {
        lastEvent = .some(answered)
        let eventWanted = newestSeen.map { callsForRead($0) } ?? false
        let wanted: RereadReason? = eventWanted ? .event : (periodicWanted ? .periodic : nil)
        newestSeen = nil
        periodicWanted = false
        isOpen = wanted != nil
        return wanted
    }

    /// The 60 seconds since the last answered read have passed: `.periodic` now, or after the open request.
    public mutating func intervalElapsed() -> RereadReason? {
        guard !isOpen else {
            periodicWanted = true
            return nil
        }
        isOpen = true
        return .periodic
    }

    private func callsForRead(_ id: String) -> Bool {
        switch lastEvent {
        case .none: true
        case .some(let last): EventID.isAfter(id, last)
        }
    }
}
