import Testing

@testable import KabanCore

private func snap(_ board: String, _ id: String, _ lane: Lane, _ revision: Int = 1, title: String = "T")
    -> CardSnapshot
{
    CardSnapshot(id: id, board: board, title: title, lane: lane, revision: revision)
}

private func move(_ board: String, _ id: String, _ lane: Lane, from: Lane?, _ revision: Int) -> MoveEvent {
    MoveEvent(board: board, card: id, lane: lane, from: from, revision: revision)
}

private func ref(_ board: String, _ id: String) -> CardRef {
    CardRef(board: board, card: id)
}

/// A live store with boards alpha and beta read.
private func liveStore(_ alpha: [CardSnapshot] = [], _ beta: [CardSnapshot] = []) -> WaitingStore {
    var store = WaitingStore()
    _ = store.applyFullRead(
        boards: [BoardInfo(key: "alpha", name: "Alpha project"), BoardInfo(key: "beta", name: "Beta")],
        cards: ["alpha": alpha, "beta": beta])
    return store
}

@Suite struct WaitingCountTests {
    @Test func countAcrossBoardsAndLanes() {
        let store = liveStore(
            [
                snap("alpha", "task-0001", .inbox), snap("alpha", "task-0002", .approve),
                snap("alpha", "task-0003", .verify), snap("alpha", "task-0004", .archive),
            ],
            [
                snap("beta", "task-0005", .needsInput), snap("beta", "task-0006", .needsInput),
                snap("beta", "task-0007", .implement),
            ])
        #expect(store.count == 4)
    }

    @Test func nothingWaiting() {
        let store = liveStore([
            snap("alpha", "task-0001", .inbox), snap("alpha", "task-0002", .propose),
            snap("alpha", "task-0003", .implement), snap("alpha", "task-0004", .archive),
        ])
        #expect(store.count == 0)
    }

    @Test func enteringAGate() {
        var store = liveStore([snap("alpha", "task-0001", .implement)])
        _ = store.apply(move("alpha", "task-0001", .verify, from: .implement, 2))
        #expect(store.count == 1)
    }

    @Test func betweenWaitingLanes() {
        var store = liveStore([snap("alpha", "task-0001", .verify)])
        _ = store.apply(move("alpha", "task-0001", .needsInput, from: .verify, 2))
        #expect(store.count == 1)
    }

    @Test func leaving() {
        var store = liveStore([snap("alpha", "task-0001", .approve)])
        _ = store.apply(move("alpha", "task-0001", .implement, from: .approve, 2))
        #expect(store.count == 0)
    }

    @Test func newCardInInbox() {
        var store = liveStore([snap("alpha", "task-0001", .approve)])
        let outcome = store.apply(move("alpha", "task-0002", .inbox, from: nil, 1))
        #expect(store.count == 1)
        #expect(outcome.read == .titles("alpha"))
    }

    @Test func repeatedEvent() {
        var store = liveStore([snap("alpha", "task-0001", .inbox, 1)])
        for _ in 0..<3 { _ = store.apply(move("alpha", "task-0001", .verify, from: .inbox, 2)) }
        #expect(store.count == 1)
    }

    @Test func staleEvent() {
        var store = liveStore([snap("alpha", "task-0001", .verify, 5)])
        _ = store.apply(move("alpha", "task-0001", .inbox, from: .propose, 3))
        #expect(store.lane(of: ref("alpha", "task-0001")) == .verify)
        #expect(store.revision(of: ref("alpha", "task-0001")) == 5)
    }

    @Test func sameRevisionAddsTitle() {
        var store = liveStore()
        _ = store.apply(move("alpha", "task-0042", .needsInput, from: .implement, 3))
        #expect(store.title(of: ref("alpha", "task-0042")) == nil)
        _ = store.applyCards([snap("alpha", "task-0042", .needsInput, 3, title: "Pick a database")], board: "alpha")
        #expect(store.title(of: ref("alpha", "task-0042")) == "Pick a database")
    }

    @Test func eventDuringTheReadSurvivesAnOlderRead() {
        var store = liveStore([snap("alpha", "task-0001", .inbox, 1)])
        store.beginFullRead()
        _ = store.apply(move("alpha", "task-0001", .approve, from: .inbox, 2))
        _ = store.applyFullRead(
            boards: [BoardInfo(key: "alpha", name: "Alpha project")],
            cards: ["alpha": [snap("alpha", "task-0001", .inbox, 1)]])
        #expect(store.count == 1)
        #expect(store.lane(of: ref("alpha", "task-0001")) == .approve)
    }

