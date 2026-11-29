import Foundation

/// One banner as the app posts it.
public struct BannerRequest: Equatable, Sendable {
    public var identifier: String
    public var title: String
    public var subtitle: String?
    public var body: String?
    public var threadIdentifier: String?
    public var userInfo: [String: [String]]

    public init(
        identifier: String, title: String, subtitle: String? = nil, body: String? = nil,
        threadIdentifier: String? = nil, userInfo: [String: [String]] = [:]
    ) {
        self.identifier = identifier
        self.title = title
        self.subtitle = subtitle
        self.body = body
        self.threadIdentifier = threadIdentifier
        self.userInfo = userInfo
    }

    public static func card(_ card: WaitingCard) -> BannerRequest {
        BannerRequest(
            identifier: BannerLedger.identifier(card.ref), title: Texts.bannerTitle, subtitle: card.boardName,
            body: Texts.bannerBody(card), threadIdentifier: card.ref.board,
            userInfo: ["board": [card.ref.board], "card": [card.ref.card]])
    }

    public static func summary(_ refs: [CardRef]) -> BannerRequest {
        BannerRequest(
            identifier: BannerLedger.summaryIdentifier, title: Texts.summaryTitle(refs.count),
            userInfo: ["cards": refs.map(\.description)])
    }
}

/// Where clicking a delivered banner opens the board window.
public enum BannerDestination: Equatable, Sendable {
    case root
    case board(key: String)
    case card(CardRef)

    /// Extracts the destination from a banner's identifier and `userInfo` fields, falling back safely when a field
    /// is missing or not a valid path segment.
    public static func from(identifier: String, board: String?, card: String?) -> BannerDestination {
        if identifier == BannerLedger.summaryIdentifier { return .root }
        guard let board = ServerAddress.validPathSegment(board) else { return .root }
        if let card = ServerAddress.validPathSegment(card) {
            return .card(CardRef(board: board, card: card))
        }
        // Banners of the first build carried only `board` in `userInfo`; the card id (no dots) ended the identifier.
        if card == nil, identifier.hasPrefix("needs-input.") {
            let rest = identifier.dropFirst("needs-input.".count)
            if let dot = rest.lastIndex(of: "."), String(rest[..<dot]) == board,
                let card = ServerAddress.validPathSegment(String(rest[rest.index(after: dot)...]))
            {
                return .card(CardRef(board: board, card: card))
            }
        }
        return .board(key: board)
    }

    public static func from(_ request: BannerRequest) -> BannerDestination {
        from(
            identifier: request.identifier,
            board: request.userInfo["board"]?.first,
            card: request.userInfo["card"]?.first)
    }
}

/// The system's notification centre, as the core needs it: `UNUserNotificationCenter` in the app, a fake in tests.
@MainActor public protocol NotificationCenterClient: AnyObject {
    func permissions() async -> NotificationPermissions
    /// Asks for alerts, sound and the badge; `true` when granted.
    func requestAlertSoundBadge() async throws -> Bool
    func add(_ request: BannerRequest) async throws
    func remove(identifiers: [String])
    func removeAll()
    func delivered() async -> [DeliveredBanner]
}

/// Permission, requests, posting and withdrawal (design decision 11), with every answer of the system logged.
@MainActor public final class NotificationService {
    private let client: any NotificationCenterClient
    private let log: any ActivityLogSink
    private var ledger = BannerLedger()
    /// What an earlier run left in Notification Centre, read once at launch for the sweep after the first answer.
    private var leftovers: [DeliveredBanner] = []
    private var loggedPermission: NotificationPermissions?
    /// Counts address changes, so that a post still in progress when the address changes can be taken down.
    private var addressChanges = 0
    public private(set) var permission: NotificationPermissions = .notAsked
    public var onPermissionChange: ((NotificationPermissions) -> Void)?

    public init(client: any NotificationCenterClient, log: any ActivityLogSink) {
        self.client = client
        self.log = log
    }

