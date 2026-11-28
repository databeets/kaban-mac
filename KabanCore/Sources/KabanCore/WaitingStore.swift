import Foundation

/// A card waiting for the owner, with what the menu, the window and the banners show.
public struct WaitingCard: Hashable, Sendable {
    public let ref: CardRef
    public let boardName: String
    public let lane: Lane
    public let title: String?

    public init(ref: CardRef, boardName: String, lane: Lane, title: String?) {
        self.ref = ref
        self.boardName = boardName
        self.lane = lane
        self.title = title
    }

    /// Needs input, then Approve, then Verify; then by the number in the id, ascending.
    public static func displayOrder(_ lhs: WaitingCard, _ rhs: WaitingCard) -> Bool {
        let left = lhs.lane.waitingRank ?? Int.max
        let right = rhs.lane.waitingRank ?? Int.max
        if left != right { return left < right }
        return lhs.ref < rhs.ref
    }
}

/// What the store decides about banners; the app carries it out.
public enum BannerDecision: Hashable, Sendable {
    case post(CardRef)
    case withdraw(CardRef)
}

/// What an event asks for besides the update itself.
public enum ReadRequest: Hashable, Sendable {
    /// The board is unknown: read the board list and that board's cards.
    case newBoard(String)
    /// The card is unknown on a known board: read that board's cards to learn its title.
    case titles(String)
}

/// The result of applying an event.
public struct EventOutcome: Equatable, Sendable {
    public var banners: [BannerDecision] = []
    public var read: ReadRequest?
}

/// The cards the app knows, merged from reads and events by revision, and the questions it has accounted for
/// (design decision 7). A value type with pure functions; the supervisor feeds it and acts on what it returns.
public struct WaitingStore: Sendable {
    struct Record: Hashable, Sendable {
        var lane: Lane
        var revision: Int
        var title: String?
    }

    public private(set) var boards: [String: BoardInfo] = [:]
    private(set) var cards: [CardRef: Record] = [:]
    /// Boards whose cards have been read at least once.
    public private(set) var readBoards: Set<String> = []
    /// False until the first full read after launch or an address change sets the baseline.
    public private(set) var isLive = false
    /// Cards in Needs input that have been accounted for (in the baseline, or decided for a banner), with the
    /// revision at which they were. A card seen in Needs input at a higher revision left and was asked again.
    private var questions: [CardRef: Int] = [:]
    /// Reads in flight: full reads (every board) and one-board reads, by board.
    private var fullReadsInFlight = 0
    private var boardReadsInFlight: [String: Int] = [:]
    /// Events received while a read of their board was in flight, highest revision per card: applied on top of
    /// that read's answer when it does not list the card or lists it at a lower revision.
    private var recorded: [CardRef: Record] = [:]

    public init() {}

    /// Forgets everything, as after an address change.
    public mutating func reset() {
        self = WaitingStore()
    }

    public var knownQuestions: Set<CardRef> { Set(questions.keys) }

    public var count: Int {
        cards.values.reduce(0) { $0 + ($1.lane.isWaiting ? 1 : 0) }
    }

    public func lane(of ref: CardRef) -> Lane? {
        cards[ref]?.lane
    }

    public func revision(of ref: CardRef) -> Int? {
        cards[ref]?.revision
    }

    public func title(of ref: CardRef) -> String? {
        cards[ref]?.title
    }

    public func waitingCard(_ ref: CardRef) -> WaitingCard? {
        guard let record = cards[ref], record.lane.isWaiting else { return nil }
        return WaitingCard(
            ref: ref, boardName: boards[ref.board]?.name ?? ref.board, lane: record.lane, title: record.title)
    }

    /// The waiting cards in display order.
    public var waitingCards: [WaitingCard] {
        cards.keys.compactMap { waitingCard($0) }.sorted(by: WaitingCard.displayOrder)
    }

    /// The cards in Needs input.
    public var questionCards: Set<CardRef> {
        Set(cards.filter { $0.value.lane == .needsInput }.keys)
    }

    /// Applies a `card.moved` event. A card entering Needs input gets a banner decision even before the baseline:
    /// only cards already there at the first full read are exempt.
    public mutating func apply(_ event: MoveEvent) -> EventOutcome {
        var outcome = EventOutcome()
        let ref = event.ref
        if boards[event.board] == nil || !readBoards.contains(event.board) {
            outcome.read = .newBoard(event.board)
        } else if cards[ref] == nil {
            outcome.read = .titles(event.board)
        }
        merge(ref, lane: event.lane, revision: event.revision, title: nil)
        if fullReadsInFlight > 0 || boardReadsInFlight[event.board] != nil {
            if (recorded[ref]?.revision ?? Int.min) < event.revision {
                recorded[ref] = Record(lane: event.lane, revision: event.revision, title: nil)
            }
        }
        outcome.banners = reconcile([ref], posting: true)
        return outcome
    }

