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

    /// The address changed: every banner goes, and a sweep of leftovers not done yet is dropped, since the
    /// earlier run's banners went too.
    public mutating func withdrawAll() -> [BannerRemoval] {
        posted = []
        summary = nil
        cleanedLeftovers = true
        return [.all]
    }

    /// The sweep after the first overview answer since launch (spec `question-banners`, "Leftover banners at
    /// launch"): the leftover card banners in `kept` stay and are withdrawn later like this run's; every other card
    /// banner and every summary an earlier run left is removed. Which stay is decided with that answer
    /// (`LeftoverSweep`). Runs once per launch, and not after an address change.
    public mutating func cleanUpLeftovers(delivered: [DeliveredBanner], kept: Set<CardRef>) -> [BannerRemoval] {
        guard !cleanedLeftovers else { return [] }
        cleanedLeftovers = true
        var removals: [BannerRemoval] = []
        for banner in delivered {
            switch banner {
            case .card(let ref):
                if posted.contains(ref) { continue }
                if kept.contains(ref) {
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

/// Which leftover card banners of an earlier run the first overview answer after a launch keeps (spec
/// `question-banners`, "Leftover banners at launch"): those it lists asking, and, when it lists fewer cards than it
/// counts, those it does not list. The answer's own judgement of completeness (`OverviewAnswer.isComplete`) decides.
public struct LeftoverSweep: Equatable, Sendable {
    /// The listed cards that ask for an answer.
    public let asking: Set<CardRef>
    /// Every listed card.
    public let listed: Set<CardRef>
    /// The answer lists every card it counts.
    public let isComplete: Bool

    public init(_ answer: OverviewAnswer) {
        asking = Set(answer.entries.filter(\.asks).map(\.ref))
        listed = Set(answer.entries.map(\.ref))
        isComplete = answer.isComplete
    }

    public func kept(_ leftovers: Set<CardRef>) -> Set<CardRef> {
        leftovers.filter { asking.contains($0) || !(listed.contains($0) || isComplete) }
    }
}
