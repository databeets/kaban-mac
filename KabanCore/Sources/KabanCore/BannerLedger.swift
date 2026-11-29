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
/// everything on an address change; and, after the first overview answer, what an earlier run left behind.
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

    /// After the first overview answer since launch (spec `question-banners`, "Leftover banners at launch"):
    /// removes every summary an earlier run left, and every card banner it left whose card that answer lists
    /// without asking or, when the answer lists every card it counts, does not list. The other leftover card banners
    /// stay, are withdrawn later like this run's, and are returned, so that the store holds them as asks. Runs once
    /// per launch.
    public mutating func cleanUpLeftovers(delivered: [DeliveredBanner], answer: LeftoverSweep)
        -> (removals: [BannerRemoval], kept: Set<CardRef>)
    {
        guard !cleanedLeftovers else { return ([], []) }
        cleanedLeftovers = true
        var removals: [BannerRemoval] = []
        var kept: Set<CardRef> = []
        for banner in delivered {
            switch banner {
            case .card(let ref):
                if posted.contains(ref) { continue }
                if answer.asking.contains(ref) || !(answer.listed.contains(ref) || answer.isComplete) {
                    posted.insert(ref)
                    kept.insert(ref)
                } else {
                    removals.append(.card(ref))
                }
            case .summary:
                if summary == nil { removals.append(.summary) }
            }
        }
        return (removals, kept)
    }
}

/// What the leftover-banner sweep needs of the first overview answer after a launch.
public struct LeftoverSweep: Equatable, Sendable {
    /// The listed cards that ask for an answer.
    public var asking: Set<CardRef>
    /// Every listed card.
    public var listed: Set<CardRef>
    /// The answer lists every card it counts.
    public var isComplete: Bool

    public init(asking: Set<CardRef>, listed: Set<CardRef>, isComplete: Bool) {
        self.asking = asking
        self.listed = listed
        self.isComplete = isComplete
    }
}
