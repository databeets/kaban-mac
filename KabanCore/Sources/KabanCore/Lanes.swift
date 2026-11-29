import Foundation

/// A lane slug as the server writes it, kept as an opaque string: whether a card waits is the server's answer
/// (spec `waiting-cards`, "What waiting means"), never decided from the slug. Only `needs-input` means something
/// to the app, in the ask rule (spec `question-banners`, "What a question is").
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

    public var description: String { rawValue }
}
