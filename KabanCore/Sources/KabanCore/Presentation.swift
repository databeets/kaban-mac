import Foundation

/// The connection state the rest of the app shows.
public enum ConnectionPhase: Sendable, Equatable {
    case connecting
    case connected
    case notConnected(NotConnectedReason)

    var logged: LoggedState {
        switch self {
        case .connecting: .connecting
        case .connected: .connected
        case .notConnected(let reason): .notConnected(reason)
        }
    }
}

/// What the Dock tile should show.
public struct DockState: Sendable, Equatable {
    /// The badge's number, or `nil` for no badge.
    public var badge: Int?
    /// The white-background icon (`true`) or the black-background one (`false`).
    public var iconConnected: Bool

    public init(badge: Int?, iconConnected: Bool) {
        self.badge = badge
        self.iconConnected = iconConnected
    }
}

/// Everything the app shows about the connection and the waiting cards, published on every change.
public struct ConnectionSnapshot: Sendable, Equatable {
    public var address: ServerAddress
    public var phase: ConnectionPhase
    public var count: Int
    public var waiting: [WaitingCard]
    /// True from a successful full read until the not-connected state: the count is current.
    public var isCurrent: Bool
    public var iconConnected: Bool
    /// True once any full read has succeeded since launch.
    public var hasConnected: Bool
    /// True once a full read has succeeded since launch or the last address change: `waiting` holds what it read.
    public var hasRead: Bool

    public init(
        address: ServerAddress, phase: ConnectionPhase, count: Int, waiting: [WaitingCard], isCurrent: Bool,
        iconConnected: Bool, hasConnected: Bool, hasRead: Bool = false
    ) {
        self.address = address
        self.phase = phase
        self.count = count
        self.waiting = waiting
        self.isCurrent = isCurrent
        self.iconConnected = iconConnected
        self.hasConnected = hasConnected
        self.hasRead = hasRead
    }

    public static func initial(address: ServerAddress) -> ConnectionSnapshot {
        ConnectionSnapshot(
            address: address, phase: .connecting, count: 0, waiting: [], isCurrent: false, iconConnected: true,
            hasConnected: false)
    }

    public var dock: DockState {
        DockState(badge: isCurrent && count > 0 ? count : nil, iconConnected: iconConnected)
    }

    /// The status line of the settings window (spec `app-settings`).
    public var statusLine: String {
        switch phase {
        case .connected: "Connected to \(address) · \(count) waiting"
        case .connecting: "Connecting to \(address)…"
        case .notConnected(let reason): "Not connected: " + Texts.reason(reason, address: address)
        }
    }

    /// The connection line of the menu bar item's menu.
    public var menuConnectionLine: String {
        switch phase {
        case .connected: "Connected to \(address)"
        case .connecting: "Not connected: connecting to \(address)…"
        case .notConnected(let reason): "Not connected: " + Texts.reason(reason, address: address)
        }
    }

    public var isConnected: Bool { phase == .connected }

    /// The menu bar item's accessibility label (spec `menu-bar-item`).
    public var menuBarAccessibilityLabel: String {
        guard isCurrent else { return "Kaban, not connected" }
        return count > 0 ? "Kaban, \(count) waiting" : "Kaban, nothing waiting"
    }

    /// The number next to the mark in the menu bar, or `nil` for none.
    public var menuBarCount: Int? {
        isCurrent && count > 0 ? count : nil
    }

    /// The cards the menu and the board window list: the current ones, the last known ones while not connected,
    /// and none before the first successful full read since launch or an address change.
    public var listedCards: [WaitingCard] {
        hasRead ? waiting : []
    }

    /// The number after `and … more` in the menu and the board window's list: the count less the cards shown (at
    /// most ten), or `nil` when every counted card is shown. Taken from the count, so an answer that lists fewer
    /// cards than it counts reads right (spec `waiting-cards`, "Answers that list fewer cards than they count").
    public var moreCount: Int? {
        guard hasRead else { return nil }
        let more = count - min(ConnectionSnapshot.listedAtMost, listedCards.count)
        return more > 0 ? more : nil
    }

    /// How many cards the menu and the board window's list show.
    public static let listedAtMost = 10

    /// The listed cards that ask for an answer.
    public var askingCards: Set<CardRef> {
        Set(listedCards.filter(\.asks).map(\.ref))
    }

    /// What the sweep of leftover banners at launch needs of the answer this snapshot shows.
    public var leftoverSweep: LeftoverSweep {
        LeftoverSweep(
            asking: askingCards, listed: Set(listedCards.map(\.ref)), isComplete: count <= listedCards.count)
    }

