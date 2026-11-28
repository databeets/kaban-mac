import Foundation

/// A board as the board list gives it: its key and its name.
public struct BoardInfo: Hashable, Sendable {
    public let key: String
    public let name: String

    public init(key: String, name: String) {
        self.key = key
        self.name = name
    }
}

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

/// A card as a list read gives it, with the fields the app uses.
public struct CardSnapshot: Hashable, Sendable {
    public let id: String
    public let board: String
    public let title: String
    public let lane: Lane
    public let revision: Int

    public init(id: String, board: String, title: String, lane: Lane, revision: Int) {
        self.id = id
        self.board = board
        self.title = title
        self.lane = lane
        self.revision = revision
    }

    public var ref: CardRef { CardRef(board: board, card: id) }
}

/// A `card.moved` event, with the keys the app uses.
public struct MoveEvent: Hashable, Sendable {
    public let board: String
    public let card: String
    public let lane: Lane
    public let from: Lane?
    public let revision: Int

    public init(board: String, card: String, lane: Lane, from: Lane?, revision: Int) {
        self.board = board
        self.card = card
        self.lane = lane
        self.from = from
        self.revision = revision
    }

    public var ref: CardRef { CardRef(board: board, card: card) }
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

/// Decoding of the server's answers with the checks of design decision 1: unknown keys are ignored; a missing
/// or mistyped required key makes a list answer "not Kaban" and makes an event ignored.
public enum KabanDecoding {
    public static func boards(from data: Data) throws(NotKabanError) -> [BoardInfo] {
        guard let object = jsonObject(data), let list = object["boards"] as? [Any] else {
            throw NotKabanError("board list is not a JSON object with a boards list")
        }
        var boards: [BoardInfo] = []
        for item in list {
            guard let board = item as? [String: Any], let key = string(board["key"]), let name = string(board["name"])
            else { throw NotKabanError("board without key or name") }
            boards.append(BoardInfo(key: key, name: name))
        }
        return boards
    }

    public static func cards(from data: Data) throws(NotKabanError) -> [CardSnapshot] {
        guard let object = jsonObject(data), let list = object["cards"] as? [Any] else {
            throw NotKabanError("card list is not a JSON object with a cards list")
        }
        var cards: [CardSnapshot] = []
        for item in list {
            guard let card = item as? [String: Any], let id = string(card["id"]), let board = string(card["board"]),
                let title = string(card["title"]), let lane = string(card["lane"]),
                let revision = integer(card["revision"])
            else { throw NotKabanError("card without id, board, title, lane or revision") }
            cards.append(
                CardSnapshot(id: id, board: board, title: title, lane: Lane(rawValue: lane), revision: revision))
        }
        return cards
    }

    /// Decodes the data of a `card.moved` message; `nil` when it is not such an object.
    public static func moveEvent(from data: String) -> MoveEvent? {
        guard let object = jsonObject(Data(data.utf8)), let board = string(object["board"]),
            let card = string(object["card"]), let lane = string(object["lane"]),
            let revision = integer(object["revision"])
        else { return nil }
        let from: Lane?
        switch object["from"] {
        case nil, is NSNull: from = nil
        case let text as String: from = Lane(rawValue: text)
        default: return nil
        }
        return MoveEvent(board: board, card: card, lane: Lane(rawValue: lane), from: from, revision: revision)
    }

    private static func jsonObject(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data, options: [])) as? [String: Any]
    }

    private static func string(_ value: Any?) -> String? {
        value as? String
    }

    private static func integer(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let double = number.doubleValue
        guard double == double.rounded(), abs(double) < 9.0e15 else { return nil }
        return number.intValue
    }
}
