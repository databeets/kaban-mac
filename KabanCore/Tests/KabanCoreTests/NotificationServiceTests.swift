import Foundation
import Testing

@testable import KabanCore

/// A notification centre in memory: answers what the test sets, records requests, posts and removals.
@MainActor final class FakeNotificationCenter: NotificationCenterClient {
    var answer: NotificationPermissions
    /// What the system answers to a request: the permissions it sets, and whether it granted.
    var onRequest: (granted: Bool, then: NotificationPermissions)?
    var requestError: NSError?
    var addError: NSError?
    /// Runs while the system is taking a post, before it is accepted.
    var duringAdd: (() -> Void)?
    private(set) var requests = 0
    private(set) var added: [String] = []
    private(set) var removed: [String] = []

    init(_ answer: NotificationPermissions) {
        self.answer = answer
    }

    func permissions() async -> NotificationPermissions { answer }

    func requestAlertSoundBadge() async throws -> Bool {
        requests += 1
        if let requestError { throw requestError }
        guard let onRequest else { return false }
        answer = onRequest.then
        return onRequest.granted
    }

    func add(_ request: BannerRequest) async throws {
        duringAdd?()
        if let addError { throw addError }
        added.append(request.identifier)
    }

    func remove(identifiers: [String]) { removed += identifiers }
    func removeAll() { removed.append("*") }
    /// What an earlier run left in Notification Centre.
    var deliveredBanners: [DeliveredBanner] = []
    /// Runs while the system is reading the delivered banners.
    var duringDelivered: (() -> Void)?
    func delivered() async -> [DeliveredBanner] {
        duringDelivered?()
        return deliveredBanners
    }
}

private let allowedWithBadge = NotificationPermissions(
    authorization: .authorized, alert: .enabled, sound: .enabled, badge: .enabled)
private let allowedWithoutBadge = NotificationPermissions(
    authorization: .authorized, alert: .enabled, sound: .enabled, badge: .notSupported)
private let refusedAll = NotificationPermissions(
    authorization: .denied, alert: .disabled, sound: .disabled, badge: .disabled)

private func waiting(_ id: String) -> WaitingCard {
    WaitingCard(
        ref: CardRef(board: "alpha", card: id), title: "T", lane: .needsInput, boardName: "Alpha",
        laneName: "Needs input", asks: true)
}