    /// The heading for cards that are not current: `Last known: N waiting (not connected)`.
    public var lastKnownHeading: String {
        "Last known: \(count) waiting (not connected)"
    }

    /// The heading of the menu (spec `menu-bar-item`).
    public var menuHeading: String {
        guard isCurrent else { return hasRead ? lastKnownHeading : "Not connected" }
        return count > 0 ? "\(count) waiting for you" : "Nothing waiting"
    }

    /// The heading of the board window's list, or `nil` for no list (spec `board-window`).
    public var explanationListHeading: String? {
        guard hasRead else { return nil }
        return isCurrent ? "Waiting for you" : lastKnownHeading
    }
}

/// Fixed wording the app shows, kept here so it is tested.
public enum Texts {
    public static func reason(_ reason: NotConnectedReason, address: ServerAddress) -> String {
        switch reason {
        case .unreachable: "can't reach \(address)"
        case .notKaban: "\(address) is not a Kaban server"
        case .refused: "the server at \(address) refused this address"
        case .tooOld: "the Kaban server at \(address) is too old for this app"
        }
    }

    /// The board window's explanation for each case (spec `board-window`).
    public static func explanation(_ explanation: ExplanationCase, address: ServerAddress) -> String {
        switch explanation {
        case .connecting: "Connecting to the Kaban server at \(address)…"
        case .unreachable: "Can't reach the Kaban server at \(address)."
        case .notKaban: "\(address) is not a Kaban server."
        case .refused: "The server at \(address) refused this address."
        case .noWebApp: "The Kaban server at \(address) doesn't serve the board yet."
        case .stopped: "The board stopped."
        }
    }

    /// The menu or list entry for a card: `<id>  <title>`.
    public static func cardLine(_ card: WaitingCard) -> String {
        card.title.isEmpty ? card.ref.card : "\(card.ref.card)  \(card.title)"
    }

    /// Where a card waits: `<board name> · <lane name>`, both as the overview entry gives them.
    public static func cardPlace(_ card: WaitingCard) -> String {
        "\(card.boardName) \u{00B7} \(card.laneName)"
    }

    /// A waiting card's entry in the menu bar item's menu, one line: `<id>  <title> — <board name> · <lane name>`.
    /// The board's and the lane's names are part of the entry's own title, so the menu item's accessible title
    /// holds them (spec `menu-bar-item`, "A waiting card is read out with its board").
    public static func menuEntry(_ card: WaitingCard) -> String {
        "\(cardLine(card)) \u{2014} \(cardPlace(card))"
    }

    public static let bannerTitle = "Needs your answer"

    public static func bannerBody(_ card: WaitingCard) -> String {
        card.title.isEmpty ? card.ref.card : "\(card.ref.card) \(card.title)"
    }

    public static func summaryTitle(_ count: Int) -> String {
        "\(count) cards need your answer"
    }
}

/// Decides which board-window explanation applies when no page can be shown.
public enum ExplanationChooser {
    public static func choose(check: WebAppCheck, phase: ConnectionPhase) -> ExplanationCase? {
        switch check {
        case .served: return nil
        case .refused: return .refused
        case .notKaban: return .notKaban
        case .notServed:
            if case .notConnected(.notKaban) = phase { return .notKaban }
            if case .notConnected(.refused) = phase { return .refused }
            return .noWebApp
        case .unreachable:
            switch phase {
            case .notConnected(.notKaban): return .notKaban
            case .notConnected(.refused): return .refused
            // A server too old for the app is explained by the window's own page check, like an unreachable one
            // (design decision 8).
            case .notConnected(.unreachable), .notConnected(.tooOld): return .unreachable
            case .connecting, .connected: return .unreachable
            }
        }
    }
}

/// Applies Dock states and says which `badge` and `icon` entries each change makes: one entry per change of the
/// badge, and on entering or leaving the not-connected state both the `icon` entry and a `badge` entry.
public struct DockPresenter: Sendable {
    private var shownBadge: Int?
    private var shownIcon: Bool?

    public init() {}

    public mutating func update(to state: DockState) -> [ActivityEntry] {
        var entries: [ActivityEntry] = []
        let badge = state.iconConnected ? state.badge : nil
        if shownIcon != state.iconConnected {
            let first = shownIcon == nil
            shownIcon = state.iconConnected
            entries.append(.icon(connected: state.iconConnected))
            // Entering and leaving the not-connected state always write the badge, even when it stays `none`.
            if !first || !state.iconConnected {
                shownBadge = badge
                entries.append(.badge(badge))
                return entries
            }
        }
        if shownBadge != badge {
            shownBadge = badge
            entries.append(.badge(badge))
        }
        return entries
    }
}
