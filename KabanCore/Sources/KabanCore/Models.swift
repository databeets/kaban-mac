import Foundation

/// Identifies a card on a board.
public struct CardRef: Hashable, Sendable, Comparable, CustomStringConvertible {
    public let board: String
    public let card: String

    public init(board: String, card: String) {
        self.board = board
        self.card = card
    }

    /// `<board>/<card>`, as the activity log writes it.
    public var description: String { "\(board)/\(card)" }

    public static func < (lhs: CardRef, rhs: CardRef) -> Bool {
        let left = CardOrdering.number(of: lhs.card)
        let right = CardOrdering.number(of: rhs.card)
        if left != right { return left < right }
        if lhs.card != rhs.card { return lhs.card < rhs.card }
        return lhs.board < rhs.board
    }
}

/// Card ids are opaque strings ordered by the number after the hyphen, compared as an integer.
public enum CardOrdering {
    public static func number(of id: String) -> UInt64 {
        guard let hyphen = id.lastIndex(of: "-") else { return UInt64.max }
        let digits = id[id.index(after: hyphen)...]
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return UInt64.max }
        return UInt64(digits) ?? UInt64.max
    }
}

/// Raised when an answer is not what a Kaban server sends.
public struct NotKabanError: Error, Equatable, Sendable {
    public let detail: String

    public init(_ detail: String) {
        self.detail = detail
    }
}

/// Decoding of the server's answers with the checks of design decision 1: unknown keys are ignored, and a
/// missing or mistyped required key makes the answer "not Kaban". The overview's decoding is in `Overview.swift`.
public enum KabanDecoding {
    static func jsonObject(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data, options: [])) as? [String: Any]
    }

    static func string(_ value: Any?) -> String? {
        value as? String
    }

    /// A whole number: no booleans and no fractions.
    static func integer(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let double = number.doubleValue
        guard double == double.rounded(), abs(double) < 9.0e15 else { return nil }
        return number.intValue
    }
}
