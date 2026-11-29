import Foundation

/// One entry of the overview's `waiting-on-me` group, with the keys the app reads (design decision 1).
public struct OverviewEntry: Hashable, Sendable {
    public let id: String
    public let board: String
    public let title: String
    public let lane: Lane
    public let laneRevision: Int
    /// The card's open questions; empty when the key is absent or `null`.
    public let openQuestions: [String]
    public let boardName: String
    public let laneName: String

    public init(
        id: String, board: String, title: String, lane: Lane, laneRevision: Int, openQuestions: [String] = [],
        boardName: String, laneName: String
    ) {
        self.id = id
        self.board = board
        self.title = title
        self.lane = lane
        self.laneRevision = laneRevision
        self.openQuestions = openQuestions
        self.boardName = boardName
        self.laneName = laneName
    }

    public var ref: CardRef { CardRef(board: board, card: id) }

    /// The card asks for the owner's answer (spec `question-banners`, "What a question is"): it is in Needs input,
    /// or it has an open question. Being listed in `waiting-on-me` is the other half, given by the answer itself.
    public var asks: Bool {
        lane == .needsInput || !openQuestions.isEmpty
    }
}

/// An answer to `GET /api/v1/overview?group=waiting-on-me&limit=500`, reduced to what the app reads.
public struct OverviewAnswer: Hashable, Sendable {
    /// The id of the last event the server had sent when it answered, or `nil` before the first.
    public let lastEvent: String?
    /// The group's `count`: how many cards wait, which may be more than the entries listed.
    public let count: Int
    /// The listed entries, in the server's order.
    public let entries: [OverviewEntry]

    public init(lastEvent: String?, count: Int, entries: [OverviewEntry]) {
        self.lastEvent = lastEvent
        self.count = count
        self.entries = entries
    }

    /// Every card the answer counts is listed (spec `waiting-cards`, "Answers that list fewer cards than they
    /// count").
    public var isComplete: Bool {
        count <= entries.count
    }
}

/// The order of the server's event ids: strings compared code point by code point (design decision 1).
public enum EventID {
    /// Whether `id` sorts after `last`; every id sorts after a `last` of `nil` (no event yet).
    public static func isAfter(_ id: String, _ last: String?) -> Bool {
        guard let last else { return true }
        return last.unicodeScalars.lexicographicallyPrecedes(id.unicodeScalars)
    }
}

extension KabanDecoding {
    /// The group the app reads.
    public static let waitingGroup = "waiting-on-me"

    /// Decodes an overview answer with the checks of spec `server-connection`, "What an overview answer must hold"
    /// and "What an overview entry must hold". Everything the app does not read is ignored.
    public static func overview(from data: Data) throws(NotKabanError) -> OverviewAnswer {
        guard let object = jsonObject(data) else { throw NotKabanError("overview is not a JSON object") }
        let lastEvent: String?
        switch object["last_event"] {
        case is NSNull: lastEvent = nil
        case let text as String: lastEvent = text
        default: throw NotKabanError("overview without last_event")
        }
        guard let groups = object["groups"] as? [Any] else { throw NotKabanError("overview without groups") }
        let waiting = groups.compactMap { $0 as? [String: Any] }.filter { string($0["group"]) == waitingGroup }
        guard waiting.count == 1, let group = waiting.first else {
            throw NotKabanError("overview with \(waiting.count) waiting-on-me groups")
        }
        guard let count = integer(group["count"]), count >= 0 else {
            throw NotKabanError("waiting-on-me without a count")
        }
        guard let list = group["entries"] as? [Any] else { throw NotKabanError("waiting-on-me without entries") }
        var entries: [OverviewEntry] = []
        entries.reserveCapacity(list.count)
        for item in list {
            entries.append(try entry(item))
        }
        return OverviewAnswer(lastEvent: lastEvent, count: count, entries: entries)
    }

    private static func entry(_ item: Any) throws(NotKabanError) -> OverviewEntry {
        guard let entry = item as? [String: Any], let card = entry["card"] as? [String: Any],
            let id = string(card["id"]), let board = string(card["board"]), let title = string(card["title"]),
            let lane = string(card["lane"]), let laneRevision = integer(card["lane_revision"]),
            let boardName = string(entry["board_name"]), let laneName = string(entry["lane_name"])
        else {
            throw NotKabanError(
                "overview entry without a card's id, board, title, lane or lane_revision, a board_name or a lane_name")
        }
        let openQuestions: [String]
        switch card["open_questions"] {
        case nil, is NSNull: openQuestions = []
        case let list as [Any]:
            let ids = list.compactMap { $0 as? String }
            guard ids.count == list.count else { throw NotKabanError("open_questions holds something other than ids") }
            openQuestions = ids
        default: throw NotKabanError("open_questions is not a list")
        }
        return OverviewEntry(
            id: id, board: board, title: title, lane: Lane(rawValue: lane), laneRevision: laneRevision,
            openQuestions: openQuestions, boardName: boardName, laneName: laneName)
    }
}
