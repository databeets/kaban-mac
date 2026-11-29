import Foundation
import Testing

@testable import KabanCore

// Scenarios of the change's specs as re-based on the archived first change, and those of the code review's
// precisions, each through the supervisor and the fake server.

private let address = "http://127.0.0.1:4100"

private func ref(_ id: String) -> CardRef {
    CardRef(board: "alpha", card: id)
}

private func connectedHarness(_ cards: [(id: String, lane: Lane, revision: Int)] = []) async -> Harness {
    let h = Harness()
    h.transport.setBoards([("alpha", "Alpha project")])
    h.transport.setCards("alpha", cards)
    await h.start()
    #expect(await h.connected())
    return h
}

private func posted(_ h: Harness) -> [CardRef] {
    h.banners.compactMap {
        if case .post(let card) = $0 { return card.ref }
        return nil
    }
}

private let allowed = NotificationPermissions(
    authorization: .authorized, alert: .enabled, sound: .enabled, badge: .enabled)

private func padded(_ number: Int) -> String {
    "task-" + String(repeating: "0", count: max(0, 4 - String(number).count)) + String(number)
}

@Suite struct RebasedWaitingCardsTests {
    /// Spec `waiting-cards`, "Every board is read".
    @Test func everyBoardIsRead() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha"), ("beta", "Beta"), ("gamma", "Gamma")])
        h.transport.setCards("alpha", [card("task-0001", .approve)])
        h.transport.setCards("beta", [card("task-0002", .verify)])
        h.transport.setCards("gamma", [card("task-0003", .needsInput)])
        await h.start()
        #expect(await h.connected())
        #expect(h.transport.paths == [streamPath, overviewTarget])
        #expect(!h.transport.paths.contains { $0.hasPrefix("/api/v1/boards") })
        #expect(h.last?.statusLine == "Connected to \(address) · 3 waiting")
        await h.stop()
    }

    /// Spec `waiting-cards`, "Server data replaced with lower revisions".
    @Test func serverDataReplacedWithLowerRevisions() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        h.transport.setCards("alpha", [card("task-0001", .approve, 7)])
        h.transport.sendEvent()
        await h.start()
        #expect(await h.connected())
        #expect(h.count() == 1)
        h.transport.replaceData()
        h.transport.setCards("alpha", [card("task-0001", .inbox, 1)])
        h.transport.closeStreams()
        await h.clock.advance(by: .seconds(2), step: .milliseconds(500))
        #expect(await eventually { h.last?.phase == .connected && h.count() == 0 })
        #expect(h.last?.statusLine == "Connected to \(address) · 0 waiting")
        await h.stop()
    }

    /// Spec `waiting-cards`, "An older event does not undo the read": an event whose id sorts before the held
    /// answer's `last_event` calls for no read once that answer is applied.
    @Test func anOlderEventDoesNotUndoTheRead() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        h.transport.setCards("alpha", [card("task-0001", .inbox)])
        _ = h.transport.nextEventID()  // E1: the connect read's `last_event`
        await h.start()
        #expect(await h.connected())
        #expect(h.count() == 0)
        let e2 = h.transport.nextEventID()
        let e3 = h.transport.nextEventID()
        h.transport.delayRead(overviewTarget, .seconds(2))
        // E3 calls for the read; the answer is made now, with `last_event` E3 and no card listed.
        h.transport.send("id: \(e3)\nevent: card.updated\ndata: {}\n\n")
        #expect(await eventually { h.transport.overviewRequests.count == 2 })
        h.transport.move("alpha", "task-0001", to: .approve)
        h.transport.send("id: \(e2)\nevent: card.moved\ndata: {\"board\":\"alpha\",\"card\":\"task-0001\"}\n\n")
        await settle()
        await h.clock.advance(by: .seconds(2), step: .milliseconds(100))
        #expect(await eventually { h.transport.overviewRequests.count == 2 && h.last?.count == 0 })
        let answered = h.clock.now()
        await h.clock.advance(by: .seconds(3), step: .milliseconds(100))
        #expect(h.transport.overviewRequests.count == 2)
        #expect(h.clock.now() - answered >= .seconds(3))
        #expect(h.last?.statusLine == "Connected to \(address) · 0 waiting")
        await h.stop()
    }

    /// Spec `waiting-cards`, "The interval falls due during a read". The scenario holds the answer 15 seconds,
    /// which "Losing the connection" (no complete answer within 10 seconds) turns into a lost connection; so here
    /// the last read was answered 55 seconds ago and the next one is held 8 seconds: the 60 seconds fall due while
    /// it is open, and the periodic read comes 60 seconds after its answer, and not before.
    @Test func theIntervalFallsDueDuringARead() async {
        let h = await connectedHarness()
        await h.clock.advance(by: .seconds(55), step: .seconds(1))
        h.transport.delayRead(overviewTarget, .seconds(8))
        h.transport.sendEvent()
        #expect(await eventually { h.transport.overviewRequests.count == 2 })
        await h.clock.advance(by: .seconds(8), step: .milliseconds(100))
        h.transport.delayRead(overviewTarget, nil)
        let answeredAt = Duration.seconds(63)
        #expect(h.clock.now() >= answeredAt)
        while h.clock.now() < answeredAt + .milliseconds(59_900) {
            await h.clock.advance(by: .milliseconds(100))
        }
        #expect(h.transport.overviewRequests.count == 2, "\(h.transport.overviewRequests.map(\.at))")
        #expect(!h.messages.contains("reread periodic"))
        await h.clock.advance(by: .milliseconds(900), step: .milliseconds(100))
        #expect(await eventually { h.messages.contains("reread periodic") })
        let periodic = h.transport.overviewRequests[2].at
        #expect(periodic >= answeredAt + .seconds(60) && periodic <= answeredAt + .seconds(61), "\(periodic)")
        #expect(h.transport.mostOpenReads == 1)
        await h.stop()
    }
}

