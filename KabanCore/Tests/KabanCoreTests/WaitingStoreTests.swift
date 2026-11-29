import Testing

@testable import KabanCore

private func ref(_ board: String, _ id: String) -> CardRef {
    CardRef(board: board, card: id)
}

/// An entry as the overview lists it; the lane's name is the slug's unless given.
private func entry(
    _ board: String, _ id: String, _ lane: Lane, _ laneRevision: Int = 1, questions: [String] = [],
    boardName: String? = nil, laneName: String? = nil, title: String = "T"
) -> OverviewEntry {
    OverviewEntry(
        id: id, board: board, title: title, lane: lane, laneRevision: laneRevision, openQuestions: questions,
        boardName: boardName ?? board, laneName: laneName ?? lane.rawValue)
}

private func answer(_ entries: [OverviewEntry], count: Int? = nil, lastEvent: String? = nil) -> OverviewAnswer {
    OverviewAnswer(lastEvent: lastEvent, count: count ?? entries.count, entries: entries)
}

/// A store whose baseline is the given entries.
private func liveStore(_ entries: [OverviewEntry] = []) -> WaitingStore {
    var store = WaitingStore()
    #expect(store.apply(answer(entries)).isEmpty)
    return store
}

@Suite struct WaitingSetTests {
    /// Spec `waiting-cards`, "Count across boards and lanes": the count is the answer's.
    @Test func theCountIsTheAnswers() {
        let store = liveStore([
            entry("alpha", "task-0002", .approve), entry("alpha", "task-0003", .verify),
            entry("docs", "doc-0001", .awaitingDecision),
        ])
        #expect(store.count == 3)
        #expect(store.isLive)
    }

    @Test func nothingWaiting() {
        let store = liveStore()
        #expect(store.count == 0)
        #expect(store.waitingCards.isEmpty)
    }

    /// Spec `waiting-cards`, "The server's answer decides, not the lane name".
    @Test func anyListedLaneWaits() {
        let store = liveStore([entry("alpha", "task-0001", .inbox, laneName: "Inbox")])
        #expect(store.count == 1)
        #expect(store.waitingCards.map(\.ref) == [ref("alpha", "task-0001")])
    }

    /// Spec `waiting-cards`, "Full read on connecting": every answer replaces what is held.
    @Test func anAnswerReplacesEverything() {
        var store = liveStore([
            entry("alpha", "task-0001", .approve), entry("beta", "task-0002", .verify),
            entry("beta", "task-0003", .needsInput),
        ])
        _ = store.apply(answer([entry("alpha", "task-0001", .approve)]))
        #expect(store.count == 1)
        #expect(store.waitingCards.map(\.ref.board) == ["alpha"])
        _ = store.apply(answer([]))
        #expect(store.count == 0)
        #expect(store.waitingCards.isEmpty)
    }

    /// Spec `waiting-cards`, "Order of waiting cards": those that ask first, each part in the answer's order.
    @Test func orderOfWaitingCards() {
        let store = liveStore([
            entry("alpha", "task-0010", .verify), entry("alpha", "task-0003", .approve),
            entry("beta", "task-0012", .needsInput), entry("docs", "task-0002", .awaitingDecision, questions: ["c1"]),
        ])
        #expect(store.waitingCards.map(\.ref.card) == ["task-0012", "task-0002", "task-0010", "task-0003"])
        #expect(store.waitingCards.map(\.asks) == [true, true, false, false])
    }

    /// Spec `waiting-cards`, "Board name from the entry" and "Lane name as the server gives it".
    @Test func namesComeFromTheEntry() throws {
        let store = liveStore([
            entry("delta", "task-0006", .approve, boardName: "Delta work", laneName: "Sign-off", title: "Six")
        ])
        let card = try #require(store.waitingCards.first)
        #expect(card.boardName == "Delta work")
        #expect(card.laneName == "Sign-off")
        #expect(card.title == "Six")
        #expect(card.lane == .approve)
    }

