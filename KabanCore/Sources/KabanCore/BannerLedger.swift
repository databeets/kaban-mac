import Foundation

/// A banner found in Notification Centre, as the app's identifiers and `userInfo` describe it.
public enum DeliveredBanner: Hashable, Sendable {
    case card(CardRef)
    case summary
}

/// What the app must remove from Notification Centre.
public enum BannerRemoval: Hashable, Sendable {
    case card(CardRef)
    case summary
    case all

    public var entry: ActivityEntry {
        switch self {
        case .card(let ref): .withdrawn(ref)
        case .summary: .withdrawnSummary
        case .all: .withdrawnAll
        }
    }
}

/// Which banners this run has in Notification Centre, and when they go (spec `question-banners`): a card's banner
/// when the card leaves Needs input or is no longer listed; a summary once none of its cards is in Needs input;
/// everything on an address change; and, after the first full read, what an earlier run left behind.
public struct BannerLedger: Sendable {
    public static let summaryIdentifier = "needs-input.summary"

    public private(set) var posted: Set<CardRef> = []
    /// The cards the open summary counts and that are still in Needs input; `nil` when no summary is open.
    public private(set) var summary: Set<CardRef>?
    private var cleanedLeftovers = false

    public init() {}

    public static func identifier(_ ref: CardRef) -> String {
        "needs-input.\(ref.board).\(ref.card)"
    }

    public mutating func didPost(_ ref: CardRef) {
        posted.insert(ref)
    }

    public mutating func didPostSummary(_ refs: [CardRef]) {
        summary = Set(refs)
    }

    /// A card left Needs input, or is no longer listed.
    public mutating func withdraw(_ ref: CardRef) -> [BannerRemoval] {
        var removals: [BannerRemoval] = []
        if posted.remove(ref) != nil { removals.append(.card(ref)) }
        if var open = summary, open.remove(ref) != nil {
            summary = open
            if open.isEmpty {
                summary = nil
                removals.append(.summary)
            }
        }
        return removals
    }

    /// The address changed: every banner goes.
    public mutating func withdrawAll() -> [BannerRemoval] {
        posted = []
        summary = nil
        return [.all]
    }

    /// After the first complete full read since launch: removes what an earlier run left, except banners for cards
    /// still in Needs input (kept, and withdrawn later like this run's). Runs once per launch.
    public mutating func cleanUpLeftovers(delivered: [DeliveredBanner], questions: Set<CardRef>) -> [BannerRemoval] {
        guard !cleanedLeftovers else { return [] }
        cleanedLeftovers = true
        var removals: [BannerRemoval] = []
        for banner in delivered {
            switch banner {
            case .card(let ref):
                if posted.contains(ref) { continue }
                if questions.contains(ref) {
                    posted.insert(ref)
                } else {
                    removals.append(.card(ref))
                }
            case .summary:
                if summary == nil { removals.append(.summary) }
            }
        }
        return removals
    }
}