@MainActor @Suite struct NotificationServiceTests {
    @Test func asksWithBannersOff() async {
        // The request does not depend on the banner switch: the app asks after a connection either way, and the
        // switch only decides whether banners are posted.
        let center = FakeNotificationCenter(.notAsked)
        center.onRequest = (true, allowedWithBadge)
        let log = RecordingLogSink()
        let service = NotificationService(client: center, log: log)
        await service.requestIfNeeded()
        #expect(center.requests == 1)
        await service.perform([.post(waiting("task-0001"))], bannersOn: false)
        #expect(center.added.isEmpty)
        #expect(
            log.messages == [
                "permission authorization=not-asked alert=not-supported sound=not-supported badge=not-supported",
                "permission-request alert+sound+badge granted",
                "permission authorization=authorized alert=enabled sound=enabled badge=enabled",
                "skipped alpha/task-0001 off",
            ])
    }

    @Test func asksAgainWhenTheBadgeWasLeftOut() async {
        let center = FakeNotificationCenter(allowedWithoutBadge)
        center.onRequest = (true, allowedWithBadge)
        let log = RecordingLogSink()
        let service = NotificationService(client: center, log: log)
        await service.requestIfNeeded()
        #expect(center.requests == 1)
        #expect(
            log.messages == [
                "permission authorization=authorized alert=enabled sound=enabled badge=not-supported",
                "permission-request alert+sound+badge granted",
                "permission authorization=authorized alert=enabled sound=enabled badge=enabled",
            ])
        #expect(service.permission.badgesAllowed)
    }

    @Test(arguments: [allowedWithBadge, refusedAll])
    func noSecondRequestOnceAnswered(answered: NotificationPermissions) async {
        let center = FakeNotificationCenter(answered)
        let log = RecordingLogSink()
        let service = NotificationService(client: center, log: log)
        for _ in 0..<3 { await service.requestIfNeeded() }
        #expect(center.requests == 0)
        #expect(!log.messages.contains { $0.hasPrefix("permission-request") })
    }

    @Test func badgeTurnedOffIsNotAskedAgain() async {
        let center = FakeNotificationCenter(
            NotificationPermissions(authorization: .authorized, alert: .enabled, sound: .enabled, badge: .disabled))
        let service = NotificationService(client: center, log: RecordingLogSink())
        await service.requestIfNeeded()
        #expect(center.requests == 0)
    }

    @Test func requestErrorIsLogged() async {
        let center = FakeNotificationCenter(.notAsked)
        center.requestError = NSError(domain: "UNErrorDomain", code: 1)
        let log = RecordingLogSink()
        let service = NotificationService(client: center, log: log)
        await service.requestIfNeeded()
        #expect(log.messages.contains("permission-request failed UNErrorDomain 1"))
    }

    @Test func refusalIsLogged() async {
        let center = FakeNotificationCenter(.notAsked)
        center.onRequest = (false, refusedAll)
        let log = RecordingLogSink()
        let service = NotificationService(client: center, log: log)
        await service.requestIfNeeded()
        #expect(log.messages.contains("permission-request alert+sound+badge refused"))
        #expect(log.messages.last == "permission authorization=denied alert=disabled sound=disabled badge=disabled")
    }

    @Test func postFailedOnASystemError() async {
        let center = FakeNotificationCenter(allowedWithBadge)
        center.addError = NSError(domain: "UNErrorDomain", code: 1401)
        let log = RecordingLogSink()
        let service = NotificationService(client: center, log: log)
        await service.perform([.post(waiting("task-0004"))], bannersOn: true)
        await service.perform([.summary((1...4).map { waiting("task-000\($0)") })], bannersOn: true)
        #expect(log.messages.contains("post-failed alpha/task-0004 UNErrorDomain 1401"))
        #expect(log.messages.contains("post-failed-summary UNErrorDomain 1401"))
        #expect(!log.messages.contains { $0.hasPrefix("posted") })
        // Not posted, so nothing is withdrawn later.
        await service.perform([.withdraw(CardRef(board: "alpha", card: "task-0004"))], bannersOn: true)
        #expect(!log.messages.contains { $0.hasPrefix("withdrawn") })
    }

    @Test func summaryPostRefused() async {
        let center = FakeNotificationCenter(allowedWithBadge)
        center.addError = NSError(domain: "UNErrorDomain", code: 1)
        let log = RecordingLogSink()
        let service = NotificationService(client: center, log: log)
        let cards = (1...4).map { waiting("task-000\($0)") }
        await service.perform([.summary(cards)], bannersOn: true)
        #expect(log.messages.filter { $0.hasPrefix("post") } == ["post-failed-summary UNErrorDomain 1"])
        // Nothing was posted, so answering all four withdraws no summary.
        await service.perform(cards.map { .withdraw($0.ref) }, bannersOn: true)
        #expect(!log.messages.contains("withdrawn-summary"))
    }

    @Test func permissionRequestFails() async {
        let center = FakeNotificationCenter(allowedWithoutBadge)
        center.requestError = NSError(domain: "UNErrorDomain", code: 7)
        let log = RecordingLogSink()
        let service = NotificationService(client: center, log: log)
        await service.requestIfNeeded()
        #expect(
            log.messages == [
                "permission authorization=authorized alert=enabled sound=enabled badge=not-supported",
                "permission-request failed UNErrorDomain 7",
            ])
        #expect(center.requests == 1)
        // The answer is still the same, so the next connection asks again.
        await service.requestIfNeeded()
        #expect(center.requests == 2)
    }

    @Test func failureEntryFormats() {
        #expect(ActivityEntry.postFailedSummary("UNErrorDomain", 1).message == "post-failed-summary UNErrorDomain 1")
        #expect(ActivityEntry.postFailedSummary("UNErrorDomain", 1).category == .banner)
        #expect(
            ActivityEntry.permissionRequestFailed("NSCocoaErrorDomain", 4097).message
                == "permission-request failed NSCocoaErrorDomain 4097")
        #expect(ActivityEntry.permissionRequestFailed("NSCocoaErrorDomain", 4097).category == .banner)
    }

    /// Spec `question-banners`, "Still waiting after a relaunch", then "Answered": a leftover banner kept at
    /// launch for a card still asking is withdrawn once that question is answered, although this run never posted it.
    @Test func keptLeftoverIsWithdrawnWhenAnswered() async {
        let center = FakeNotificationCenter(allowedWithBadge)
        let ref = CardRef(board: "alpha", card: "task-0008")
        center.deliveredBanners = [.card(ref), .card(CardRef(board: "alpha", card: "task-0007"))]
        let log = RecordingLogSink()
        let service = NotificationService(client: center, log: log)
        #expect(await service.loadLeftovers() == [ref, CardRef(board: "alpha", card: "task-0007")])
        #expect(log.messages.isEmpty)
        await service.perform([.keepLeftovers([ref])], bannersOn: true)
        #expect(log.messages == ["withdrawn alpha/task-0007"])
        await service.perform([.withdraw(ref)], bannersOn: true)
        #expect(log.messages == ["withdrawn alpha/task-0007", "withdrawn alpha/task-0008"])
        #expect(center.removed == ["needs-input.alpha.task-0007", "needs-input.alpha.task-0008"])
        #expect(center.added.isEmpty)
    }

    /// The address changes while the delivered banners are being read: the sweep is dropped, and no banner of the
    /// old server is taken for this run's.
    @Test func addressChangeDuringTheReadOfLeftovers() async {
        let center = FakeNotificationCenter(allowedWithBadge)
        let ref = CardRef(board: "alpha", card: "task-0008")
        center.deliveredBanners = [.card(ref), .summary]
        let log = RecordingLogSink()
        let service = NotificationService(client: center, log: log)
        center.duringDelivered = { service.withdrawAll() }
        #expect(await service.loadLeftovers().isEmpty)
        await service.perform([.keepLeftovers([ref])], bannersOn: true)
        await service.perform([.withdraw(ref)], bannersOn: true)
        #expect(log.messages == ["withdrawn-all"])
    }

    /// An address change after the read and before the first answer drops the sweep too.
    @Test func addressChangeBeforeTheSweep() async {
        let center = FakeNotificationCenter(allowedWithBadge)
        let ref = CardRef(board: "alpha", card: "task-0008")
        center.deliveredBanners = [.card(ref)]
        let log = RecordingLogSink()
        let service = NotificationService(client: center, log: log)
        #expect(await service.loadLeftovers() == [ref])
        service.withdrawAll()
        await service.perform([.keepLeftovers([ref])], bannersOn: true)
        await service.perform([.withdraw(ref)], bannersOn: true)
        #expect(log.messages == ["withdrawn-all"])
    }

    @Test func postedOnlyOnceAccepted() async {
        let center = FakeNotificationCenter(allowedWithBadge)
        let log = RecordingLogSink()
        let service = NotificationService(client: center, log: log)
        await service.perform([.post(waiting("task-0005"))], bannersOn: true)
        #expect(center.added == ["needs-input.alpha.task-0005"])
        #expect(log.messages.last == "posted alpha/task-0005")
    }

    /// The owner changes the address while the system is taking an old server's banner: it is taken down again
    /// once accepted, and the rest of that server's actions are dropped.
    @Test func postInProgressWhenTheAddressChangesIsTakenDown() async {
        let center = FakeNotificationCenter(allowedWithBadge)
        let log = RecordingLogSink()
        let service = NotificationService(client: center, log: log)
        center.duringAdd = {
            center.duringAdd = nil
            service.withdrawAll()
        }
        await service.perform([.post(waiting("task-0001")), .post(waiting("task-0002"))], bannersOn: true)
        #expect(center.added == ["needs-input.alpha.task-0001"])
        #expect(center.removed == ["*", "needs-input.alpha.task-0001"])
        #expect(
            log.messages.filter { !$0.hasPrefix("permission") } == [
                "withdrawn-all", "posted alpha/task-0001", "withdrawn alpha/task-0001",
            ])
    }

    @Test func summaryInProgressWhenTheAddressChangesIsTakenDown() async {
        let center = FakeNotificationCenter(allowedWithBadge)
        let log = RecordingLogSink()
        let service = NotificationService(client: center, log: log)
        center.duringAdd = {
            center.duringAdd = nil
            service.withdrawAll()
        }
        await service.perform([.summary((1...4).map { waiting("task-000\($0)") })], bannersOn: true)
        #expect(center.removed == ["*", BannerLedger.summaryIdentifier])
        #expect(
            log.messages.filter { !$0.hasPrefix("permission") } == [
                "withdrawn-all", "posted-summary 4", "withdrawn-summary",
            ])
    }

    /// Actions after an address change are carried out as usual.
    @Test func newServersBannersArePostedAfterTheChange() async {
        let center = FakeNotificationCenter(allowedWithBadge)
        let service = NotificationService(client: center, log: RecordingLogSink())
        service.withdrawAll()
        await service.perform([.post(waiting("task-0003"))], bannersOn: true)
        #expect(center.added == ["needs-input.alpha.task-0003"])
        #expect(center.removed == ["*"])
    }

    @Test func unchangedAnswerIsNotRepeated() async {
        let center = FakeNotificationCenter(allowedWithBadge)
        let log = RecordingLogSink()
        let service = NotificationService(client: center, log: log)
        for _ in 0..<3 { await service.refresh() }
        #expect(log.messages.filter { $0.hasPrefix("permission ") }.count == 1)
        center.answer = NotificationPermissions(
            authorization: .authorized, alert: .enabled, sound: .enabled, badge: .disabled)
        await service.refresh()
        await service.refresh()
        #expect(log.messages.filter { $0.hasPrefix("permission ") }.count == 2)
    }
}

