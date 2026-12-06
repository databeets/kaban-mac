import Foundation
import Testing

@testable import KabanCore

private let address = "http://127.0.0.1:4180"

private func states(_ h: Harness, after count: Int = 0) -> [String] {
    h.messages.dropFirst(count).filter { $0.hasPrefix("state") }
}

/// A harness connected to a server with board `alpha` and the given cards.
private func connectedHarness(_ cards: [(id: String, lane: Lane, revision: Int)] = []) async -> Harness {
    let h = Harness()
    h.transport.setBoards([("alpha", "Alpha project")])
    h.transport.setCards("alpha", cards)
    await h.start()
    #expect(await h.connected())
    return h
}

/// Spec `waiting-cards`, "Which events call for a read" and "Messages without an id call for no read", through the
/// supervisor and the fake server's recorded requests.
@Suite struct StreamMessageTests {
    @Test func everyKindOfEventCallsForARead() async {
        let h = await connectedHarness()
        h.transport.sendEvent()
        #expect(await eventually { h.transport.overviewRequests.count == 2 })
        for type in ["card.updated", "run.changed", "card.commented", "workflow.replaced", "something.new"] {
            await h.clock.advance(by: .seconds(3), step: .seconds(1))
            let before = h.transport.overviewRequests.count
            let sentAt = h.clock.now()
            h.transport.sendEvent(type: type, data: "{\"board\":\"alpha\",\"x\":[1,2]}")
            #expect(await eventually { h.transport.overviewRequests.count == before + 1 }, "\(type)")
            #expect(h.transport.overviewRequests.last?.at == sentAt)
        }
        #expect(h.messages.filter { $0 == "reread event" }.count == 6)
        await h.stop()
    }

    /// "Data is not read".
    @Test func dataIsNotRead() async {
        let h = await connectedHarness()
        let before = h.messages.count
        h.transport.sendEvent(type: "card.moved", data: "not json")
        #expect(await eventually { h.transport.overviewRequests.count == 2 })
        #expect(states(h, after: before).isEmpty)
        await h.stop()
    }

    /// "An event already reflected".
    @Test func eventsAlreadyReflectedCallForNoRead() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        for _ in 1...5 { _ = h.transport.nextEventID() }
        await h.start()
        #expect(await h.connected())
        h.transport.send("id: \(eventID(5))\nevent: card.moved\ndata: {}\n\nid: \(eventID(3))\ndata: {}\n\n")
        await settle()
        await h.clock.advance(by: .seconds(3), step: .milliseconds(500))
        #expect(h.transport.overviewRequests.count == 1)
        await h.stop()
    }

    /// "Pings call for no read".
    @Test func pingsCallForNoRead() async {
        let h = await connectedHarness()
        h.transport.sendEvent()
        #expect(await eventually { h.transport.overviewRequests.count == 2 })
        for _ in 0..<6 {
            await h.clock.advance(by: .seconds(5), step: .seconds(1))
            h.transport.sendPing()
            await settle()
        }
        #expect(h.transport.overviewRequests.count == 2)
        await h.stop()
    }

    /// "Comments and unnamed messages", with `last_event` `null`.
    @Test func commentsAndMessagesWithoutAnIDCallForNoRead() async {
        let h = await connectedHarness()
        h.transport.send(": a comment\n\nevent: card.moved\ndata: {\"board\":\"alpha\"}\n\n")
        await settle()
        await h.clock.advance(by: .seconds(3), step: .milliseconds(500))
        #expect(h.transport.overviewRequests.count == 1)
        await h.stop()
    }

    /// Spec `server-connection`, "Noise on the stream is ignored".
    @Test func noiseOnTheStreamIsIgnored() async {
        let h = await connectedHarness([card("task-0001", .implement)])
        let before = h.messages.count
        h.transport.send(": comment\n\nevent: card.created\ndata: {}\n\n")
        h.transport.sendEvent(type: "card.moved", data: "not json")
        h.transport.moveWithEvent("alpha", "task-0001", to: .verify)
        #expect(await eventually { h.count() == 1 })
        #expect(states(h, after: before).isEmpty)
        await h.stop()
    }
}