    /// Spec `waiting-cards`, "More than five hundred waiting".
    @Test func aCutAnswerCountsItsCount() {
        let entries = (1...500).map { entry("alpha", "task-\($0)", .approve) }
        var cut = liveStore()
        _ = cut.apply(answer(entries, count: 620))
        #expect(cut.count == 620)
        #expect(cut.waitingCards.count == 500)
        #expect(!cut.isComplete)
        var snapshot = ConnectionSnapshot.initial(address: .standard)
        snapshot.count = cut.count
        snapshot.waiting = cut.waitingCards
        snapshot.hasRead = true
        snapshot.isCurrent = true
        snapshot.phase = .connected
        #expect(snapshot.menuHeading == "620 waiting for you")
        #expect(snapshot.moreCount == 610)
    }

    @Test func resetForgetsEverything() {
        var store = liveStore([entry("alpha", "task-0001", .needsInput)])
        store.reset()
        #expect(store.count == 0)
        #expect(!store.isLive)
        #expect(store.asks.isEmpty)
        // After a reset the next answer is a baseline again.
        #expect(store.apply(answer([entry("beta", "task-0002", .needsInput)])).isEmpty)
    }
}

@Suite struct AskTests {
    @Test func whatAsks() {
        #expect(entry("alpha", "a-1", .needsInput).asks)
        #expect(entry("alpha", "a-1", .approve, questions: ["c1"]).asks)
        #expect(entry("docs", "d-1", .awaitingDecision, questions: ["c1", "c2"]).asks)
        #expect(!entry("alpha", "a-1", .approve).asks)
        #expect(!entry("docs", "d-1", .awaitingDecision, questions: []).asks)
    }

