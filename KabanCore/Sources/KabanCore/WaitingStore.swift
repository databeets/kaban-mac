import Foundation

/// A card waiting for the owner, with what the menu, the window and the banners show, all from its overview entry.
public struct WaitingCard: Hashable, Sendable {
    public let ref: CardRef
    public let title: String
    public let lane: Lane
    public let boardName: String
    public let laneName: String
    /// The card asks for the owner's answer (spec `question-banners`, "What a question is").
    public let asks: Bool

    public init(ref: CardRef, title: String, lane: Lane, boardName: String, laneName: String, asks: Bool) {
        self.ref = ref
        self.title = title
        self.lane = lane
        self.boardName = boardName
        self.laneName = laneName
        self.asks = asks
    }

    init(_ entry: OverviewEntry) {
        self.init(
            ref: entry.ref, title: entry.title, lane: entry.lane, boardName: entry.boardName,
            laneName: entry.laneName, asks: entry.asks)
    }
}

/// What the store decides about banners; the app carries it out.
public enum BannerDecision: Hashable, Sendable {
    case post(CardRef)
    case withdraw(CardRef)
}

/// What the app holds of the latest applied overview answer, and the asks it has accounted for (design decision 5).
/// A value type with pure functions; the supervisor feeds it answers and acts on the decisions it returns.
public struct WaitingStore: Sendable {
    /// The latest answer's `count`.
    public private(set) var count = 0
    /// The listed cards, those that ask first, each part in the answer's order. Computed once per answer.
    public private(set) var waitingCards: [WaitingCard] = []
    /// The latest answer listed every card it counted.
    public private(set) var isComplete = true
    /// False until the first answer after launch or an address change sets the baseline.
    public private(set) var isLive = false
    /// The asks accounted for, by card, with the `lane_revision` they were seen at. Kept through an outage, and
    /// for cards a cut answer does not list. A `nil` revision is a banner an earlier run left that is held as an
    /// ask: it matches whatever `lane_revision` the card is next listed asking under, once (design, "Asks and
    /// banner decisions").
    public private(set) var asks: [CardRef: Int?] = [:]

    public init() {}

    /// Forgets everything, as after an address change.
    public mutating func reset() {
        self = WaitingStore()
    }

    /// The listed card, if the latest answer lists it.
    public func waitingCard(_ ref: CardRef) -> WaitingCard? {
        waitingCards.first { $0.ref == ref }
    }

    /// Applies an answer, which replaces everything shown: the count, and the listed cards. The first answer after
    /// launch or an address change is the baseline: its asks are known and get no banner. Every later answer
    /// (after an event, the interval, or a reconnect, compared with what was held at the loss) posts each ask not
    /// held, withdraws each held ask that ended, and withdraws then posts a card asking under another
    /// `lane_revision`. A card that a cut answer does not list keeps its ask.
    public mutating func apply(_ answer: OverviewAnswer) -> [BannerDecision] {
        let baseline = !isLive
        count = answer.count
        isComplete = answer.isComplete
        isLive = true
        let cards = answer.entries.map(WaitingCard.init)
        waitingCards = cards.filter(\.asks) + cards.filter { !$0.asks }

        var listed: Set<CardRef> = []
        var next: [CardRef: Int?] = [:]
        var decisions: [BannerDecision] = []
        for entry in answer.entries where listed.insert(entry.ref).inserted && entry.asks {
            next.updateValue(entry.laneRevision, forKey: entry.ref)
            guard !baseline else { continue }
            if let held = asks[entry.ref] {
                if held == nil || held == entry.laneRevision { continue }
                decisions.append(.withdraw(entry.ref))
            }
            decisions.append(.post(entry.ref))
        }
        // Before the baseline nothing is held, so this only runs for later answers.
        for (ref, revision) in asks.sorted(by: { $0.key < $1.key }) where next[ref] == nil {
            if listed.contains(ref) || answer.isComplete {
                decisions.append(.withdraw(ref))
            } else {
                next.updateValue(revision, forKey: ref)
            }
        }
        asks = next
        return decisions
    }

    /// The leftover banners the sweep after the first answer kept (spec `question-banners`, "Leftover banners at
    /// launch"): each card not held yet is held as an ask of unknown `lane_revision`, so that a later answer listing
    /// it asking posts nothing, and one that ends it withdraws it. Only after the first answer.
    public mutating func holdLeftovers(_ refs: Set<CardRef>) {
        guard isLive else { return }
        for ref in refs where asks[ref] == nil { asks.updateValue(nil, forKey: ref) }
    }
}