/// Spec `waiting-cards`, "Events during a read" and "One read at a time".
@Suite struct ReadsOneAtATimeTests {
    @Test func eventsDuringAReadLeadToOneMoreRead() async {
        let h = await connectedHarness()
        h.transport.delayRead(overviewTarget, .seconds(2))
        h.transport.sendEvent()
        #expect(await eventually { h.transport.overviewRequests.count == 2 })
        for _ in 0..<3 { h.transport.sendEvent() }
        await settle()
        await h.clock.advance(by: .seconds(2), step: .milliseconds(100))
        #expect(await eventually { h.transport.overviewRequests.count == 3 })
        #expect(h.transport.overviewRequests[2].at == .seconds(2))
        await h.clock.advance(by: .seconds(5), step: .milliseconds(100))
        #expect(h.transport.overviewRequests.count == 3)
        #expect(h.transport.mostOpenReads == 1)
        await h.stop()
    }

    /// "Events the answer already reflects": the held answer is made after the second event.
    @Test func eventsTheAnswerReflectsCallForNoMore() async {
        let h = await connectedHarness()
        h.transport.answerWhenSent(true)
        h.transport.delayRead(overviewTarget, .seconds(2))
        h.transport.sendEvent()
        #expect(await eventually { h.transport.overviewRequests.count == 2 })
        h.transport.sendEvent()
        await settle()
        await h.clock.advance(by: .seconds(2), step: .milliseconds(100))
        await h.clock.advance(by: .seconds(3), step: .milliseconds(100))
        #expect(h.transport.overviewRequests.count == 2)
        await h.stop()
    }

    /// "A move during the read is kept".
    @Test func aMoveDuringTheReadIsKept() async {
        let h = await connectedHarness([card("task-0001", .inbox)])
        h.transport.delayRead(overviewTarget, .seconds(2))
        h.transport.sendEvent()
        #expect(await eventually { h.transport.overviewRequests.count == 2 })
        h.transport.moveWithEvent("alpha", "task-0001", to: .approve)
        h.transport.delayRead(overviewTarget, nil)
        await settle()
        await h.clock.advance(by: .seconds(2), step: .milliseconds(100))
        #expect(await eventually { h.count() == 1 })
        await h.stop()
    }

    /// "Reads never overlap": answers 1 second after each request, 20 events 100 ms apart.
    @Test func readsNeverOverlap() async {
        let h = await connectedHarness()
        h.transport.delayRead(overviewTarget, .seconds(1))
        let first = h.clock.now()
        for _ in 0..<20 {
            h.transport.sendEvent()
            await settle()
            await h.clock.advance(by: .milliseconds(100))
        }
        await h.clock.advance(by: .seconds(3), step: .milliseconds(100))
        let reads = h.transport.overviewRequests.dropFirst().map(\.at)
        #expect(reads.count <= 4 && reads.count >= 2, "\(reads)")
        #expect(h.transport.mostOpenReads == 1)
        // Each request arrives once the one before has been answered, 1 second later.
        for (earlier, later) in zip(reads, reads.dropFirst()) { #expect(later - earlier >= .seconds(1)) }
        #expect(reads.first == first)
        await h.stop()
    }

    /// "The interval adds no read during an open read".
    @Test func theIntervalWaitsForAnOpenRead() async {
        let h = await connectedHarness()
        await h.clock.advance(by: .seconds(59), step: .seconds(1))
        h.transport.delayRead(overviewTarget, .seconds(5))
        h.transport.sendEvent()
        #expect(await eventually { h.transport.overviewRequests.count == 2 })
        await h.clock.advance(by: .milliseconds(4_900), step: .milliseconds(100))
        #expect(h.transport.overviewRequests.count == 2)
        await h.clock.advance(by: .seconds(6), step: .milliseconds(100))
        #expect(h.transport.mostOpenReads == 1)
        // The interval that fell due during the open read is dropped: that read's answer, at 64 s, restarts the
        // 60 seconds.
        #expect(h.messages.filter { $0.hasPrefix("reread") } == ["reread connect", "reread event"])
        await h.clock.advance(by: .seconds(54), step: .milliseconds(100))
        #expect(h.clock.now() < .seconds(124))
        #expect(!h.messages.contains("reread periodic"))
        await h.clock.advance(by: .seconds(1), step: .milliseconds(100))
        #expect(await eventually { h.messages.contains("reread periodic") })
        #expect(h.transport.overviewRequests.last?.at == .seconds(124))
        await h.stop()
    }

    /// "Read for an event without an answer": its deadline loses the connection.
    @Test func readForAnEventWithoutAnAnswer() async {
        let h = await connectedHarness()
        h.transport.override(overviewTarget, .hold)
        h.transport.sendEvent()
        #expect(await eventually { h.transport.overviewRequests.count == 2 })
        let asked = h.clock.now()
        await h.clock.advance(by: .milliseconds(9_900), step: .milliseconds(100))
        #expect(h.last?.phase == .connected)
        await h.clock.advance(by: .milliseconds(200), step: .milliseconds(100))
        #expect(h.last?.phase == .connecting)
        await h.clock.advance(by: .seconds(1), step: .milliseconds(100))
        let streams = h.transport.requests.filter { $0.path == streamPath }.map { ($0.at - asked).seconds }
        #expect(streams.count == 2 && abs(streams[1] - 11) < 0.15)
        await h.stop()
    }
}

@Suite struct BaselineAndAddressTests {
    /// Spec `question-banners`, "Answered", for a question already there at the first read: the banner this run
    /// never posted (one an earlier run left, kept at launch) is withdrawn when the question is answered.
    @Test func aQuestionFromTheFirstReadIsWithdrawnWhenAnswered() async {
        let h = await connectedHarness([card("task-0008", .needsInput, 3)])
        await h.clock.advance(by: .seconds(2), step: .milliseconds(500))
        #expect(h.banners.isEmpty)
        #expect(h.last?.askingCards == [CardRef(board: "alpha", card: "task-0008")])
        h.transport.moveWithEvent("alpha", "task-0008", to: .implement)
        #expect(await eventually { h.banners == [.withdraw(CardRef(board: "alpha", card: "task-0008"))] })
        await h.stop()
    }