    @Test func eventBeforeTheReadIsReplacedByIt() {
        // The event came on an earlier stream; the read after the reconnect is what the server holds now.
        var store = liveStore([snap("alpha", "task-0001", .inbox, 1)])
        _ = store.apply(move("alpha", "task-0001", .approve, from: .inbox, 2))
        store.beginFullRead()
        _ = store.applyFullRead(
            boards: [BoardInfo(key: "alpha", name: "Alpha project")],
            cards: ["alpha": [snap("alpha", "task-0001", .inbox, 1)]])
        #expect(store.count == 0)
    }

    @Test func serverOnFreshDataIsBelieved() {
        var store = liveStore([snap("alpha", "task-0001", .verify, 9), snap("alpha", "task-0002", .approve, 4)])
        store.beginFullRead()
        _ = store.applyFullRead(
            boards: [BoardInfo(key: "alpha", name: "Alpha project")],
            cards: ["alpha": [snap("alpha", "task-0001", .inbox, 1)]])
        #expect(store.count == 0)
        #expect(store.revision(of: ref("alpha", "task-0001")) == 1)
        #expect(store.lane(of: ref("alpha", "task-0002")) == nil)
    }

    @Test func boardThatDisappearsIsDropped() {
        var store = liveStore([snap("alpha", "task-0001", .verify)], [snap("beta", "task-0002", .needsInput)])
        #expect(store.count == 2)
        store.beginFullRead()
        let decisions = store.applyFullRead(
            boards: [BoardInfo(key: "alpha", name: "Alpha project")],
            cards: ["alpha": [snap("alpha", "task-0001", .verify)]])
        #expect(store.count == 1)
        #expect(store.boards["beta"] == nil)
        #expect(!store.readBoards.contains("beta"))
        #expect(decisions == [.withdraw(ref("beta", "task-0002"))])
        #expect(store.waitingCards.map(\.ref.card) == ["task-0001"])
    }

    @Test func cardThatDisappearsIsDropped() {
        var store = liveStore([snap("alpha", "task-0001", .verify)])
        store.beginFullRead()
        _ = store.applyFullRead(boards: [BoardInfo(key: "alpha", name: "A")], cards: ["alpha": []])
        #expect(store.count == 0)
    }

    @Test func orderOfWaitingCards() {
        let store = liveStore(
            [snap("alpha", "task-0010", .verify), snap("alpha", "task-0003", .approve)],
            [snap("beta", "task-0012", .needsInput), snap("beta", "task-0002", .needsInput)])
        #expect(store.waitingCards.map(\.ref.card) == ["task-0002", "task-0012", "task-0003", "task-0010"])
        #expect(store.waitingCards.first?.boardName == "Beta")
        #expect(store.waitingCards.first?.title == "T")
    }

    @Test func resetForgetsEverything() {
        var store = liveStore([snap("alpha", "task-0001", .verify)])
        store.reset()
        #expect(store.count == 0)
        #expect(!store.isLive)
        #expect(store.boards.isEmpty)
    }
}

@Suite struct UnseenBoardsAndCardsTests {
    @Test func eventForANewBoard() {
        var store = liveStore()
        let outcome = store.apply(move("delta", "task-0050", .approve, from: .inbox, 2))
        #expect(outcome.read == .newBoard("delta"))
        #expect(store.count == 1)
        store.applyBoardList([BoardInfo(key: "delta", name: "Delta")])
        _ = store.applyCards([snap("delta", "task-0050", .approve, 2)], board: "delta")
        #expect(store.count == 1)
        let next = store.apply(move("delta", "task-0050", .verify, from: .approve, 3))
        #expect(next.read == nil)
    }

    @Test func eventForAnUnknownCardOnAKnownBoard() {
        var store = liveStore()
        let outcome = store.apply(move("alpha", "task-0042", .needsInput, from: .implement, 3))
        #expect(outcome.read == .titles("alpha"))
        #expect(store.count == 1)
    }

    @Test func eventForAKnownCardAsksNothing() {
        var store = liveStore([snap("alpha", "task-0001", .inbox)])
        let outcome = store.apply(move("alpha", "task-0001", .propose, from: .inbox, 2))
        #expect(outcome.read == nil)
    }
}

@Suite struct BannerDecisionTests {
    @Test func agentAsksAQuestion() {
        var store = liveStore([snap("alpha", "task-0007", .implement, 3, title: "Pick a database")])
        let outcome = store.apply(move("alpha", "task-0007", .needsInput, from: .implement, 4))
        #expect(outcome.banners == [.post(ref("alpha", "task-0007"))])
        let card = store.waitingCard(ref("alpha", "task-0007"))
        #expect(card?.title == "Pick a database")
        #expect(card?.boardName == "Alpha project")
    }

