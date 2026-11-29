import Foundation

/// What the app is asked to do with banners.
public enum BannerAction: Hashable, Sendable {
    case post(WaitingCard)
    /// One banner for more than three questions at once; carries the cards so skips can name each.
    case summary([WaitingCard])
    case withdraw(CardRef)
    /// The sweep of an earlier run's banners after the first answer since launch: these card banners stay, every
    /// other leftover goes. Sent before any post that a later answer finds.
    case keepLeftovers(Set<CardRef>)
}

/// Holds posts for one second from the first; more than three held when it fires, or more than three found by one
/// re-read, make one summary. Withdrawals are never held; a withdrawal of a held card drops it from the batch.
public struct BannerBatcher: Sendable {
    public static let window: Duration = .seconds(1)
    public static let summaryAbove = 3

    private var held: [WaitingCard] = []
    /// When the held batch is due, or `nil` when nothing is held.
    public private(set) var deadline: Duration?

    public init() {}

    public var heldCount: Int { held.count }

    /// Adds posts that arrived one by one (from events) at `now`.
    public mutating func add(_ cards: [WaitingCard], now: Duration) {
        guard !cards.isEmpty else { return }
        if held.isEmpty { deadline = now + BannerBatcher.window }
        for card in cards where !held.contains(where: { $0.ref == card.ref }) {
            held.append(card)
        }
    }

    /// Adds the posts found together by one re-read: more than three become a summary at once.
    public mutating func addFound(_ cards: [WaitingCard], now: Duration) -> [BannerAction] {
        if cards.count > BannerBatcher.summaryAbove { return [.summary(cards)] }
        add(cards, now: now)
        return []
    }

    /// A card left Needs input: drop it from the batch, or withdraw its banner.
    public mutating func withdraw(_ ref: CardRef) -> [BannerAction] {
        if let index = held.firstIndex(where: { $0.ref == ref }) {
            held.remove(at: index)
            if held.isEmpty { deadline = nil }
            return []
        }
        return [.withdraw(ref)]
    }

    /// Releases the held batch if it is due.
    public mutating func fire(now: Duration) -> [BannerAction] {
        guard let deadline, now >= deadline else { return [] }
        let batch = held
        held.removeAll()
        self.deadline = nil
        if batch.count > BannerBatcher.summaryAbove { return [.summary(batch)] }
        return batch.map { .post($0) }
    }
}