    /// A read the old address answers after an address change is not applied to the new address's count.
    @Test func anOldAddressesAnswerIsNotApplied() async throws {
        let clock = ManualClock()
        let a = FakeTransport(clock: clock)
        a.setBoards([("alpha", "Alpha")])
        a.setCards("alpha", [card("task-0001", .implement)] + (2...8).map { card("task-000\($0)", .implement) })
        let b = FakeTransport(clock: clock)
        b.setBoards([("beta", "Beta")])
        b.setCards("beta", [card("task-0101", .approve), card("task-0102", .verify)])
        let addressB = try #require(ServerAddress(parsing: "http://localhost:4999"))
        let log = RecordingLogSink()
        let last = Locked<ConnectionSnapshot?>(nil)
        let supervisor = ConnectionSupervisor(
            address: .standard, clock: clock, log: log,
            makeClient: { address in
                KabanClient(address: address, transport: address == addressB ? b : a, clock: clock)
            },
            onSnapshot: { snapshot in last.withLock { $0 = snapshot } }, onBanners: { _, _ in })
        await supervisor.start()
        #expect(await eventually { last.withLock { $0?.phase } == .connected })
        // On A, 7 cards move into gates; the read their event calls for is held past the change.
        a.gate(overviewTarget)
        for index in 2...8 { a.move("alpha", "task-000\(index)", to: .approve) }
        a.sendEvent()
        #expect(await eventually { a.overviewRequests.count == 2 })
        await supervisor.changeAddress(addressB)
        #expect(await eventually { last.withLock { $0?.phase == .connected && $0?.count == 2 } })
        a.openGate()
        await settle()
        await clock.advance(by: .seconds(2), step: .milliseconds(250))
        #expect(last.withLock { $0?.count } == 2)
        #expect(last.withLock { $0?.address } == addressB)
        #expect(!log.messages.contains("count 7"))
        await supervisor.stop()
    }
}

/// Spec `server-connection`, "Stream opens and closes at once": an answer that comes once the stream has ended never
/// makes the attempt connected, even when the reader has not reached the end yet.
@Suite struct StreamEndsFirstTests {
    @Test func anAnswerAfterTheStreamEndedDoesNotConnect() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        h.transport.endStreamsAtOpen(true)
        await h.start()
        await h.clock.advance(by: .seconds(1), step: .milliseconds(100))
        #expect(h.transport.overviewRequests.count >= 1)
        #expect(!h.messages.contains { $0.hasPrefix("state connected") })
        #expect(h.last?.phase == .connecting)
        h.transport.closeStreams()
        await h.stop()
    }