@Suite struct RebasedServerConnectionTests {
    /// Spec `server-connection`, "Board list fails after the stream opens": the app never asks for the board list,
    /// so a board list that fails changes nothing.
    @Test func boardListFailsAfterTheStreamOpens() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        h.transport.setCards("alpha", [card("task-0001", .approve)])
        h.transport.overrideStream(.fail)
        await h.start()
        await h.clock.advance(by: .seconds(11), step: .milliseconds(500))
        #expect(h.last?.phase == .notConnected(.unreachable))
        let before = h.messages.count
        h.transport.override("/api/v1/boards", .json(404, "{\"error\":\"not found\"}"))
        h.transport.overrideStream(nil)
        await h.supervisor.tryAgain()
        #expect(await h.connected())
        let answered = h.transport.overviewRequests.last!.at
        #expect(h.clock.now() - answered < .seconds(2))
        let states = h.messages.dropFirst(before).filter { $0.hasPrefix("state") }
        #expect(Array(states) == ["state connected \(address)"])
        #expect(!h.transport.paths.contains { $0.hasPrefix("/api/v1/boards") })
        await h.stop()
    }

    /// Spec `server-connection`, "Server replaced by an older one", as amended: a loss like any other, keeping the
    /// last known cards.
    @Test func serverReplacedByAnOlderOneKeepsTheLastKnownCards() async {
        let h = await connectedHarness([card("task-0001", .verify), card("task-0002", .approve)])
        var presenter = DockPresenter()
        _ = presenter.update(to: h.last!.dock)
        h.transport.override(overviewTarget, .json(404, "{\"error\":\"not found\"}"))
        h.transport.closeStreams()
        #expect(await eventually { h.last?.phase == .connecting })
        await h.clock.advance(by: .seconds(1), step: .milliseconds(100))
        #expect(await eventually { h.last?.phase == .notConnected(.tooOld) })
        let notFound = h.transport.overviewRequests.last!.at
        #expect(h.clock.now() - notFound < .seconds(2))
        let snapshot = h.last!
        #expect(presenter.update(to: snapshot.dock).map(\.message) == ["icon not-connected", "badge none"])
        #expect(h.messages.contains("state not-connected \(address) too-old"))
        #expect(snapshot.statusLine == "Not connected: the Kaban server at \(address) is too old for this app")
        #expect(snapshot.menuHeading == "Last known: 2 waiting (not connected)")
        #expect(snapshot.listedCards.map(\.ref.card).sorted() == ["task-0001", "task-0002"])
        #expect(snapshot.menuBarAccessibilityLabel == "Kaban, not connected")
        await h.stop()
    }
}

