import Foundation

/// A lane slug as the server writes it. Kept as a raw string, so a slug this app does not know
/// is held as it is and simply never counts as waiting.
public struct Lane: RawRepresentable, Hashable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let inbox = Lane(rawValue: "inbox")
    public static let propose = Lane(rawValue: "propose")
    public static let approve = Lane(rawValue: "approve")
    public static let implement = Lane(rawValue: "implement")
    public static let verify = Lane(rawValue: "verify")
    public static let needsInput = Lane(rawValue: "needs-input")
    public static let archive = Lane(rawValue: "archive")

    /// The seven lanes of every board, in board order.
    public static let all: [Lane] = [.inbox, .propose, .approve, .implement, .verify, .needsInput, .archive]

    /// The lanes in which a card waits for the owner.
    public static let waiting: Set<Lane> = [.approve, .verify, .needsInput]

    public var isWaiting: Bool { Lane.waiting.contains(self) }

    /// Position of a waiting lane in the display order: Needs input, then Approve, then Verify.
    public var waitingRank: Int? {
        switch self {
        case .needsInput: 0
        case .approve: 1
        case .verify: 2
        default: nil
        }
    }

    public var description: String { rawValue }
}