    @Test func whileNotConnectedThreeAttemptsStayNotConnected() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        h.transport.overrideStream(.fail)
        await h.start()
        await h.clock.advance(by: .seconds(11), step: .milliseconds(500))
        #expect(h.last?.phase == .notConnected(.unreachable))
        let before = h.messages.count
        h.transport.overrideStream(nil)
        h.transport.endStreamsAtOpen(true)
        let streams = h.transport.requests.filter { $0.path == streamPath }.count
        for attempt in 1...3 {
            await h.supervisor.tryAgain()
            #expect(
                await eventually {
                    h.transport.requests.filter { $0.path == streamPath }.count == streams + attempt
                        && h.transport.overviewRequests.count >= attempt
                })
            await settle()
            #expect(h.last?.phase == .notConnected(.unreachable))
        }
        #expect(h.transport.requests.filter { $0.path == streamPath }.count == streams + 3)
        #expect(!h.messages.dropFirst(before).contains { $0.hasPrefix("state") })
        h.transport.closeStreams()
        await h.stop()
    }

    /// The same with a stream the reader sees end at once and an overview that answers at once.
    @Test func streamAndAnswerAtOnce() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        h.transport.overrideStream(.body(200, "text/event-stream", ""))
        await h.start()
        await h.clock.advance(by: .seconds(30), step: .milliseconds(500))
        #expect(!h.messages.contains { $0.hasPrefix("state connected") })
        await h.stop()
    }
}

/// Spec `server-connection`, "Server without the overview"; `activity-log`, "Too old logged once"; `dock-badge`,
/// "Server too old"; `app-settings`, "Too old status"; `menu-bar-item`, "Server too old".
@Suite struct TooOldTests {
    private func olderServer(_ h: Harness) {
        h.transport.setBoards([("alpha", "Alpha")])
        h.transport.setCards("alpha", [card("task-0001", .approve), card("task-0002", .approve)])
        h.transport.override(overviewTarget, .json(404, "{\"error\":\"not found\"}"))
    }

    @Test func olderServerAtLaunch() async {
        let h = Harness()
        olderServer(h)
        await h.start()
        #expect(await eventually { h.last?.phase == .notConnected(.tooOld) })
        let snapshot = h.last!
        #expect(snapshot.statusLine == "Not connected: the Kaban server at \(address) is too old for this app")
        #expect(snapshot.menuConnectionLine == "Not connected: the Kaban server at \(address) is too old for this app")
        #expect(snapshot.menuHeading == "Not connected")
        #expect(snapshot.listedCards.isEmpty)
        #expect(snapshot.menuBarAccessibilityLabel == "Kaban, not connected")
        #expect(snapshot.dock == DockState(badge: nil, iconConnected: false))
        #expect(snapshot.count == 0)
        #expect(!snapshot.isConnected)
        var presenter = DockPresenter()
        _ = presenter.update(to: ConnectionSnapshot.initial(address: .standard).dock)
        #expect(presenter.update(to: snapshot.dock).map(\.message) == ["icon not-connected", "badge none"])
        // At once: no time has passed on the clock.
        #expect(h.clock.now() == .zero)
        await h.clock.advance(by: .seconds(40), step: .milliseconds(500))
        #expect(h.messages.filter { $0 == "state not-connected \(address) too-old" }.count == 1)
        #expect(!h.messages.contains { $0.contains("not-kaban") })
        #expect(states(h) == ["state connecting \(address)", "state not-connected \(address) too-old"])
        #expect(!h.transport.paths.contains { $0.hasPrefix("/api/v1/boards") })
        #expect(h.transport.requests.filter { $0.path == streamPath }.count >= 4)
        #expect(h.transport.paths.allSatisfy { $0 == streamPath || $0 == overviewTarget })
        await h.stop()
    }

    @Test func serverUpdated() async {
        let h = Harness()
        olderServer(h)
        await h.start()
        #expect(await eventually { h.last?.phase == .notConnected(.tooOld) })
        await h.clock.advance(by: .seconds(20), step: .milliseconds(500))
        h.transport.override(overviewTarget, nil)
        let updated = h.clock.now()
        while h.last?.phase != .connected && h.clock.now() - updated < .seconds(12) {
            await h.clock.advance(by: .milliseconds(100))
        }
        #expect(h.clock.now() - updated <= .seconds(11))
        #expect(h.last?.statusLine == "Connected to \(address) · 2 waiting")
        #expect(h.last?.dock == DockState(badge: 2, iconConnected: true))
        await h.stop()
    }