@Suite struct RebasedQuestionBannerTests {
    /// Spec `question-banners`, "Asking beyond a cut first read".
    @Test func askingBeyondACutFirstRead() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        let listed = (1...500).map { card(padded(1000 + $0), .approve) }
        h.transport.setCards("alpha", listed + [card("task-0600", .needsInput)])
        await h.start()
        #expect(await h.connected())
        #expect(h.count() == 501)
        #expect(h.last?.waiting.count == 500)
        #expect(!h.last!.waiting.contains { $0.ref.card == "task-0600" })
        h.transport.moveWithEvent("alpha", padded(1001), to: .archive)
        #expect(await h.advance { posted(h).contains(ref("task-0600")) })
        #expect(h.count() == 500)
        await h.stop()
    }

    /// Spec `question-banners`, "Leftover banner beyond a cut first read": the leftover of a card the first answer
    /// does not list stays, is held as an ask, and is withdrawn once an answer lists every card it counts.
    @MainActor @Test func leftoverBannerBeyondACutFirstRead() async {
        let center = FakeNotificationCenter(allowed)
        center.deliveredBanners = [.card(ref("task-0600")), .summary]
        let log = RecordingLogSink()
        let service = NotificationService(client: center, log: log)
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        let waiting = (1...520).map { card(padded(1000 + $0), .approve) }
        h.transport.setCards("alpha", waiting + [card("task-0600", .implement, 4)])
        await h.supervisor.setLeftovers(await service.loadLeftovers(), of: .standard)
        await h.start()
        #expect(await h.connected())
        #expect(h.count() == 520)
        #expect(h.banners == [.keepLeftovers([ref("task-0600")])])
        await service.perform(h.banners, bannersOn: true)
        #expect(log.messages == ["withdrawn-summary"])
        for index in 1...20 { h.transport.moveWithEvent("alpha", padded(1000 + index), to: .archive) }
        var withdrawn = false
        for _ in 0..<50 where !withdrawn {
            await h.clock.advance(by: .milliseconds(100))
            withdrawn = h.banners.contains(.withdraw(ref("task-0600")))
        }
        #expect(withdrawn)
        #expect(h.count() == 500)
        await service.perform(Array(h.banners.dropFirst()), bannersOn: true)
        #expect(log.messages.filter { $0 == "withdrawn alpha/task-0600" }.count == 1)
        #expect(h.banners.filter { $0 == .withdraw(ref("task-0600")) }.count == 1)
        #expect(!posted(h).contains(ref("task-0600")))
        await h.stop()
    }

    /// A first answer that is cut and leaves out the leftover's card, with an event during that read, so that the
    /// next read follows at once and lists the card asking: the sweep is part of the first answer's handling, so
    /// the card is held before that second answer is applied, and no banner is posted for it again.
    @Test func aSecondAnswerRightAfterTheFirstDoesNotPostAKeptLeftover() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        let listed = (1...500).map { card(padded(1000 + $0), .approve) }
        h.transport.setCards("alpha", listed + [card("task-0600", .needsInput, 3)])
        await h.supervisor.setLeftovers([ref("task-0600")], of: .standard)
        h.transport.delayRead(overviewTarget, .seconds(2))
        await h.start()
        #expect(await eventually { h.transport.overviewRequests.count == 1 })
        // During the first read: a listed card leaves, with an event; the held answer was made before it.
        h.transport.moveWithEvent("alpha", padded(1001), to: .archive)
        h.transport.delayRead(overviewTarget, nil)
        await settle()
        await h.clock.advance(by: .seconds(2), step: .milliseconds(100))
        #expect(await eventually { h.transport.overviewRequests.count == 2 && h.count() == 500 })
        #expect(h.last!.waiting.contains { $0.ref.card == "task-0600" })
        await h.clock.advance(by: .seconds(2), step: .milliseconds(100))
        #expect(h.banners == [.keepLeftovers([ref("task-0600")])])
        await h.stop()
    }

    /// The mirror: a complete second answer right after the first, without the card, withdraws it once, then.
    @Test func aSecondCompleteAnswerWithdrawsAKeptLeftoverOnce() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        let listed = (1...501).map { card(padded(1000 + $0), .approve) }
        h.transport.setCards("alpha", listed + [card("task-0600", .implement, 3)])
        await h.supervisor.setLeftovers([ref("task-0600")], of: .standard)
        h.transport.delayRead(overviewTarget, .seconds(2))
        await h.start()
        #expect(await eventually { h.transport.overviewRequests.count == 1 })
        h.transport.moveWithEvent("alpha", padded(1001), to: .archive)
        h.transport.delayRead(overviewTarget, nil)
        await settle()
        await h.clock.advance(by: .seconds(2), step: .milliseconds(100))
        #expect(await eventually { h.transport.overviewRequests.count == 2 && h.count() == 500 })
        await h.clock.advance(by: .seconds(2), step: .milliseconds(100))
        #expect(h.banners == [.keepLeftovers([ref("task-0600")]), .withdraw(ref("task-0600"))])
        await h.stop()
    }

    /// A leftover the sweep kept for a card listed beyond the cut later, asking, is not posted again.
    @Test func aKeptLeftoverListedLaterIsNotPostedAgain() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        let listed = (1...500).map { card(padded(1000 + $0), .approve) }
        h.transport.setCards("alpha", listed + [card("task-0600", .needsInput, 3)])
        await h.supervisor.setLeftovers([ref("task-0600")], of: .standard)
        await h.start()
        #expect(await h.connected())
        #expect(h.count() == 501)
        #expect(!h.last!.waiting.contains { $0.ref.card == "task-0600" })
        h.transport.moveWithEvent("alpha", padded(1001), to: .archive)
        #expect(await eventually { h.count() == 500 && h.last!.waiting.contains { $0.ref.card == "task-0600" } })
        await h.clock.advance(by: .seconds(2), step: .milliseconds(100))
        #expect(!posted(h).contains(ref("task-0600")))
        await h.stop()
    }

    /// A held leftover stays held across a reconnect: the read after it, listing the card asking, posts nothing,
    /// and a later complete answer without it withdraws it.
    @Test func aKeptLeftoverAcrossAReconnect() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        let listed = (1...500).map { card(padded(1000 + $0), .approve) }
        h.transport.setCards("alpha", listed + [card("task-0600", .needsInput, 3)])
        await h.supervisor.setLeftovers([ref("task-0600")], of: .standard)
        await h.start()
        #expect(await h.connected())
        #expect(!h.last!.waiting.contains { $0.ref.card == "task-0600" })
        h.transport.move("alpha", padded(1001), to: .archive)
        h.transport.closeStreams()
        await h.clock.advance(by: .seconds(2), step: .milliseconds(100))
        #expect(await eventually { h.last?.phase == .connected && h.count() == 500 })
        #expect(h.messages.filter { $0 == "reread connect" }.count == 2)
        #expect(h.last!.waiting.contains { $0.ref.card == "task-0600" })
        await h.clock.advance(by: .seconds(2), step: .milliseconds(100))
        #expect(!posted(h).contains(ref("task-0600")))
        h.transport.moveWithEvent("alpha", "task-0600", to: .implement)
        #expect(await h.advance { h.banners.contains(.withdraw(ref("task-0600"))) })
        await h.stop()
    }

    /// An address change forgets the held leftovers and the sweep: the new server's card of the same name is its
    /// own, and gets a banner when it asks; leftovers handed over for the old address are ignored.
    @Test func leftoversAcrossAnAddressChange() async throws {
        let clock = ManualClock()
        let a = FakeTransport(clock: clock)
        a.setBoards([("alpha", "Alpha")])
        a.setCards("alpha", (1...500).map { card(padded(1000 + $0), .approve) } + [card("task-0600", .needsInput)])
        let b = FakeTransport(clock: clock)
        b.setBoards([("alpha", "Alpha")])
        let addressB = try #require(ServerAddress(parsing: "http://localhost:4999"))
        let banners = Locked<[BannerAction]>([])
        let last = Locked<ConnectionSnapshot?>(nil)
        let supervisor = ConnectionSupervisor(
            address: .standard, clock: clock, log: RecordingLogSink(),
            makeClient: { address in
                KabanClient(address: address, transport: address == addressB ? b : a, clock: clock)
            },
            onSnapshot: { snapshot in last.withLock { $0 = snapshot } },
            onBanners: { _, actions in banners.withLock { $0 += actions } })
        await supervisor.setLeftovers([ref("task-0600")], of: .standard)
        await supervisor.start()
        #expect(await eventually { last.withLock { $0?.phase } == .connected })
        #expect(banners.withLock { $0 } == [.keepLeftovers([ref("task-0600")])])
        await supervisor.changeAddress(addressB)
        await supervisor.setLeftovers([ref("task-0600")], of: .standard)
        #expect(await eventually { last.withLock { $0?.phase == .connected && $0?.address == addressB } })
        b.moveWithEvent("alpha", "task-0600", to: .needsInput)
        var postedOnB = false
        for _ in 0..<30 where !postedOnB {
            await clock.advance(by: .milliseconds(100))
            postedOnB = banners.withLock {
                $0.contains { if case .post(let c) = $0 { c.ref == ref("task-0600") } else { false } }
            }
        }
        #expect(postedOnB)
        #expect(banners.withLock { $0.filter { if case .keepLeftovers = $0 { true } else { false } }.count } == 1)
        await supervisor.stop()
    }

    /// Leftovers handed over for another address are not held.
    @Test func leftoversOfAnotherAddressAreNotHeld() async throws {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha project")])
        let other = try #require(ServerAddress(parsing: "http://localhost:4999"))
        await h.supervisor.setLeftovers([ref("task-0600")], of: other)
        await h.start()
        #expect(await h.connected())
        #expect(h.banners.isEmpty)
        h.transport.moveWithEvent("alpha", "task-0600", to: .needsInput)
        #expect(await h.advance { posted(h) == [ref("task-0600")] })
        await h.stop()
    }
}

@Suite struct RebasedBoardWindowTests {
    /// Spec `board-window`, "List item names its board and lane": the list item is one accessibility element
    /// combining these two texts (`WaitingListView`), so its accessible text holds all four. That the window's
    /// accessibility tree reads it so is the on-screen check's.
    @Test func listItemNamesItsBoardAndLane() {
        let doc = WaitingCard(
            ref: CardRef(board: "docs", card: "doc-0002"), title: "Pricing page draft", lane: .awaitingDecision,
            boardName: "Document review", laneName: "Awaiting decision", asks: false)
        let text = Texts.cardLine(doc) + " " + Texts.cardPlace(doc)
        for part in ["doc-0002", "Pricing page draft", "Document review", "Awaiting decision"] {
            #expect(text.contains(part), "\(part)")
        }
    }
}