    @Test func questionAlreadyThereAtLaunch() {
        var store = WaitingStore()
        let decisions = store.applyFullRead(
            boards: [BoardInfo(key: "alpha", name: "A")], cards: ["alpha": [snap("alpha", "task-0001", .needsInput)]])
        #expect(decisions.isEmpty)
        #expect(store.knownQuestions == [ref("alpha", "task-0001")])
    }

    @Test func questionDuringTheFirstReadGetsABanner() {
        var store = WaitingStore()
        store.beginFullRead()
        let outcome = store.apply(move("alpha", "task-0001", .needsInput, from: .implement, 2))
        #expect(outcome.banners == [.post(ref("alpha", "task-0001"))])
        let decisions = store.applyFullRead(
            boards: [BoardInfo(key: "alpha", name: "A")],
            cards: ["alpha": [snap("alpha", "task-0001", .implement, 1), snap("alpha", "task-0002", .needsInput, 3)]])
        #expect(decisions.isEmpty)
        #expect(store.knownQuestions == [ref("alpha", "task-0001"), ref("alpha", "task-0002")])
    }

    @Test func answeredAndAskedAgainDuringTheOutage() {
        var store = liveStore([snap("alpha", "task-0009", .implement, 1)])
        #expect(store.apply(move("alpha", "task-0009", .needsInput, from: .implement, 2)).banners.count == 1)
        store.beginFullRead()
        let decisions = store.applyFullRead(
            boards: [BoardInfo(key: "alpha", name: "A")], cards: ["alpha": [snap("alpha", "task-0009", .needsInput, 4)]]
        )
        #expect(decisions == [.post(ref("alpha", "task-0009"))])
    }

    @Test func baselineQuestionAskedAgainAtAHigherRevision() {
        var store = WaitingStore()
        _ = store.applyFullRead(
            boards: [BoardInfo(key: "alpha", name: "A")], cards: ["alpha": [snap("alpha", "task-0001", .needsInput, 2)]]
        )
        let decisions = store.applyFullRead(
            boards: [BoardInfo(key: "alpha", name: "A")], cards: ["alpha": [snap("alpha", "task-0001", .needsInput, 4)]]
        )
        #expect(decisions == [.post(ref("alpha", "task-0001"))])
    }

    @Test func gatesGetNoBanner() {
        var store = liveStore([snap("alpha", "task-0001", .inbox), snap("alpha", "task-0002", .inbox)])
        #expect(store.apply(move("alpha", "task-0001", .approve, from: .inbox, 2)).banners.isEmpty)
        #expect(store.apply(move("alpha", "task-0002", .verify, from: .inbox, 2)).banners.isEmpty)
        #expect(store.count == 2)
    }

    @Test func newServerAddressStartsWithABaseline() {
        var store = liveStore([snap("alpha", "task-0001", .implement)])
        store.reset()
        let decisions = store.applyFullRead(
            boards: [BoardInfo(key: "b", name: "B")],
            cards: ["b": [snap("b", "task-0001", .needsInput), snap("b", "task-0002", .needsInput)]])
        #expect(decisions.isEmpty)
    }

    @Test func questionAskedWhileDisconnected() {
        var store = liveStore([snap("alpha", "task-0009", .implement, 1)])
        let decisions = store.applyFullRead(
            boards: [BoardInfo(key: "alpha", name: "A")], cards: ["alpha": [snap("alpha", "task-0009", .needsInput, 2)]]
        )
        #expect(decisions == [.post(ref("alpha", "task-0009"))])
    }

    @Test func questionUnknownBeforeTheOutage() {
        var store = liveStore()
        let decisions = store.applyFullRead(
            boards: [BoardInfo(key: "alpha", name: "A")], cards: ["alpha": [snap("alpha", "task-0009", .needsInput, 2)]]
        )
        #expect(decisions == [.post(ref("alpha", "task-0009"))])
    }

    @Test func questionAlreadyKnownBeforeTheOutage() {
        var store = liveStore([snap("alpha", "task-0009", .implement, 1)])
        #expect(store.apply(move("alpha", "task-0009", .needsInput, from: .implement, 2)).banners.count == 1)
        let decisions = store.applyFullRead(
            boards: [BoardInfo(key: "alpha", name: "A")], cards: ["alpha": [snap("alpha", "task-0009", .needsInput, 2)]]
        )
        #expect(decisions.isEmpty)
    }

    @Test func askedAndAnsweredDuringTheOutage() {
        var store = liveStore([snap("alpha", "task-0009", .implement, 1)])
        let decisions = store.applyFullRead(
            boards: [BoardInfo(key: "alpha", name: "A")], cards: ["alpha": [snap("alpha", "task-0009", .implement, 3)]])
        #expect(decisions.isEmpty)
    }