    @Test func serverReplacedByAnOlderOne() async {
        let h = await connectedHarness([card("task-0001", .verify), card("task-0002", .approve)])
        h.transport.override(overviewTarget, .json(404, "{\"error\":\"not found\"}"))
        h.transport.closeStreams()
        #expect(await eventually { h.last?.phase == .connecting })
        await h.clock.advance(by: .seconds(1), step: .milliseconds(100))
        #expect(await eventually { h.last?.phase == .notConnected(.tooOld) })
        let notFound = h.transport.overviewRequests.last!.at
        #expect(h.clock.now() - notFound < .seconds(2))
        #expect(h.last?.dock == DockState(badge: nil, iconConnected: false))
        #expect(h.messages.contains("state not-connected \(address) too-old"))
        await h.stop()
    }

    /// The board window follows its own page check for a server too old for the app (design decision 8).
    @Test func theBoardWindowTreatsItLikeUnreachable() {
        #expect(ExplanationChooser.choose(check: .unreachable, phase: .notConnected(.tooOld)) == .unreachable)
        #expect(ExplanationChooser.choose(check: .notServed(status: 404), phase: .notConnected(.tooOld)) == .noWebApp)
        #expect(ExplanationChooser.choose(check: .served, phase: .notConnected(.tooOld)) == nil)
    }

    /// A stream with an error status is "not Kaban", never too old.
    @Test func aStreamErrorIsNotTooOld() async {
        let h = Harness()
        h.transport.overrideStream(.json(404, "{\"error\":\"x\"}"))
        await h.start()
        #expect(await eventually { h.last?.phase == .notConnected(.notKaban) })
        await h.stop()
    }
}

/// Spec `server-connection`, "What an overview answer must hold", "What an overview entry must hold" and
/// `waiting-cards`, "Open questions of the wrong type", through the supervisor.
@Suite struct MalformedOverviewTests {
    @Test(arguments: [
        "{\"at\":\"2026-11-28T10:00:00Z\",\"last_event\":null,\"groups\":[]}",
        "{\"last_event\":null,\"groups\":[{\"group\":\"waiting-on-me\",\"count\":\"3\",\"entries\":[]}]}",
        "{\"last_event\":null,\"groups\":[{\"group\":\"waiting-on-me\",\"count\":1,\"entries\":[{\"card\":{\"id\":\"t-1\",\"board\":\"a\",\"title\":\"T\",\"lane\":\"approve\",\"lane_revision\":1,\"open_questions\":\"c1\"},\"board_name\":\"A\",\"lane_name\":\"Approve\"}]}]}",
        "{\"last_event\":null,\"groups\":[{\"group\":\"waiting-on-me\",\"count\":1,\"entries\":[{\"card\":{\"id\":\"t-1\",\"board\":\"a\",\"title\":\"T\",\"lane\":\"approve\",\"lane_revision\":1},\"board_name\":\"A\"}]}]}",
    ])
    func malformedAnswersAreNotKaban(body: String) async {
        let h = Harness()
        h.transport.override(overviewTarget, .json(200, body))
        await h.start()
        #expect(await eventually { h.last?.phase == .notConnected(.notKaban) })
        #expect(h.last?.statusLine == "Not connected: \(address) is not a Kaban server")
        await h.stop()
    }

    /// Spec `waiting-cards`, "Keys added later".
    @Test func keysAddedLaterChangeNothing() async {
        let h = Harness()
        let entry =
            "{\"card\":{\"id\":\"t-1\",\"board\":\"a\",\"title\":\"T\",\"lane\":\"approve\",\"lane_revision\":1,\"priority\":2},\"board_name\":\"A\",\"lane_name\":\"Approve\",\"nudge\":true}"
        let body =
            "{\"at\":\"x\",\"last_event\":null,\"next_change\":1,\"groups\":[{\"group\":\"agents-working\",\"count\":0,\"entries\":[]},{\"group\":\"waiting-on-me\",\"count\":2,\"entries\":[\(entry),\(entry)]},{\"group\":\"stuck\",\"count\":5,\"entries\":[]}]}"
        h.transport.override(overviewTarget, .json(200, body))
        await h.start()
        #expect(await h.connected())
        #expect(h.last?.statusLine == "Connected to \(address) · 2 waiting")
        await h.stop()
    }
}