    /// Reads the system's answer; logs it only when it differs from the last one logged.
    @discardableResult
    public func refresh() async -> NotificationPermissions {
        let value = await client.permissions()
        if value != loggedPermission {
            loggedPermission = value
            log.write(.permission(value))
        }
        if value != permission {
            permission = value
            onPermissionChange?(value)
        }
        return value
    }

    /// After each successful connection, whether banners are on or off: asks for alerts, sound and the badge when
    /// the system has never asked, or when Kaban is allowed but an earlier request left out the badge.
    public func requestIfNeeded() async {
        guard await refresh().shouldRequest else { return }
        do {
            log.write(.permissionRequest(granted: try await client.requestAlertSoundBadge()))
        } catch {
            let ns = error as NSError
            log.write(.permissionRequestFailed(ns.domain, ns.code))
        }
        await refresh()
    }

    /// Carries out banner actions in order, applying the switch and the permission last. Stops when the address
    /// changes meanwhile (`withdrawAll`): the rest belong to the old server.
    public func perform(_ actions: [BannerAction], bannersOn: Bool) async {
        let changesAtStart = addressChanges
        for action in actions {
            guard addressChanges == changesAtStart else { return }
            switch action {
            case .post(let card):
                if let reason = await skipReason(bannersOn: bannersOn) {
                    log.write(.skipped(card.ref, reason))
                    continue
                }
                guard addressChanges == changesAtStart else { return }
                do {
                    try await client.add(.card(card))
                    ledger.didPost(card.ref)
                    log.write(.posted(card.ref))
                    // The system took it after the address changed: the old server's banner goes again at once.
                    if addressChanges != changesAtStart { remove(ledger.withdraw(card.ref)) }
                } catch {
                    let ns = error as NSError
                    log.write(.postFailed(card.ref, ns.domain, ns.code))
                }
            case .summary(let cards):
                if let reason = await skipReason(bannersOn: bannersOn) {
                    for card in cards { log.write(.skipped(card.ref, reason)) }
                    continue
                }
                guard addressChanges == changesAtStart else { return }
                let refs = cards.map(\.ref)
                do {
                    try await client.add(.summary(refs))
                    ledger.didPostSummary(refs)
                    log.write(.postedSummary(refs.count))
                    // As above; the summary goes with the last of its cards.
                    if addressChanges != changesAtStart { remove(refs.flatMap { ledger.withdraw($0) }) }
                } catch {
                    let ns = error as NSError
                    log.write(.postFailedSummary(ns.domain, ns.code))
                }
            case .withdraw(let ref):
                remove(ledger.withdraw(ref))
            case .keepLeftovers(let kept):
                remove(ledger.cleanUpLeftovers(delivered: leftovers, kept: kept))
                leftovers = []
            }
        }
    }

    /// The address changed: every banner this app has in Notification Centre goes, before any request.
    public func withdrawAll() {
        addressChanges += 1
        leftovers = []
        remove(ledger.withdrawAll())
    }

    /// At launch, before connecting: reads the banners an earlier run left, for the sweep after the first answer,
    /// and returns their cards, which the supervisor decides on with that answer. Nothing if the address changed
    /// meanwhile: every banner went with that change.
    public func loadLeftovers() async -> Set<CardRef> {
        let changesAtStart = addressChanges
        let delivered = await client.delivered()
        guard addressChanges == changesAtStart else { return [] }
        leftovers = delivered
        return Set(
            delivered.compactMap {
                if case .card(let ref) = $0 { return ref }
                return nil
            })
    }

    private func skipReason(bannersOn: Bool) async -> SkipReason? {
        guard bannersOn else { return .off }
        return await refresh().bannersAllowed ? nil : .notAllowed
    }

    private func remove(_ removals: [BannerRemoval]) {
        for removal in removals {
            switch removal {
            case .card(let ref): client.remove(identifiers: [BannerLedger.identifier(ref)])
            case .summary: client.remove(identifiers: [BannerLedger.summaryIdentifier])
            case .all: client.removeAll()
            }
            log.write(removal.entry)
        }
    }
}