    @Test func answeredDuringTheOutageIsWithdrawn() {
        var store = liveStore([snap("alpha", "task-0009", .implement, 1)])
        _ = store.apply(move("alpha", "task-0009", .needsInput, from: .implement, 2))
        let decisions = store.applyFullRead(
            boards: [BoardInfo(key: "alpha", name: "A")], cards: ["alpha": [snap("alpha", "task-0009", .implement, 3)]])
        #expect(decisions == [.withdraw(ref("alpha", "task-0009"))])
    }

    @Test func answeredAndAskedAgain() {
        var store = liveStore([snap("alpha", "task-0007", .implement, 1)])
        #expect(
            store.apply(move("alpha", "task-0007", .needsInput, from: .implement, 2)).banners == [
                .post(ref("alpha", "task-0007"))
            ])
        #expect(
            store.apply(move("alpha", "task-0007", .implement, from: .needsInput, 3)).banners == [
                .withdraw(ref("alpha", "task-0007"))
            ])
        #expect(
            store.apply(move("alpha", "task-0007", .needsInput, from: .implement, 4)).banners == [
                .post(ref("alpha", "task-0007"))
            ])
    }

    @Test func baselineQuestionIsWithdrawnWhenAnswered() {
        var store = WaitingStore()
        _ = store.applyFullRead(
            boards: [BoardInfo(key: "alpha", name: "A")], cards: ["alpha": [snap("alpha", "task-0001", .needsInput)]])
        #expect(
            store.apply(move("alpha", "task-0001", .implement, from: .needsInput, 2)).banners == [
                .withdraw(ref("alpha", "task-0001"))
            ])
    }

    @Test func repeatedEntryEventPostsOnce() {
        var store = liveStore([snap("alpha", "task-0007", .implement, 1)])
        _ = store.apply(move("alpha", "task-0007", .needsInput, from: .implement, 2))
        #expect(store.apply(move("alpha", "task-0007", .needsInput, from: .implement, 2)).banners.isEmpty)
    }
}

@Suite struct BannerBatcherTests {
    private func cards(_ count: Int) -> [WaitingCard] {
        (1...count).map {
            WaitingCard(
                ref: CardRef(board: "alpha", card: "task-000\($0)"), boardName: "A", lane: .needsInput, title: "T")
        }
    }

    @Test func threeWithinHalfASecond() {
        var batcher = BannerBatcher()
        let three = cards(3)
        batcher.add([three[0]], now: .zero)
        batcher.add([three[1]], now: .milliseconds(200))
        batcher.add([three[2]], now: .milliseconds(500))
        #expect(batcher.fire(now: .milliseconds(900)).isEmpty)
        #expect(batcher.fire(now: .seconds(1)) == three.map { .post($0) })
        #expect(batcher.deadline == nil)
    }

    @Test func fourWithinHalfASecond() {
        var batcher = BannerBatcher()
        for (index, card) in cards(4).enumerated() {
            batcher.add([card], now: .milliseconds(index * 150))
        }
        #expect(batcher.fire(now: .seconds(1)).map(\.summaryCount) == [4])
    }

    @Test func fourFoundByOneReread() {
        var batcher = BannerBatcher()
        #expect(batcher.addFound(cards(4), now: .zero).map(\.summaryCount) == [4])
        #expect(batcher.deadline == nil)
    }

    @Test func threeFoundByOneRereadAreHeld() {
        var batcher = BannerBatcher()
        #expect(batcher.addFound(cards(3), now: .zero).isEmpty)
        #expect(batcher.fire(now: .seconds(1)).count == 3)
    }

    @Test func withdrawalDuringAHeldBatch() {
        var batcher = BannerBatcher()
        let four = cards(4)
        batcher.add(four, now: .zero)
        #expect(batcher.withdraw(four[0].ref).isEmpty)
        #expect(batcher.fire(now: .seconds(1)) == four.dropFirst().map { .post($0) })
    }

    @Test func withdrawalOfAPostedCard() {
        var batcher = BannerBatcher()
        let ref = CardRef(board: "alpha", card: "task-0001")
        #expect(batcher.withdraw(ref) == [.withdraw(ref)])
    }

    @Test func laterPostsStartANewWindow() {
        var batcher = BannerBatcher()
        let two = cards(2)
        batcher.add([two[0]], now: .zero)
        _ = batcher.fire(now: .seconds(1))
        batcher.add([two[1]], now: .seconds(5))
        #expect(batcher.deadline == .seconds(6))
    }
}