    /// Records the board list from a partial read (a new board).
    public mutating func applyBoardList(_ list: [BoardInfo]) {
        for board in list { boards[board.key] = board }
    }

    /// Call when a read of one board's cards starts (a new board, or a title read).
    public mutating func beginBoardRead(_ board: String) {
        boardReadsInFlight[board, default: 0] += 1
    }

    /// Call when a one-board read failed: nothing it would have changed is changed.
    public mutating func abandonBoardRead(_ board: String) {
        endBoardRead(board)
    }

    /// Call when a full read starts, so that events arriving during it are applied on top of its answers.
    public mutating func beginFullRead() {
        fullReadsInFlight += 1
    }

    /// Call when a full read failed: the held state stays as it was.
    public mutating func abandonFullRead() {
        endFullRead()
    }

    /// Applies one board's cards from a read outside a full read, replacing that board's cards the same way a full
    /// read replaces everything.
    public mutating func applyCards(_ list: [CardSnapshot], board: String) -> [BannerDecision] {
        defer { endBoardRead(board) }
        let before = cards.keys.filter { $0.board == board }
        var next: [CardRef: Record] = [:]
        for card in list where card.board == board {
            next[card.ref] = Record(lane: card.lane, revision: card.revision, title: card.title)
        }
        overlayRecorded(on: &next) { $0.board == board }
        for ref in before { cards[ref] = nil }
        cards.merge(next) { _, new in new }
        readBoards.insert(board)
        return reconcile(Array(Set(before).union(next.keys)), posting: isLive)
    }

    /// Applies a complete full read, which replaces what is held: boards and cards it does not list are dropped,
    /// and every listed card takes the state the server gave, whatever was held before (a server restarted on other
    /// data is believed). Only an event recorded while the read was in flight, for a card the answer does not list
    /// or lists at a lower revision, is applied on top. The first full read sets the baseline: cards it lists in
    /// Needs input get no banner, unless such an event moved them there.
    public mutating func applyFullRead(boards list: [BoardInfo], cards lists: [String: [CardSnapshot]])
        -> [BannerDecision]
    {
        defer { endFullRead() }
        let before = Set(cards.keys)
        var next: [CardRef: Record] = [:]
        for (board, cardList) in lists {
            for card in cardList where card.board == board {
                next[card.ref] = Record(lane: card.lane, revision: card.revision, title: card.title)
            }
        }
        overlayRecorded(on: &next) { _ in true }
        cards = next
        boards = Dictionary(list.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        readBoards = Set(lists.keys).intersection(boards.keys)
        let posting = isLive
        isLive = true
        return reconcile(Array(before.union(next.keys)), posting: posting)
    }

    private func overlayRecorded(on next: inout [CardRef: Record], where include: (CardRef) -> Bool) {
        for (ref, event) in recorded where include(ref) {
            if let read = next[ref] {
                if event.revision > read.revision {
                    next[ref] = Record(lane: event.lane, revision: event.revision, title: read.title)
                }
            } else {
                next[ref] = event
            }
        }
    }

    private mutating func endFullRead() {
        fullReadsInFlight = max(0, fullReadsInFlight - 1)
        dropUnneededRecords()
    }

    private mutating func endBoardRead(_ board: String) {
        let left = (boardReadsInFlight[board] ?? 1) - 1
        boardReadsInFlight[board] = left > 0 ? left : nil
        dropUnneededRecords()
    }

    private mutating func dropUnneededRecords() {
        guard fullReadsInFlight == 0 else { return }
        recorded = recorded.filter { boardReadsInFlight[$0.key.board] != nil }
    }

    /// Keeps the state with the highest revision; an equal revision may only change the title.
    private mutating func merge(_ ref: CardRef, lane: Lane, revision: Int, title: String?) {
        guard let held = cards[ref] else {
            cards[ref] = Record(lane: lane, revision: revision, title: title)
            return
        }
        if revision > held.revision {
            cards[ref] = Record(lane: lane, revision: revision, title: title ?? held.title)
        } else if revision == held.revision, let title, held.title != title {
            cards[ref]?.title = title
        }
    }

    /// Withdraws accounted questions that left Needs input (or are no longer listed) and accounts for every card in
    /// Needs input: one not accounted for, or accounted for at a lower revision (it left and was asked again), gets
    /// a banner decision when `posting`, and is simply known otherwise.
    private mutating func reconcile(_ refs: [CardRef], posting: Bool) -> [BannerDecision] {
        var decisions: [BannerDecision] = []
        for ref in refs.sorted() {
            if let record = cards[ref], record.lane == .needsInput {
                let known = questions[ref]
                guard known == nil || record.revision > known! else { continue }
                questions[ref] = record.revision
                if posting { decisions.append(.post(ref)) }
            } else if questions.removeValue(forKey: ref) != nil {
                decisions.append(.withdraw(ref))
            }
        }
        return decisions
    }
}