@Suite struct MenuBarHintTests {
    private static let states: [NotificationPermissions] = [
        .notAsked, allowedWithoutBadge, allowedWithBadge, refusedAll,
        NotificationPermissions(authorization: .authorized, alert: .enabled, sound: .enabled, badge: .disabled),
        NotificationPermissions(authorization: .authorized, alert: .disabled, sound: .enabled, badge: .enabled),
    ]

    @Test(arguments: states, [false, true])
    func hintWhileTheBadgeCannotShowAndTheItemIsOff(permissions: NotificationPermissions, showMenuBarItem: Bool) {
        let hint = permissions.menuBarHint(showMenuBarItem: showMenuBarItem)
        if !permissions.badgesAllowed && !showMenuBarItem {
            #expect(hint == "Turn on Show in menu bar to see the count without the Dock badge.")
        } else {
            #expect(hint == nil)
        }
    }
}

@Suite struct BannerDestinationTests {
    @Test func cardBannerDeepLinksToCard() {
        let request = BannerRequest.card(waiting("task-0007"))
        let destination = BannerDestination.from(request)
        #expect(destination == .card(CardRef(board: "alpha", card: "task-0007")))
        if case .card(let ref) = destination {
            #expect(
                ServerAddress.standard.targetURL(boardKey: ref.board, cardID: ref.card).absoluteString
                    == "http://127.0.0.1:4180/boards/alpha/cards/task-0007")
        }
    }

    @Test func summaryBannerOpensRoot() {
        let request = BannerRequest.summary([
            CardRef(board: "alpha", card: "task-0001"), CardRef(board: "beta", card: "task-0002"),
        ])
        #expect(BannerDestination.from(request) == .root)
        #expect(
            BannerDestination.from(identifier: BannerLedger.summaryIdentifier, board: "alpha", card: "task-0001")
                == .root)
    }

    @Test func validatesAndFallsBackCleanly() {
        #expect(
            BannerDestination.from(identifier: "needs-input.beta.task-0009", board: "beta", card: nil)
                == .card(CardRef(board: "beta", card: "task-0009")))
        #expect(
            BannerDestination.from(identifier: "needs-input.beta.task-0009", board: "beta", card: "")
                == .board(key: "beta"))
        #expect(
            BannerDestination.from(identifier: "needs-input.beta.task-0009", board: "beta", card: "..")
                == .board(key: "beta"))
        #expect(BannerDestination.from(identifier: "other", board: "beta", card: "task\n1") == .board(key: "beta"))
        #expect(
            BannerDestination.from(identifier: "needs-input.beta.task-0009", board: nil, card: "task-0009") == .root)
        #expect(
            BannerDestination.from(identifier: "needs-input.beta.task-0009", board: "..", card: "task-0009") == .root)
        #expect(
            BannerDestination.from(identifier: "needs-input.beta.task-0009", board: "", card: "task-0009") == .root)
    }
}