/// Spec `server-connection`, "Silent stream", and `activity-log`, "Silent stream logged".
@Suite struct SilentStreamTests {
    @Test func streamGoesSilent() async {
        let h = await connectedHarness()
        for _ in 0..<4 {
            await h.clock.advance(by: .seconds(5), step: .seconds(1))
            h.transport.sendPing()
            await settle()
        }
        let lastByte = h.clock.now()
        let before = h.messages.count
        h.transport.clearRequests()
        while !h.messages.contains("stream-silent \(address)") && h.clock.now() - lastByte < .seconds(20) {
            await h.clock.advance(by: .milliseconds(250))
        }
        let silentAfter = h.clock.now() - lastByte
        #expect(silentAfter >= .seconds(15) && silentAfter <= .seconds(16), "\(silentAfter)")
        #expect(h.transport.openStreamCount == 0)
        let after = Array(h.messages.dropFirst(before))
        #expect(after.first == "stream-silent \(address)")
        #expect(after.filter { $0 == "stream-silent \(address)" }.count == 1)
        #expect(after.firstIndex(of: "stream-silent \(address)")! < after.firstIndex { $0.hasPrefix("state") }!)
        await h.clock.advance(by: .seconds(2), step: .milliseconds(100))
        #expect(await h.connected())
        #expect(h.transport.paths == [streamPath, overviewTarget])
        #expect(h.messages.dropFirst(before).filter { $0.hasPrefix("reread") } == ["reread connect"])
        await h.stop()
    }

    @Test func quietStreamWithPings() async {
        let h = await connectedHarness()
        for _ in 0..<12 {
            await h.clock.advance(by: .seconds(5), step: .seconds(1))
            h.transport.sendPing()
            await settle()
        }
        #expect(!h.messages.contains { $0.hasPrefix("stream-silent") })
        #expect(h.transport.requests.filter { $0.path == streamPath }.count == 1)
        await h.stop()
    }

    /// The Mac slept: the clock jumps far past the check's own interval. That is left to the wake, not taken for
    /// silence; silence is counted again from the jump.
    @Test func aClockJumpIsNotSilence() async {
        let h = await connectedHarness()
        h.transport.sendPing()
        await settle()
        await h.clock.jump(by: .seconds(120))
        await settle()
        #expect(!h.messages.contains { $0.hasPrefix("stream-silent") })
        #expect(h.transport.requests.filter { $0.path == streamPath }.count == 1)
        // Without a wake, a stream that stays silent is still judged, 15 to 16 seconds after the jump.
        let jumped = h.clock.now()
        while !h.messages.contains("stream-silent \(address)") && h.clock.now() - jumped < .seconds(20) {
            await h.clock.advance(by: .milliseconds(250))
        }
        let after = h.clock.now() - jumped
        #expect(after >= .seconds(15) && after <= .seconds(16), "\(after)")
        await h.stop()
    }

    @Test func busyStreamWithoutPings() async {
        let h = await connectedHarness()
        for _ in 0..<6 {
            await h.clock.advance(by: .seconds(5), step: .seconds(1))
            h.transport.sendEvent()
            await settle()
        }
        await h.clock.advance(by: .seconds(60), step: .seconds(1))
        #expect(!h.messages.contains { $0.hasPrefix("stream-silent") })
        #expect(h.transport.requests.filter { $0.path == streamPath }.count == 1)
        await h.stop()
    }

    /// Any byte counts: comments keep a stream that has carried a ping alive.
    @Test func anyByteCounts() async {
        let h = await connectedHarness()
        h.transport.sendPing()
        await settle()
        for _ in 0..<5 {
            await h.clock.advance(by: .seconds(10), step: .seconds(1))
            h.transport.send(": keep\n")
            await settle()
        }
        #expect(!h.messages.contains { $0.hasPrefix("stream-silent") })
        await h.stop()
    }

    @Test func silenceWhileConnecting() async {
        let h = await connectedHarness([card("task-0001", .approve)])
        h.transport.sendPing()
        await settle()
        h.transport.overrideStream(.hold)
        h.transport.override(overviewTarget, .hold)
        let before = h.messages.count
        while !h.messages.contains("stream-silent \(address)") {
            await h.clock.advance(by: .milliseconds(250))
        }
        let silent = h.clock.now()
        while h.last?.phase != .notConnected(.unreachable) && h.clock.now() - silent < .seconds(13) {
            await h.clock.advance(by: .milliseconds(250))
        }
        let elapsed = h.clock.now() - silent
        #expect(elapsed >= .seconds(10) && elapsed <= .seconds(12), "\(elapsed)")
        let after = Array(h.messages.dropFirst(before))
        #expect(
            Array(after.prefix(2)) == ["stream-silent \(address)", "state connecting \(address)"], "\(after)")
        #expect(after.contains("state not-connected \(address) unreachable"))
        #expect(h.last?.dock == DockState(badge: nil, iconConnected: false))
        await h.stop()
    }
}