    /// Spec `question-banners`, "Needs input on the default workflow" and "Agent asks a question".
    @Test func aNewAskIsPosted() {
        var store = liveStore([])
        #expect(
            store.apply(answer([entry("alpha", "task-0007", .needsInput, 4)])) == [.post(ref("alpha", "task-0007"))])
    }

    /// Spec `question-banners`, "A gate card without a question" and "Gates get no banner".
    @Test func gatesWithoutAQuestionGetNone() {
        var store = liveStore([])
        let decisions = store.apply(
            answer([
                entry("alpha", "task-0008", .approve), entry("alpha", "task-0009", .verify),
                entry("docs", "doc-0003", .awaitingDecision),
            ]))
        #expect(decisions.isEmpty)
        #expect(store.count == 3)
    }

    /// Spec `question-banners`, "Question on a card in Approve", "A question on a gate card of another workflow".
    @Test func aQuestionOnAGateCard() {
        var store = liveStore([entry("alpha", "task-0004", .approve, 2), entry("docs", "doc-0003", .awaitingDecision)])
        let decisions = store.apply(
            answer([
                entry("alpha", "task-0004", .approve, 2, questions: ["c1"]),
                entry("docs", "doc-0003", .awaitingDecision, questions: ["c2"]),
            ]))
        #expect(decisions == [.post(ref("alpha", "task-0004")), .post(ref("docs", "doc-0003"))])
    }

    /// Spec `question-banners`, "Question in another workflow": moved into the gate with a question.
    @Test func movedIntoAGateWithAQuestion() {
        var store = liveStore([])
        #expect(
            store.apply(answer([entry("docs", "doc-0002", .awaitingDecision, 3, questions: ["c1"])]))
                == [.post(ref("docs", "doc-0002"))])
    }

    /// Spec `question-banners`, "Question already there at launch" and "New server address".
    @Test func theBaselineGetsNoBanner() {
        var store = WaitingStore()
        #expect(store.apply(answer([entry("alpha", "task-0001", .needsInput)])).isEmpty)
        #expect(store.asks == [ref("alpha", "task-0001"): 1])
        store.reset()
        #expect(
            store.apply(answer([entry("beta", "task-0001", .needsInput), entry("beta", "task-0002", .needsInput)]))
                .isEmpty)
    }

    /// Spec `question-banners`, "Leftover banners at launch": the set handed to the sweep.
    @Test func theSweepGetsTheAskingCards() {
        let store = liveStore([
            entry("alpha", "task-0008", .needsInput), entry("alpha", "task-0007", .approve),
            entry("docs", "doc-0001", .awaitingDecision, questions: ["c1"]),
        ])
        var snapshot = ConnectionSnapshot.initial(address: .standard)
        snapshot.waiting = store.waitingCards
        snapshot.hasRead = true
        #expect(snapshot.askingCards == [ref("alpha", "task-0008"), ref("docs", "doc-0001")])
    }

    /// Spec `question-banners`, "Answered", "Question answered in a gate lane".
    @Test func anEndedAskIsWithdrawn() {
        var store = liveStore([
            entry("alpha", "task-0007", .needsInput, 3), entry("alpha", "task-0004", .approve, 2, questions: ["c1"]),
        ])
        #expect(
            store.apply(answer([entry("alpha", "task-0004", .approve, 2, questions: [])]))
                == [.withdraw(ref("alpha", "task-0004")), .withdraw(ref("alpha", "task-0007"))])
        #expect(store.asks.isEmpty)
    }

    /// Spec `question-banners`, "Asked again" and "Asked again between two reads".
    @Test func askedAgainUnderAHigherRevision() {
        var store = liveStore([entry("alpha", "task-0007", .needsInput, 3)])
        #expect(
            store.apply(answer([entry("alpha", "task-0007", .needsInput, 5)]))
                == [.withdraw(ref("alpha", "task-0007")), .post(ref("alpha", "task-0007"))])
        #expect(store.apply(answer([entry("alpha", "task-0007", .needsInput, 5)])).isEmpty)
    }

    /// A card that left and came back between two reads, now asking through a question under the same lane
    /// revision as before: the same ask, no new banner.
    @Test func theSameAskIsKnown() {
        var store = liveStore([entry("alpha", "task-0007", .needsInput, 3)])
        #expect(store.apply(answer([entry("alpha", "task-0007", .needsInput, 3, questions: ["c9"])])).isEmpty)
    }

    /// Spec `question-banners`, "Card no longer listed".
    @Test func aCardNoLongerListedIsWithdrawn() {
        var store = liveStore([entry("alpha", "task-0007", .needsInput)])
        #expect(store.apply(answer([])) == [.withdraw(ref("alpha", "task-0007"))])
    }

    /// Spec `question-banners`, "Not listed by a cut answer".
    @Test func aCutAnswerWithdrawsNothingItDoesNotList() {
        var store = liveStore([entry("alpha", "task-0007", .needsInput, 3)])
        let others = (1...500).map { entry("beta", "task-1\($0)", .approve) }
        #expect(store.apply(answer(others, count: 520)).isEmpty)
        #expect(store.asks[ref("alpha", "task-0007")] == 3)
        // A complete answer that does not list it ends it.
        #expect(store.apply(answer([])) == [.withdraw(ref("alpha", "task-0007"))])
    }

    /// Spec `question-banners`, "Asking beyond a cut first read": a card asking already at launch but beyond the
    /// cut of the first answer gets a banner when a later answer lists it.
    @Test func askingBeyondACutFirstRead() {
        let listed = (1...500).map { entry("alpha", "task-\(1000 + $0)", .approve) }
        var store = WaitingStore()
        #expect(store.apply(answer(listed, count: 501)).isEmpty)
        let later = Array(listed.dropFirst()) + [entry("alpha", "task-0600", .needsInput, 2)]
        #expect(store.apply(answer(later)) == [.post(ref("alpha", "task-0600"))])
    }

    /// Spec `question-banners`, "Leftover banners at launch": a leftover banner the sweep kept is held as an ask
    /// of unknown `lane_revision`, matched once by whatever revision the card is listed asking under.
    @Test func aKeptLeftoverIsHeldAsAnAsk() {
        var store = WaitingStore()
        store.holdLeftovers([ref("alpha", "task-0001")])
        #expect(store.asks.isEmpty)
        let listed = (1...500).map { entry("beta", "task-\(1000 + $0)", .approve) }
        _ = store.apply(answer(listed, count: 520))
        store.holdLeftovers([ref("alpha", "task-0600"), ref("alpha", "task-0601")])
        // Listed asking under any revision: no banner; then the usual rules.
        #expect(store.apply(answer(listed + [entry("alpha", "task-0601", .needsInput, 7)], count: 520)).isEmpty)
        #expect(store.asks[ref("alpha", "task-0601")] == 7)
        #expect(store.asks[ref("alpha", "task-0600")] == .some(nil))
        // Still cut and unlisted: kept. A complete answer that does not list them: both withdrawn.
        #expect(store.apply(answer(listed, count: 600)).isEmpty)
        #expect(
            store.apply(answer(Array(listed.prefix(3))))
                == [.withdraw(ref("alpha", "task-0600")), .withdraw(ref("alpha", "task-0601"))])
    }

    /// A held leftover listed without asking is withdrawn, even by a cut answer.
    @Test func aKeptLeftoverListedWithoutAskingIsWithdrawn() {
        var store = liveStore([])
        store.holdLeftovers([ref("alpha", "task-0600")])
        #expect(
            store.apply(answer([entry("alpha", "task-0600", .approve)], count: 900))
                == [.withdraw(ref("alpha", "task-0600"))])
    }

    /// A cut answer that lists the card without its ask still ends that ask.
    @Test func aCutAnswerEndsTheAsksItLists() {
        var store = liveStore([entry("alpha", "task-0007", .needsInput, 3)])
        #expect(
            store.apply(answer([entry("alpha", "task-0007", .verify, 4)], count: 600))
                == [.withdraw(ref("alpha", "task-0007"))])
    }

    /// Spec `question-banners`, "Question asked while disconnected": the read after a reconnect compares with
    /// what was held at the loss.
    @Test func questionsAfterAnOutage() {
        var store = liveStore([entry("alpha", "task-0009", .needsInput, 3), entry("alpha", "task-0010", .approve)])
        // "Question already known before the outage": same lane revision, no banner.
        // "Answered and asked again during the outage": a higher lane revision, a new banner.
        // "Question asked while disconnected": a new ask.
        let decisions = store.apply(
            answer([
                entry("alpha", "task-0009", .needsInput, 3), entry("alpha", "task-0010", .needsInput, 2),
                entry("alpha", "task-0011", .approve),
            ]))
        #expect(decisions == [.post(ref("alpha", "task-0010"))])
        #expect(
            store.apply(answer([entry("alpha", "task-0009", .needsInput, 5)]))
                == [
                    .withdraw(ref("alpha", "task-0009")), .post(ref("alpha", "task-0009")),
                    .withdraw(ref("alpha", "task-0010")),
                ])
    }

    /// Spec `question-banners`, "Asked and answered during the outage": no trace in the answer, no banner.
    @Test func askedAndAnsweredDuringAnOutage() {
        var store = liveStore([entry("alpha", "task-0001", .approve)])
        #expect(store.apply(answer([entry("alpha", "task-0001", .approve)])).isEmpty)
    }

    /// Spec `question-banners`, "Four found by one read": four posts from one answer.
    @Test func fourNewAsksFromOneAnswer() {
        var store = liveStore([])
        let decisions = store.apply(
            answer([
                entry("alpha", "task-0001", .needsInput), entry("alpha", "task-0002", .needsInput),
                entry("docs", "doc-0001", .awaitingDecision, questions: ["c1"]),
                entry("docs", "doc-0002", .awaitingDecision, questions: ["c2"]),
            ]))
        #expect(decisions.count == 4)
        let cards = decisions.compactMap { decision -> WaitingCard? in
            if case .post(let ref) = decision { return store.waitingCard(ref) }
            return nil
        }
        var batcher = BannerBatcher()
        #expect(batcher.addFound(cards, now: .zero).map(\.summaryCount) == [4])
    }

    /// Spec `question-banners`, "Summary banner withdrawn": each of the four is withdrawn as it ends, so the
    /// ledger removes the summary after the last.
    @Test func summaryWithdrawnAfterTheFourth() {
        let four = (1...4).map { entry("alpha", "task-000\($0)", .needsInput) }
        var store = liveStore(four)
        var ledger = BannerLedger()
        ledger.didPostSummary(four.map(\.ref))
        var removals: [String] = []
        for index in 1...4 {
            for decision in store.apply(answer(Array(four.dropFirst(index)))) {
                if case .withdraw(let ref) = decision { removals += ledger.withdraw(ref).map(\.entry.message) }
            }
            #expect(removals == (index == 4 ? ["withdrawn-summary"] : []), "after move \(index)")
        }
    }
}

@Suite struct BannerBatcherTests {
    private func cards(_ count: Int) -> [WaitingCard] {
        (1...count).map {
            WaitingCard(
                ref: CardRef(board: "alpha", card: "task-000\($0)"), title: "T", lane: .needsInput, boardName: "A",
                laneName: "Needs input", asks: true)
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
