import Foundation
import Testing

@testable import KabanCore

/// A request for the board list or a board's card list, which the app no longer sends.
private func isBoardRequest(_ path: String) -> Bool {
    path.hasPrefix("/api/v1/boards")
}

@Suite struct SupervisorAttemptTests {
    /// Spec `waiting-cards`, "Every board is read".
    @Test func streamFirstThenOneOverviewRead() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha"), ("beta", "Beta"), ("gamma", "Gamma")])
        for board in ["alpha", "beta", "gamma"] {
            h.transport.setCards(board, Lane.all.enumerated().map { card("task-\(board)\($0.offset)", $0.element) })
        }
        await h.start()
        #expect(await h.connected())
        #expect(h.transport.paths == [streamPath, overviewTarget])
        #expect(!h.transport.paths.contains(where: isBoardRequest))
        #expect(h.count() == 9)
        #expect(h.messages.contains("state connected http://127.0.0.1:4100"))
        #expect(h.messages.filter { $0.hasPrefix("reread") } == ["reread connect"])
        #expect(h.last?.statusLine == "Connected to http://127.0.0.1:4100 · 9 waiting")
        await h.stop()
    }

    @Test func readsWaitForTheStreamHeaders() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        h.transport.holdStreamHeaders(.seconds(2))
        await h.start()
        await h.clock.advance(by: .milliseconds(1900))
        #expect(h.transport.paths == [streamPath])
        await h.clock.advance(by: .milliseconds(100))
        #expect(await h.connected())
        let overview = h.transport.requests.first { $0.path == overviewTarget }
        #expect(overview?.at == .seconds(2))
        await h.stop()
    }

    /// Spec `server-connection`, "A move during the first read is counted": the first answer was made before the
    /// move, so the event calls for a second read, which counts it.
    @Test func moveDuringTheFirstReadIsCounted() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        h.transport.setCards("alpha", [card("task-0001", .inbox)])
        h.transport.sendEvent()
        h.transport.delayRead(overviewTarget, .seconds(2))
        await h.start()
        await eventually { h.transport.paths.contains(overviewTarget) }
        h.transport.moveWithEvent("alpha", "task-0001", to: .approve)
        await settle()
        await h.clock.advance(by: .seconds(2))
        #expect(await h.connected())
        #expect(h.count() == 0)
        await h.clock.advance(by: .seconds(2))
        #expect(await eventually { h.count() == 1 })
        #expect(h.transport.overviewRequests.count == 2)
        #expect(h.transport.overviewRequests[1].at == .seconds(2))
        await h.stop()
    }

    @Test func failedReadLosesTheConnection() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha"), ("beta", "Beta")])
        h.transport.override(overviewTarget, .json(400, "{}"))
        await h.start()
        await settle()
        #expect(h.last?.phase == .notConnected(.notKaban))
        #expect(!h.messages.contains { $0.hasPrefix("state connected") })
        await eventually { h.transport.openStreamCount == 0 || h.clock.sleeperCount > 0 }
        await h.stop()
    }

    /// Spec `waiting-cards`, "Count across boards and lanes".
    @Test func countAcrossBoardsAndWorkflows() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        h.transport.setBoard("docs", "Document review", gates: FakeTransport.documentReviewGates)
        h.transport.setCards(
            "alpha",
            [
                card("task-0001", .inbox), card("task-0002", .approve), card("task-0003", .verify),
                card("task-0004", .archive),
            ])
        h.transport.setCards(
            "docs",
            [card("doc-0001", .awaitingDecision), card("doc-0002", .openForComment), card("doc-0003", .drafted)])
        await h.start()
        #expect(await h.connected())
        #expect(h.count() == 3)
        #expect(h.messages.filter { $0.hasPrefix("count") }.last == "count 3")
        #expect(h.last?.dock == DockState(badge: 3, iconConnected: true))
        #expect(h.last?.waiting.map(\.laneName) == ["Approve", "Verify", "Awaiting decision"])
        await h.stop()
    }

    /// Spec `waiting-cards`, "The server's answer decides, not the lane name".
    @Test func theAnswerDecidesNotTheLaneName() async {
        let h = Harness()
        h.transport.setBoard("alpha", "Alpha", gates: ["inbox": "Inbox"])
        h.transport.setCards("alpha", [card("task-0001", .inbox), card("task-0002", .approve)])
        await h.start()
        #expect(await h.connected())
        #expect(h.count() == 1)
        #expect(h.last?.waiting.map(\.ref.card) == ["task-0001"])
        await h.stop()
    }

    @Test func followsMovesAndIgnoresNoise() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        h.transport.setCards("alpha", [card("task-0001", .implement)])
        await h.start()
        #expect(await h.connected())
        let states = h.messages.filter { $0.hasPrefix("state") }.count
        h.transport.send(": comment\n\nevent: card.created\ndata: {}\n\nevent: card.moved\ndata: not json\n\n")
        h.transport.moveWithEvent("alpha", "task-0001", to: .verify)
        #expect(await eventually { h.count() == 1 })
        #expect(h.messages.filter { $0.hasPrefix("state") }.count == states)
        h.transport.moveWithEvent("alpha", "task-0001", to: .needsInput)
        await settle()
        h.transport.moveWithEvent("alpha", "task-0001", to: .implement)
        #expect(await eventually { h.count() == 0 })
        #expect(h.messages.filter { $0.hasPrefix("count") } == ["count 1", "count 0"])
        await h.stop()
    }

    /// Spec `waiting-cards`, "Board name from the entry": a board the app never heard of needs one overview read
    /// and nothing else.
    @Test func newBoardNeedsOneOverviewRead() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        await h.start()
        #expect(await h.connected())
        h.transport.clearRequests()
        h.transport.setBoard("delta", "Delta work")
        h.transport.moveWithEvent("delta", "task-0006", to: .approve)
        #expect(await eventually { h.count() == 1 })
        #expect(h.transport.paths == [overviewTarget])
        #expect(h.last?.waiting.first?.boardName == "Delta work")
        #expect(h.messages.filter { $0.hasPrefix("reread") } == ["reread connect", "reread event"])
        await h.stop()
    }

    /// Spec `waiting-cards`, "Entering a gate": after the event exactly one overview request and nothing else.
    @Test func enteringAGateIsOneRead() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        h.transport.setCards("alpha", [card("task-0001", .implement)])
        await h.start()
        #expect(await h.connected())
        h.transport.clearRequests()
        h.transport.moveWithEvent("alpha", "task-0001", to: .verify)
        #expect(await eventually { h.count() == 1 })
        await settle()
        #expect(h.transport.paths == [overviewTarget])
        await h.stop()
    }

    /// Spec `waiting-cards`, "An edit shows in the menu".
    @Test func anEditShowsInTheList() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        h.transport.setCards("alpha", [card("task-0004", .approve)])
        h.transport.setTitle("alpha", "task-0004", "Old title")
        await h.start()
        #expect(await h.connected())
        h.transport.setTitle("alpha", "task-0004", "New title")
        h.transport.sendEvent(type: "card.updated")
        #expect(await eventually { h.last?.waiting.first.map(Texts.cardLine) == "task-0004  New title" })
        await h.stop()
    }

    @Test func emptyServer() async {
        let h = Harness()
        await h.start()
        #expect(await h.connected())
        #expect(h.last?.statusLine == "Connected to http://127.0.0.1:4100 · 0 waiting")
        #expect(h.last?.dock == DockState(badge: nil, iconConnected: true))
        await h.stop()
    }

    @Test func notKabanAndRefused() async {
        let h = Harness()
        h.transport.override(overviewTarget, .body(200, "text/html", "<html></html>"))
        await h.start()
        #expect(await eventually { h.last?.phase == .notConnected(.notKaban) })
        #expect(h.last?.statusLine == "Not connected: http://127.0.0.1:4100 is not a Kaban server")
        #expect(h.last?.iconConnected == false)
        await h.stop()

        let r = Harness()
        r.transport.overrideStream(.json(421, "{\"error\":\"x\"}"))
        await r.start()
        #expect(await eventually { r.last?.phase == .notConnected(.refused) })
        #expect(r.last?.statusLine == "Not connected: the server at http://127.0.0.1:4100 refused this address")
        await r.stop()
    }

    @Test func wrongStreamContentTypeIsNotKaban() async {
        let h = Harness()
        h.transport.overrideStream(.body(200, "text/html", "<html></html>"))
        await h.start()
        #expect(await eventually { h.last?.phase == .notConnected(.notKaban) })
        #expect(!h.transport.paths.contains(overviewTarget))
        await h.stop()
    }
}

@Suite struct SupervisorTimingTests {
    @Test func growingDelays() async {
        let h = Harness()
        h.transport.overrideStream(.json(503, "{}"))
        await h.start()
        await h.clock.advance(by: .seconds(50), step: .milliseconds(500))
        // A 5xx answer counts as a failed connection.
        #expect(h.last?.phase == .notConnected(.unreachable))
        let times = h.transport.requests.filter { $0.path == streamPath }.map(\.at.seconds)
        let gaps = zip(times.dropFirst(), times).map { $0 - $1 }
        #expect(Array(gaps.prefix(7)) == [1, 2, 4, 8, 10, 10, 10])
        #expect(h.transport.paths.allSatisfy { $0 == streamPath })
        await h.stop()
    }

    @Test func notConnectedTenSecondsAfterLaunch() async {
        let h = Harness()
        h.transport.overrideStream(.fail)
        await h.start()
        await h.clock.advance(by: .milliseconds(9500), step: .milliseconds(500))
        #expect(h.last?.phase == .connecting)
        #expect(h.last?.statusLine == "Connecting to http://127.0.0.1:4100…")
        await h.clock.advance(by: .milliseconds(500))
        #expect(h.last?.phase == .notConnected(.unreachable))
        #expect(h.last?.statusLine == "Not connected: can't reach http://127.0.0.1:4100")
        #expect(h.last?.dock == DockState(badge: nil, iconConnected: false))
        await h.clock.advance(by: .seconds(30), step: .seconds(1))
        #expect(
            h.messages.filter { $0.hasPrefix("state") } == [
                "state connecting http://127.0.0.1:4100", "state not-connected http://127.0.0.1:4100 unreachable",
            ])
        await h.stop()
    }

    @Test func lostAndFound() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        h.transport.setCards("alpha", [card("task-0001", .verify), card("task-0002", .approve)])
        await h.start()
        #expect(await h.connected())
        let before = h.messages.count
        h.transport.overrideStream(.fail)
        h.transport.closeStreams()
        #expect(await eventually { h.last?.phase == .connecting })
        #expect(h.last?.dock == DockState(badge: 2, iconConnected: true))
        // The outage timer registers its sleep just after the state changes; the spec allows 10 to 12 seconds.
        await settle()
        await h.clock.advance(by: .milliseconds(10_500), step: .milliseconds(500))
        #expect(h.last?.phase == .notConnected(.unreachable))
        #expect(h.last?.dock == DockState(badge: nil, iconConnected: false))
        await h.clock.advance(by: .seconds(4), step: .milliseconds(500))
        h.transport.overrideStream(nil)
        await h.clock.advance(by: .seconds(12), step: .milliseconds(500))
        #expect(h.last?.phase == .connected)
        #expect(h.last?.dock == DockState(badge: 2, iconConnected: true))
        let states = h.messages.dropFirst(before).filter { $0.hasPrefix("state") }
        #expect(
            Array(states) == [
                "state connecting http://127.0.0.1:4100", "state not-connected http://127.0.0.1:4100 unreachable",
                "state connected http://127.0.0.1:4100",
            ])
        await h.stop()
    }

    @Test func shortRestartKeepsBadgeAndIcon() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        h.transport.setCards("alpha", [card("task-0001", .verify), card("task-0002", .approve)])
        await h.start()
        #expect(await h.connected())
        h.transport.overrideStream(.fail)
        h.transport.closeStreams()
        await h.clock.advance(by: .seconds(4), step: .milliseconds(500))
        h.transport.overrideStream(nil)
        await h.clock.advance(by: .seconds(4), step: .milliseconds(500))
        #expect(h.last?.phase == .connected)
        #expect(!h.messages.contains { $0.hasPrefix("state not-connected") })
        await h.stop()
    }

    @Test func readWithoutAnAnswer() async {
        let h = Harness()
        h.transport.override(overviewTarget, .hold)
        await h.start()
        let start = h.clock.now()
        await h.clock.advance(by: .milliseconds(9500), step: .milliseconds(500))
        #expect(h.transport.paths == [streamPath, overviewTarget])
        await h.clock.advance(by: .milliseconds(2500), step: .milliseconds(500))
        let states = h.messages.filter { $0.hasPrefix("state") }
        #expect(
            states == [
                "state connecting http://127.0.0.1:4100", "state not-connected http://127.0.0.1:4100 unreachable",
            ])
        let streams = h.transport.requests.filter { $0.path == streamPath }.map { ($0.at - start).seconds }
        #expect(streams.count == 2 && streams[1] >= 10 && streams[1] <= 12)
        await h.stop()
    }

    @Test func tryAgainAttemptsAtOnce() async {
        let h = Harness()
        h.transport.overrideStream(.fail)
        await h.start()
        await h.clock.advance(by: .seconds(20), step: .milliseconds(500))
        let streams = h.transport.requests.filter { $0.path == streamPath }.count
        h.transport.overrideStream(nil)
        await h.supervisor.tryAgain()
        #expect(await h.connected())
        #expect(h.transport.requests.filter { $0.path == streamPath }.count == streams + 1)
        await h.stop()
    }

    @Test func wakeReconnectsAtOnce() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        await h.start()
        #expect(await h.connected())
        h.transport.clearRequests()
        let before = h.messages.count
        await h.supervisor.wake()
        #expect(await eventually { h.transport.paths.contains(overviewTarget) })
        #expect(await h.connected())
        #expect(h.transport.paths.first == streamPath)
        let after = Array(h.messages.dropFirst(before))
        #expect(after.contains("reread connect"))
        #expect(after.last { $0.hasPrefix("state") } == "state connected http://127.0.0.1:4100")
        await h.stop()
    }

    /// Spec `waiting-cards`, "Lost event corrected": 60 seconds after the last answered read.
    @Test func periodicReread() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        h.transport.setCards("alpha", [card("task-0001", .inbox)])
        await h.start()
        #expect(await h.connected())
        h.transport.move("alpha", "task-0001", to: .approve)
        await h.clock.advance(by: .seconds(59), step: .seconds(1))
        #expect(h.count() == 0)
        #expect(!h.messages.contains("reread periodic"))
        await h.clock.advance(by: .seconds(1))
        #expect(await eventually { h.count() == 1 })
        #expect(h.messages.contains("reread periodic"))
        #expect(h.transport.overviewRequests.map(\.at) == [.zero, .seconds(60)])
        // And again 60 seconds after that one.
        await h.clock.advance(by: .seconds(60), step: .seconds(1))
        #expect(h.transport.overviewRequests.map(\.at) == [.zero, .seconds(60), .seconds(120)])
        await h.stop()
    }

    /// Spec `waiting-cards`, "Reads for events restart the interval".
    @Test func readsForEventsRestartTheInterval() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        await h.start()
        #expect(await h.connected())
        for _ in 0..<6 {
            await h.clock.advance(by: .seconds(30), step: .seconds(1))
            h.transport.sendEvent(type: "card.updated")
            await settle()
        }
        #expect(h.transport.overviewRequests.count == 7)
        #expect(!h.messages.contains("reread periodic"))
        await h.stop()
    }

    /// Spec `activity-log`, "Reread reasons".
    @Test func rereadReasonsInOrder() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        await h.start()
        #expect(await h.connected())
        h.transport.sendEvent()
        #expect(await eventually { h.transport.overviewRequests.count == 2 })
        await h.clock.advance(by: .seconds(65), step: .seconds(1))
        #expect(h.messages.filter { $0.hasPrefix("reread") } == ["reread connect", "reread event", "reread periodic"])
        await h.stop()
    }

    @Test func movesDuringAnOutage() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        h.transport.setCards(
            "alpha",
            [
                card("task-0001", .verify), card("task-0002", .approve), card("task-0003", .inbox),
                card("task-0004", .implement),
            ])
        await h.start()
        #expect(await h.connected())
        h.transport.overrideStream(.fail)
        h.transport.closeStreams()
        h.transport.move("alpha", "task-0001", to: .archive)
        h.transport.move("alpha", "task-0003", to: .verify)
        h.transport.move("alpha", "task-0004", to: .verify)
        await h.clock.advance(by: .seconds(5), step: .milliseconds(500))
        h.transport.overrideStream(nil)
        await h.clock.advance(by: .seconds(4), step: .milliseconds(500))
        #expect(await h.connected())
        #expect(h.count() == 3)
        await h.stop()
    }
}

@Suite struct SupervisorRecoveryTests {
    private func notConnectedHarness() async -> Harness {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        h.transport.overrideStream(.fail)
        await h.start()
        await h.clock.advance(by: .seconds(11), step: .milliseconds(500))
        return h
    }

    /// Spec `server-connection`, "Overview read fails after the stream opens".
    @Test func overviewFailingAfterTheStreamOpensReturnsToNotConnected() async {
        let h = await notConnectedHarness()
        #expect(h.last?.phase == .notConnected(.unreachable))
        let before = h.messages.count
        h.transport.overrideStream(nil)
        h.transport.override(overviewTarget, .body(200, "text/html", "<html></html>"))
        await h.clock.advance(by: .seconds(120), step: .milliseconds(500))
        #expect(h.last?.phase == .notConnected(.notKaban))
        #expect(h.transport.overviewRequests.count > 5)
        let states = h.messages.dropFirst(before).filter { $0.hasPrefix("state") }
        #expect(Array(states) == ["state not-connected http://127.0.0.1:4100 not-kaban"])
        await h.stop()
    }

    /// Spec `server-connection`, "Stream opens and closes at once": every overview answer held 2 seconds.
    @Test func streamClosingAtOnceReturnsToNotConnected() async {
        let h = await notConnectedHarness()
        h.transport.overrideStream(.body(200, "text/event-stream", ""))
        h.transport.delayRead(overviewTarget, .seconds(2))
        let before = h.messages.count
        await h.clock.advance(by: .seconds(120), step: .milliseconds(500))
        #expect(h.last?.phase == .notConnected(.unreachable))
        #expect(!h.messages.dropFirst(before).contains { $0.hasPrefix("state") })
        #expect(h.transport.requests.filter { $0.path == streamPath }.count > 10)
        await h.stop()
    }

    @Test func neverConnectingWithoutATimeout() async {
        // Whatever happens after the stream opens from the not-connected state, the app is back in it within the
        // deadline: here the overview never answers.
        let h = await notConnectedHarness()
        h.transport.overrideStream(nil)
        h.transport.override(overviewTarget, .hold)
        await h.supervisor.tryAgain()
        await settle()
        await h.clock.advance(by: .seconds(1), step: .milliseconds(500))
        #expect(h.last?.phase == .notConnected(.unreachable))
        await h.clock.advance(by: .seconds(11), step: .milliseconds(500))
        #expect(h.last?.phase == .notConnected(.unreachable))
        #expect(h.messages.filter { $0.hasPrefix("state connecting") }.count == 1)
        await h.stop()
    }

    @Test func wakeWhileNotConnected() async {
        let h = await notConnectedHarness()
        h.transport.overrideStream(nil)
        h.transport.override(overviewTarget, .body(200, "text/html", "<html></html>"))
        await h.clock.advance(by: .seconds(15), step: .milliseconds(500))
        #expect(h.last?.phase == .notConnected(.notKaban))
        let streams = h.transport.requests.filter { $0.path == streamPath }.count
        let before = h.messages.count
        await h.supervisor.wake()
        #expect(await eventually { h.transport.requests.filter { $0.path == streamPath }.count == streams + 1 })
        await h.clock.advance(by: .seconds(60), step: .milliseconds(500))
        #expect(h.last?.phase == .notConnected(.notKaban))
        #expect(!h.messages.dropFirst(before).contains { $0.hasPrefix("state") })
        h.transport.override(overviewTarget, nil)
        await h.clock.advance(by: .seconds(11), step: .milliseconds(500))
        #expect(h.last?.phase == .connected)
        await h.stop()
    }

    @Test func somethingElseOnThePortIsNotKaban() async {
        let h = Harness()
        h.transport.overrideStream(.json(404, "{}"))
        await h.start()
        #expect(await eventually { h.last?.phase == .notConnected(.notKaban) })
        #expect(h.last?.statusLine == "Not connected: http://127.0.0.1:4100 is not a Kaban server")
        await h.stop()
    }
}

/// A 5xx answer is treated exactly like a failed connection (owner's decision, 2026-11-28).
@Suite struct ServerErrorTests {
    @Test(arguments: [overviewTarget, streamPath])
    func whileConnectedTheCountAndIconStayForTheGrace(path: String) async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        h.transport.setCards("alpha", [card("task-0001", .verify), card("task-0002", .approve)])
        await h.start()
        #expect(await h.connected())
        let before = h.messages.count
        if path == streamPath {
            h.transport.overrideStream(.json(503, "{}"))
        } else {
            h.transport.override(path, .json(503, "{}"))
        }
        h.transport.closeStreams()
        #expect(await eventually { h.last?.phase == .connecting })
        await settle()
        await h.clock.advance(by: .milliseconds(9_500), step: .milliseconds(500))
        #expect(h.last?.phase == .connecting)
        #expect(h.last?.dock == DockState(badge: 2, iconConnected: true))
        await h.clock.advance(by: .seconds(1), step: .milliseconds(500))
        #expect(h.last?.phase == .notConnected(.unreachable))
        #expect(h.last?.statusLine == "Not connected: can't reach http://127.0.0.1:4100")
        #expect(h.last?.dock == DockState(badge: nil, iconConnected: false))
        // Retries go on, and the reason stays the same.
        let attempts = h.transport.requests.filter { $0.path == streamPath }.count
        await h.clock.advance(by: .seconds(30), step: .milliseconds(500))
        #expect(h.transport.requests.filter { $0.path == streamPath }.count >= attempts + 2)
        let states = h.messages.dropFirst(before).filter { $0.hasPrefix("state") }
        #expect(
            Array(states) == [
                "state connecting http://127.0.0.1:4100", "state not-connected http://127.0.0.1:4100 unreachable",
            ])
        await h.stop()
    }

    /// Spec `server-connection` "Short server error keeps the count" and `dock-badge` "Server errors are not
    /// "not Kaban"": 4 seconds of 500s change neither the count nor the icon.
    @Test func shortServerErrorKeepsTheCountAndIcon() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        h.transport.setCards("alpha", [card("task-0001", .verify), card("task-0002", .approve)])
        await h.start()
        #expect(await h.connected())
        h.transport.override(overviewTarget, .json(500, "{}"))
        h.transport.overrideStream(.json(500, "{}"))
        h.transport.closeStreams()
        #expect(await eventually { h.last?.phase == .connecting })
        var docks: [DockState] = []
        for _ in 0..<8 {
            await h.clock.advance(by: .milliseconds(500))
            if let dock = h.last?.dock { docks.append(dock) }
        }
        h.transport.override(overviewTarget, nil)
        h.transport.overrideStream(nil)
        for _ in 0..<22 {
            await h.clock.advance(by: .milliseconds(500))
            if let dock = h.last?.dock { docks.append(dock) }
        }
        #expect(h.last?.phase == .connected)
        #expect(docks.allSatisfy { $0 == DockState(badge: 2, iconConnected: true) })
        #expect(!h.messages.contains { $0.hasPrefix("state not-connected") })
        await h.stop()
    }

    /// Spec `server-connection` "Server error from the stream only".
    @Test func serverErrorFromTheStreamOnlyIsUnreachable() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        h.transport.overrideStream(.fail)
        await h.start()
        await h.clock.advance(by: .seconds(11), step: .milliseconds(500))
        h.transport.overrideStream(.json(502, "{}"))
        await h.clock.advance(by: .seconds(30), step: .milliseconds(500))
        #expect(h.last?.statusLine == "Not connected: can't reach http://127.0.0.1:4100")
        #expect(!h.messages.contains { $0.contains("not-kaban") })
        await h.stop()
    }

    /// Spec `board-window` "Server error at the page check": the cannot-reach explanation, not "not Kaban".
    @Test func serverErrorAtThePageCheckExplainsUnreachable() async {
        let transport = FakeTransport(clock: ManualClock())
        transport.override("/", .body(503, "text/html", "<h1>busy</h1>"))
        let client = KabanClient(address: .standard, transport: transport, clock: ManualClock())
        let check = await client.checkWebApp()
        let explanation = ExplanationChooser.choose(check: check, phase: .connected)
        #expect(explanation == .unreachable)
        #expect(
            Texts.explanation(.unreachable, address: .standard)
                == "Can't reach the Kaban server at http://127.0.0.1:4100.")
        #expect(ActivityEntry.explain(.unreachable).message == "explain unreachable")
    }

    @Test func atLaunchAServerErrorIsNotConnectedOnlyAfterTenSeconds() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        h.transport.override(overviewTarget, .json(500, "{}"))
        await h.start()
        await h.clock.advance(by: .milliseconds(9_500), step: .milliseconds(500))
        #expect(h.last?.phase == .connecting)
        await h.clock.advance(by: .milliseconds(500))
        #expect(h.last?.phase == .notConnected(.unreachable))
        #expect(!h.messages.contains { $0.contains("not-kaban") })
        await h.stop()
    }

    @Test func whileNotConnectedAServerErrorKeepsTheReason() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        h.transport.overrideStream(.fail)
        await h.start()
        await h.clock.advance(by: .seconds(11), step: .milliseconds(500))
        #expect(h.last?.phase == .notConnected(.unreachable))
        let before = h.messages.count
        h.transport.overrideStream(nil)
        h.transport.override(overviewTarget, .json(503, "{}"))
        await h.clock.advance(by: .seconds(60), step: .milliseconds(500))
        #expect(h.last?.phase == .notConnected(.unreachable))
        #expect(h.transport.overviewRequests.count >= 5)
        #expect(!h.messages.dropFirst(before).contains { $0.hasPrefix("state") })
        await h.stop()
    }
}

@Suite struct SupervisorReadTests {
    /// Spec `waiting-cards`, "Board no longer listed", and `question-banners`, "Card no longer listed".
    @Test func boardThatDisappearsIsNoLongerCounted() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha"), ("beta", "Beta")])
        h.transport.setCards("alpha", [card("task-0001", .verify)])
        h.transport.setCards("beta", [card("task-0002", .approve), card("task-0003", .implement)])
        await h.start()
        #expect(await h.connected())
        h.transport.moveWithEvent("beta", "task-0003", to: .needsInput)
        #expect(await eventually { h.count() == 3 })
        #expect(await h.advance { h.banners.count == 1 })
        h.transport.removeBoard("beta")
        h.transport.closeStreams()
        await h.clock.advance(by: .seconds(2), step: .milliseconds(500))
        #expect(await eventually { h.count() == 1 })
        #expect(h.last?.waiting.map(\.ref.board) == ["alpha"])
        #expect(h.messages.filter { $0.hasPrefix("count") }.last == "count 1")
        #expect(await eventually { h.banners.contains(.withdraw(CardRef(board: "beta", card: "task-0003"))) })
        await h.stop()
    }

    /// Spec `waiting-cards`, "Server data replaced with lower revisions".
    @Test func serverDataReplaced() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        h.transport.setCards("alpha", [card("task-0001", .verify)])
        h.transport.sendEvent()
        await h.start()
        #expect(await h.connected())
        #expect(h.count() == 1)
        h.transport.replaceData()
        h.transport.closeStreams()
        await h.clock.advance(by: .seconds(2), step: .milliseconds(500))
        #expect(await eventually { h.count() == 0 && h.last?.phase == .connected })
        await h.stop()
    }

    /// Spec `waiting-cards`, "A failed read changes nothing".
    @Test func aFailedReadChangesNothing() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        h.transport.setCards("alpha", [card("task-0001", .verify), card("task-0002", .approve)])
        await h.start()
        #expect(await h.connected())
        h.transport.override(overviewTarget, .json(503, "{}"))
        h.transport.moveWithEvent("alpha", "task-0001", to: .implement)
        #expect(await eventually { h.last?.phase == .connecting })
        #expect(h.count() == 2)
        await h.clock.advance(by: .seconds(5), step: .milliseconds(500))
        #expect(h.messages.filter { $0.hasPrefix("count") } == ["count 2"])
        h.transport.override(overviewTarget, nil)
        await h.clock.advance(by: .seconds(10), step: .milliseconds(500))
        #expect(await eventually { h.count() == 1 })
        await h.stop()
    }

    /// Spec `question-banners`, "Question during the first read".
    @Test func questionDuringTheFirstReadGetsABanner() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        h.transport.setCards("alpha", [card("task-0004", .implement), card("task-0002", .needsInput)])
        h.transport.sendEvent()
        h.transport.delayRead(overviewTarget, .seconds(2))
        await h.start()
        await eventually { h.transport.paths.contains(overviewTarget) }
        h.transport.moveWithEvent("alpha", "task-0004", to: .needsInput)
        await settle()
        await h.clock.advance(by: .seconds(5), step: .milliseconds(500))
        #expect(await h.connected())
        #expect(await eventually { h.banners.count == 1 })
        guard case .post(let posted)? = h.banners.first else {
            Issue.record("no post")
            return
        }
        #expect(posted.ref.card == "task-0004")
        await h.stop()
    }

    /// Spec `question-banners`, "Question the first read already reflects": the first answer lists the card
    /// asking, with the move's id as `last_event`, so the move's event, delivered after it, calls for no read.
    @Test func questionTheFirstReadReflectsGetsNone() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        h.transport.setCards("alpha", [card("task-0004", .implement)])
        h.transport.move("alpha", "task-0004", to: .needsInput)
        let moved = h.transport.nextEventID()
        await h.start()
        #expect(await h.connected())
        h.transport.send("id: \(moved)\nevent: card.moved\ndata: {}\n\n")
        await settle()
        await h.clock.advance(by: .seconds(5), step: .milliseconds(500))
        #expect(h.transport.overviewRequests.count == 1)
        #expect(h.banners.isEmpty)
        await h.stop()
    }
}

/// Drives every failure point of an attempt from each state and checks the rule of design decision 9: the app is
/// `connecting` only within the 10 seconds after a launch or a loss while connected, never longer.
@Suite struct NoStuckConnectingTests {
    enum Start: CaseIterable {
        case launch
        case connected
        case notConnected
    }

    enum Failure: CaseIterable {
        case streamRefusesConnection
        case streamErrorStatus
        case streamWrongType
        case streamEndsAtOnce
        case streamHeld
        case overviewError
        case overviewHeld
        case overviewNotKaban
        case overviewFails
        case overviewTooOld
    }

    private func apply(_ failure: Failure, _ transport: FakeTransport) {
        switch failure {
        case .streamRefusesConnection: transport.overrideStream(.fail)
        case .streamErrorStatus: transport.overrideStream(.json(500, "{}"))
        case .streamWrongType: transport.overrideStream(.body(200, "text/plain", "x"))
        case .streamEndsAtOnce: transport.overrideStream(.body(200, "text/event-stream", ""))
        case .streamHeld: transport.overrideStream(.hold)
        case .overviewError: transport.override(overviewTarget, .json(503, "{}"))
        case .overviewHeld: transport.override(overviewTarget, .hold)
        case .overviewNotKaban: transport.override(overviewTarget, .body(200, "text/html", "<html>"))
        case .overviewFails: transport.override(overviewTarget, .fail)
        case .overviewTooOld: transport.override(overviewTarget, .json(404, "{\"error\":\"not found\"}"))
        }
    }

    @Test(arguments: Start.allCases, Failure.allCases)
    func neverStuck(start: Start, failure: Failure) async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        switch start {
        case .launch:
            apply(failure, h.transport)
            await h.start()
        case .connected:
            await h.start()
            _ = await h.connected()
            apply(failure, h.transport)
            h.transport.closeStreams()
        case .notConnected:
            h.transport.overrideStream(.fail)
            await h.start()
            await h.clock.advance(by: .seconds(11), step: .milliseconds(500))
            h.transport.overrideStream(nil)
            apply(failure, h.transport)
            await h.supervisor.tryAgain()
        }
        let connectedBefore = h.messages.filter { $0.hasPrefix("state connected") }.count
        await settle()
        let begin = h.clock.now()
        var connectingSince: Duration?
        var longest: Duration = .zero
        var everConnecting = false
        for _ in 0..<160 {
            await h.clock.advance(by: .milliseconds(500))
            if h.last?.phase == .connecting {
                everConnecting = true
                let since = connectingSince ?? h.clock.now()
                connectingSince = since
                longest = max(longest, h.clock.now() - since)
            } else {
                connectingSince = nil
            }
        }
        #expect(longest <= .seconds(10.5), "\(start) \(failure): connecting for \(longest)")
        if failure == .streamEndsAtOnce {
            // An answer that comes once the stream has ended never connects (StreamEndsFirstTests).
            #expect(
                h.messages.filter { $0.hasPrefix("state connected") }.count == connectedBefore,
                "\(start) \(failure) connected")
        }
        #expect(h.last?.phase != .connecting, "\(start) \(failure) ends connecting")
        if start == .notConnected { #expect(!everConnecting, "\(start) \(failure) entered connecting") }
        _ = begin
        await h.stop()
    }
}

@Suite struct StreamLineLimitTests {
    @Test func lineOverTheLimitReconnects() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        await h.start()
        #expect(await h.connected())
        h.transport.clearRequests()
        h.transport.send("data: " + String(repeating: "x", count: SSEParser.lineLimit - 5))
        #expect(await eventually { h.messages.contains("stream-line-too-long http://127.0.0.1:4100") })
        await h.clock.advance(by: .seconds(1))
        #expect(await eventually { h.transport.paths.contains(overviewTarget) })
        #expect(h.transport.paths.first == streamPath)
        await h.stop()
    }

    @Test func lineAtTheLimitIsAccepted() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        h.transport.setCards("alpha", [card("task-0001", .inbox)])
        await h.start()
        #expect(await h.connected())
        h.transport.send(":" + String(repeating: "x", count: SSEParser.lineLimit - 1) + "\n\n")
        h.transport.moveWithEvent("alpha", "task-0001", to: .approve)
        #expect(await eventually { h.count() == 1 })
        #expect(!h.messages.contains { $0.hasPrefix("stream-line-too-long") })
        await h.stop()
    }
}

@Suite struct RetryTimingTests {
    @Test func streamWithoutHeaders() async {
        let h = Harness()
        h.transport.overrideStream(.hold)
        await h.start()
        await h.clock.advance(by: .milliseconds(9_900), step: .milliseconds(100))
        #expect(h.transport.requests.filter { $0.path == streamPath }.count == 1)
        await h.clock.advance(by: .milliseconds(1_200), step: .milliseconds(100))
        let streams = h.transport.requests.filter { $0.path == streamPath }.map(\.at.seconds)
        // Headers deadline at 10 s, then the first retry delay of 1 s, counted from that failure.
        #expect(streams.count == 2)
        #expect(streams.count == 2 && abs(streams[1] - 11) < 0.15)
        await h.stop()
    }

    @Test func tryAgainCancelsAHeldAttempt() async {
        let h = Harness()
        h.transport.overrideStream(.hold)
        await h.start()
        await h.clock.advance(by: .seconds(3), step: .milliseconds(100))
        #expect(h.transport.requests.filter { $0.path == streamPath }.count == 1)
        h.transport.overrideStream(nil)
        await h.supervisor.tryAgain()
        #expect(await eventually { h.transport.requests.filter { $0.path == streamPath }.count == 2 })
        #expect(h.transport.requests.last { $0.path == streamPath }?.at == .seconds(3))
        #expect(await h.connected())
        await h.stop()
    }

    @Test func delayCountsFromTheFailureNotTheAttemptsStart() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        h.transport.overrideStream(.fail)
        await h.start()
        // Failures at 0, 1, 3, 7 and 15 s bring the delay to 10 s.
        await h.clock.advance(by: .seconds(16), step: .milliseconds(100))
        h.transport.overrideStream(nil)
        h.transport.override(overviewTarget, .json(503, "{}"))
        h.transport.delayRead(overviewTarget, .seconds(3))
        await h.clock.advance(by: .seconds(25), step: .milliseconds(100))
        let streams = h.transport.requests.filter { $0.path == streamPath }.map(\.at.seconds)
        let boards = h.transport.overviewRequests.map(\.at.seconds)
        // The attempt at 25 s gets its 503 at 28 s; the next stream request comes 10 s after the 503.
        #expect(streams.contains(25))
        #expect(boards.first == 25)
        #expect(streams.contains { abs($0 - 38) < 0.15 })
        #expect(!streams.contains { $0 > 25 && $0 < 37.9 })
        await h.stop()
    }

    @Test func tryAgainResetsRetryDelay() async {
        let h = Harness()
        h.transport.overrideStream(.fail)
        await h.start()
        // Failures at 0, 1, 3, 7 and 15 s bring the retry delay to the 10-second steady rate.
        await h.clock.advance(by: .seconds(16), step: .milliseconds(100))
        let before = h.transport.requests.filter { $0.path == streamPath }.count
        await h.supervisor.tryAgain()
        await settle()
        #expect(h.transport.requests.filter { $0.path == streamPath }.count == before + 1)
        // With `failures` reset to 0, the next retry waits 1 second instead of 10.
        await h.clock.advance(by: .milliseconds(1_200), step: .milliseconds(100))
        #expect(h.transport.requests.filter { $0.path == streamPath }.count == before + 2)
        await h.stop()
    }
}

@Suite struct SupervisorAddressTests {
    @Test func changingTheAddressForgetsAndReconnects() async throws {
        let clock = ManualClock()
        let a = FakeTransport(clock: clock)
        a.setBoards([("alpha", "Alpha")])
        a.setCards("alpha", [card("task-0001", .needsInput), card("task-0002", .verify)])
        let b = FakeTransport(clock: clock)
        b.setBoards([("beta", "Beta")])
        b.setCards("beta", (1...5).map { card("task-01\($0)", .needsInput) })
        let addressB = try #require(ServerAddress(parsing: "http://localhost:4999"))
        let log = RecordingLogSink()
        let last = Locked<ConnectionSnapshot?>(nil)
        let banners = Locked<[BannerAction]>([])
        let supervisor = ConnectionSupervisor(
            address: .standard, clock: clock, log: log,
            makeClient: { address in
                KabanClient(address: address, transport: address == addressB ? b : a, clock: clock)
            },
            onSnapshot: { snapshot in last.withLock { $0 = snapshot } },
            onBanners: { _, actions in banners.withLock { $0 += actions } })
        await supervisor.start()
        #expect(await eventually { last.withLock { $0?.count } == 2 && last.withLock { $0?.phase } == .connected })
        await supervisor.changeAddress(addressB)
        #expect(await eventually { a.openStreamCount == 0 })
        #expect(await eventually { last.withLock { $0?.count } == 5 && last.withLock { $0?.phase } == .connected })
        #expect(log.messages.contains("state connecting http://localhost:4999"))
        #expect(log.messages.contains("state connected http://localhost:4999"))
        #expect(last.withLock { $0?.statusLine } == "Connected to http://localhost:4999 · 5 waiting")
        await clock.advance(by: .seconds(2))
        #expect(banners.withLock { $0 }.isEmpty)
        await supervisor.stop()
    }

    /// Banner actions name the server they belong to, so the app can drop an old server's queued actions.
    @Test func bannerActionsNameTheirServer() async throws {
        let clock = ManualClock()
        let a = FakeTransport(clock: clock)
        a.setBoards([("alpha", "Alpha")])
        a.setCards("alpha", [card("task-0001", .implement)])
        let b = FakeTransport(clock: clock)
        b.setBoards([("alpha", "Alpha")])
        b.setCards("alpha", [card("task-0002", .implement)])
        let addressB = try #require(ServerAddress(parsing: "http://localhost:4999"))
        let phase = Locked<ConnectionPhase?>(nil)
        let posts = Locked<[String]>([])
        let supervisor = ConnectionSupervisor(
            address: .standard, clock: clock, log: RecordingLogSink(),
            makeClient: { address in
                KabanClient(address: address, transport: address == addressB ? b : a, clock: clock)
            },
            onSnapshot: { snapshot in phase.withLock { $0 = snapshot.phase } },
            onBanners: { address, actions in
                for case .post(let card) in actions { posts.withLock { $0.append("\(address) \(card.ref)") } }
            })
        await supervisor.start()
        #expect(await eventually { phase.withLock { $0 } == .connected })
        a.moveWithEvent("alpha", "task-0001", to: .needsInput)
        await settle()
        await clock.advance(by: .seconds(1))
        #expect(await eventually { posts.withLock { $0 }.count == 1 })
        await supervisor.changeAddress(addressB)
        #expect(await eventually { phase.withLock { $0 } == .connected })
        b.moveWithEvent("alpha", "task-0002", to: .needsInput)
        await settle()
        await clock.advance(by: .seconds(1))
        #expect(await eventually { posts.withLock { $0 }.count == 2 })
        #expect(
            posts.withLock { $0 } == [
                "http://127.0.0.1:4100 alpha/task-0001", "http://localhost:4999 alpha/task-0002",
            ])
        await supervisor.stop()
    }

    /// Spec `question-banners`, "Question pending at the switch": a read of the old address still open at the
    /// change, and answered after it, posts nothing for the old server.
    @Test func readOpenAtTheChangePostsNothing() async throws {
        let clock = ManualClock()
        let a = FakeTransport(clock: clock)
        a.setBoards([("alpha", "Alpha")])
        a.setCards("alpha", [card("task-0042", .implement)])
        let b = FakeTransport(clock: clock)
        b.setBoards([("alpha", "Alpha")])
        let addressB = try #require(ServerAddress(parsing: "http://localhost:4999"))
        let phase = Locked<ConnectionPhase?>(nil)
        let banners = Locked<[BannerAction]>([])
        let supervisor = ConnectionSupervisor(
            address: .standard, clock: clock, log: RecordingLogSink(),
            makeClient: { address in
                KabanClient(address: address, transport: address == addressB ? b : a, clock: clock)
            },
            onSnapshot: { snapshot in phase.withLock { $0 = snapshot.phase } },
            onBanners: { _, actions in banners.withLock { $0 += actions } })
        await supervisor.start()
        #expect(await eventually { phase.withLock { $0 } == .connected })

        // On A: the question's read is held past the address change, even past its cancellation.
        a.gate(overviewTarget)
        a.moveWithEvent("alpha", "task-0042", to: .needsInput)
        #expect(await eventually { a.overviewRequests.count == 2 })
        await clock.advance(by: .seconds(2), step: .milliseconds(100))
        await supervisor.changeAddress(addressB)
        #expect(await eventually { phase.withLock { $0 } == .connected })
        a.openGate()
        await settle()
        await clock.advance(by: .seconds(20), step: .milliseconds(500))
        #expect(banners.withLock { $0 }.isEmpty)
        await supervisor.stop()
    }
}

@Suite struct SupervisorBannerTests {
    private func connectedHarness(_ cards: [(id: String, lane: Lane, revision: Int)]) async -> Harness {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha project")])
        h.transport.setCards("alpha", cards)
        await h.start()
        _ = await h.connected()
        return h
    }

    private func posted(_ h: Harness) -> [String] {
        h.banners.compactMap {
            if case .post(let card) = $0 { return card.ref.description }
            return nil
        }
    }

    @Test func questionGetsABannerAfterTheWindow() async {
        let h = await connectedHarness([card("task-0007", .implement, 3)])
        h.transport.moveWithEvent("alpha", "task-0007", to: .needsInput)
        await settle()
        #expect(h.banners.isEmpty)
        await h.clock.advance(by: .seconds(1))
        #expect(await eventually { h.banners.count == 1 })
        guard case .post(let card)? = h.banners.first else {
            Issue.record("no post")
            return
        }
        #expect(card.ref.description == "alpha/task-0007")
        #expect(card.title == "Title task-0007")
        #expect(card.boardName == "Alpha project")
        await h.stop()
    }

    @Test func questionAtLaunchGetsNone() async {
        let h = await connectedHarness([card("task-0001", .needsInput)])
        await h.clock.advance(by: .seconds(5))
        #expect(h.banners.isEmpty)
        await h.stop()
    }

    @Test func fourAtOnceMakeASummary() async {
        let h = await connectedHarness((1...4).map { card("task-000\($0)", .implement) })
        for index in 1...4 { h.transport.moveWithEvent("alpha", "task-000\(index)", to: .needsInput) }
        await settle()
        await h.clock.advance(by: .seconds(1))
        #expect(await eventually { !h.banners.isEmpty })
        #expect(h.banners.map(\.summaryCount) == [4])
        await h.stop()
    }

    @Test func threeAtOnceMakeThree() async {
        let h = await connectedHarness((1...3).map { card("task-000\($0)", .implement) })
        for index in 1...3 { h.transport.moveWithEvent("alpha", "task-000\(index)", to: .needsInput) }
        await settle()
        await h.clock.advance(by: .seconds(1))
        #expect(await eventually { h.banners.count == 3 })
        #expect(posted(h) == ["alpha/task-0001", "alpha/task-0002", "alpha/task-0003"])
        await h.stop()
    }

    @Test func answeredQuestionIsWithdrawn() async {
        let h = await connectedHarness([card("task-0005", .implement)])
        h.transport.moveWithEvent("alpha", "task-0005", to: .needsInput)
        await settle()
        await h.clock.advance(by: .seconds(1))
        #expect(await eventually { h.banners.count == 1 })
        h.transport.moveWithEvent("alpha", "task-0005", to: .implement)
        #expect(await eventually { h.banners.count == 2 })
        #expect(h.banners.last == .withdraw(CardRef(board: "alpha", card: "task-0005")))
        await h.stop()
    }

    @Test func questionAskedDuringAnOutage() async {
        let h = await connectedHarness([card("task-0009", .implement)])
        h.transport.overrideStream(.fail)
        h.transport.closeStreams()
        h.transport.move("alpha", "task-0009", to: .needsInput)
        await h.clock.advance(by: .seconds(5), step: .milliseconds(500))
        h.transport.overrideStream(nil)
        await h.clock.advance(by: .seconds(4), step: .milliseconds(500))
        await h.clock.advance(by: .seconds(1))
        #expect(await eventually { posted(h) == ["alpha/task-0009"] })
        await h.stop()
    }

    @Test func fourFoundByOneRereadMakeASummary() async {
        let h = await connectedHarness((1...4).map { card("task-000\($0)", .implement) })
        h.transport.overrideStream(.fail)
        h.transport.closeStreams()
        for index in 1...4 { h.transport.move("alpha", "task-000\(index)", to: .needsInput) }
        h.transport.overrideStream(nil)
        await settle()
        await h.clock.advance(by: .seconds(1))
        #expect(await eventually { h.banners.map(\.summaryCount) == [4] })
        await h.stop()
    }

    /// A question held in the one-second batch when the supervisor stops gets no banner, then or later.
    @Test func stoppingWithABatchHeldPostsNothing() async {
        let h = await connectedHarness([card("task-0007", .implement, 3)])
        h.transport.moveWithEvent("alpha", "task-0007", to: .needsInput)
        #expect(await eventually { h.count() == 1 })
        await h.stop()
        await settle()
        await h.clock.advance(by: .seconds(5), step: .milliseconds(250))
        #expect(h.banners.isEmpty)
    }

    /// The old address's held batch is dropped, and the new address's batch fires once, on its own time.
    @Test func newAddressBatchFiresOnceAfterTheChange() async throws {
        let clock = ManualClock()
        let a = FakeTransport(clock: clock)
        a.setBoards([("alpha", "Alpha")])
        a.setCards("alpha", [card("task-0001", .implement)])
        let b = FakeTransport(clock: clock)
        b.setBoards([("alpha", "Alpha")])
        b.setCards("alpha", [card("task-0002", .implement)])
        let addressB = try #require(ServerAddress(parsing: "http://localhost:4999"))
        let phase = Locked<ConnectionPhase?>(nil)
        let posts = Locked<[(String, Duration)]>([])
        let supervisor = ConnectionSupervisor(
            address: .standard, clock: clock, log: RecordingLogSink(),
            makeClient: { address in
                KabanClient(address: address, transport: address == addressB ? b : a, clock: clock)
            },
            onSnapshot: { snapshot in phase.withLock { $0 = snapshot.phase } },
            onBanners: { _, actions in
                for case .post(let card) in actions { posts.withLock { $0.append((card.ref.card, clock.now())) } }
            })
        await supervisor.start()
        #expect(await eventually { phase.withLock { $0 } == .connected })
        a.moveWithEvent("alpha", "task-0001", to: .needsInput)
        await settle()
        await supervisor.changeAddress(addressB)
        #expect(await eventually { phase.withLock { $0 } == .connected })
        let asked = clock.now()
        b.moveWithEvent("alpha", "task-0002", to: .needsInput)
        await settle()
        await clock.advance(by: .seconds(5), step: .milliseconds(100))
        let sent = posts.withLock { $0 }
        #expect(sent.map(\.0) == ["task-0002"])
        if let at = sent.first?.1 { #expect(at - asked >= .seconds(1) && at - asked < .milliseconds(1_200)) }
        await supervisor.stop()
    }

    /// The banner's text comes from the entry: the card's title and the board's name.
    @Test func bannerCarriesTheEntrysTitleAndBoardName() async {
        let h = await connectedHarness([])
        h.transport.setCards("alpha", [card("task-0042", .needsInput, 4)], title: "Pick")
        h.transport.sendEvent()
        #expect(await h.advance { h.banners.count == 1 })
        guard case .post(let card)? = h.banners.first else {
            Issue.record("no post")
            return
        }
        #expect(card.title == "Pick task-0042")
        #expect(card.boardName == "Alpha project")
        #expect(Texts.bannerBody(card) == "task-0042 Pick task-0042")
        await h.stop()
    }

    /// Spec `question-banners`, "Question on a card in Approve" and "Question answered in a gate lane".
    @Test func questionOnAGateCardIsPostedAndWithdrawn() async {
        let h = await connectedHarness([card("task-0004", .approve, 2)])
        h.transport.setQuestions("alpha", "task-0004", ["c1"])
        h.transport.sendEvent(type: "card.commented")
        #expect(await h.advance { posted(h) == ["alpha/task-0004"] })
        h.transport.setQuestions("alpha", "task-0004", [])
        h.transport.sendEvent(type: "card.commented")
        #expect(await eventually { h.banners.last == .withdraw(CardRef(board: "alpha", card: "task-0004")) })
        #expect(h.count() == 1)
        await h.stop()
    }

    /// Spec `question-banners`, "A question on a gate card of another workflow" and "Question in another workflow".
    @Test func questionInAnotherWorkflow() async {
        let h = Harness()
        h.transport.setBoard("docs", "Document review", gates: FakeTransport.documentReviewGates)
        h.transport.setCards("docs", [card("doc-0003", .awaitingDecision), card("doc-0002", .revising)])
        await h.start()
        #expect(await h.connected())
        h.transport.setQuestions("docs", "doc-0003", ["c1"])
        h.transport.sendEvent(type: "card.commented")
        h.transport.move("docs", "doc-0002", to: .awaitingDecision)
        h.transport.setQuestions("docs", "doc-0002", ["c2"])
        h.transport.sendEvent()
        #expect(await h.advance { Set(posted(h)) == ["docs/doc-0003", "docs/doc-0002"] })
        #expect(
            h.banners.compactMap { if case .post(let c) = $0 { c.boardName } else { nil } }.allSatisfy {
                $0 == "Document review"
            })
        await h.stop()
    }

    /// Spec `question-banners`, "A gate card without a question", "Gates get no banner" and "No open questions key".
    @Test func gateCardsWithoutAQuestionGetNone() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha project")])
        h.transport.setBoard("docs", "Document review", gates: FakeTransport.documentReviewGates)
        h.transport.setCards("alpha", [card("task-0008", .implement), card("task-0009", .implement)])
        h.transport.setCards("docs", [card("doc-0003", .revising)])
        await h.start()
        #expect(await h.connected())
        h.transport.moveWithEvent("alpha", "task-0008", to: .approve)
        h.transport.moveWithEvent("alpha", "task-0009", to: .verify)
        h.transport.moveWithEvent("docs", "doc-0003", to: .awaitingDecision)
        #expect(await eventually { h.count() == 3 })
        await h.clock.advance(by: .seconds(3), step: .milliseconds(500))
        #expect(h.banners.isEmpty)
        await h.stop()
    }

    /// Spec `question-banners`, "A question on a card that is not waiting".
    @Test func questionOnACardThatIsNotWaiting() async {
        let h = await connectedHarness([card("task-0011", .implement)])
        h.transport.setQuestions("alpha", "task-0011", ["c1"])
        h.transport.sendEvent(type: "card.commented")
        #expect(await eventually { h.transport.overviewRequests.count == 2 })
        await h.clock.advance(by: .seconds(3), step: .milliseconds(500))
        #expect(h.banners.isEmpty)
        await h.stop()
    }

    /// Spec `question-banners`, "Asked again between two reads": one held answer shows the card at a higher
    /// `lane_revision`.
    @Test func askedAgainBetweenTwoReads() async {
        let h = await connectedHarness([card("task-0007", .implement, 2)])
        h.transport.moveWithEvent("alpha", "task-0007", to: .needsInput)
        #expect(await h.advance { posted(h) == ["alpha/task-0007"] })
        h.transport.delayRead(overviewTarget, .seconds(2))
        h.transport.sendEvent(type: "card.updated")
        #expect(await eventually { h.transport.overviewRequests.count == 3 })
        h.transport.move("alpha", "task-0007", to: .implement)
        h.transport.move("alpha", "task-0007", to: .needsInput)
        h.transport.delayRead(overviewTarget, nil)
        // The held answer was made before the moves; the next one, which their events call for, shows them.
        h.transport.sendEvent()
        h.transport.sendEvent()
        await h.clock.advance(by: .seconds(4), step: .milliseconds(500))
        #expect(
            await eventually {
                h.banners.dropFirst().map { action -> String in
                    switch action {
                    case .withdraw(let ref): "withdraw \(ref)"
                    case .post(let card): "post \(card.ref)"
                    case .summary: "summary"
                    case .keepLeftovers: "keep"
                    }
                } == ["withdraw alpha/task-0007", "post alpha/task-0007"]
            })
        await h.stop()
    }

    /// Spec `question-banners`, "Not listed by a cut answer".
    @Test func cutAnswerWithdrawsNothing() async {
        let h = await connectedHarness([card("task-0007", .implement)])
        h.transport.moveWithEvent("alpha", "task-0007", to: .needsInput)
        #expect(await h.advance { posted(h) == ["alpha/task-0007"] })
        // 520 cards that waited longer: the answer counts 521 and lists 500, without task-0007.
        h.transport.setCards("beta", (1...520).map { card("task-1\(String(format: "%03d", $0))", .approve) })
        h.transport.setCards("alpha", [card("task-0007", .needsInput, 2)])
        h.transport.sendEvent()
        #expect(await eventually { h.count() == 521 })
        #expect(h.last?.waiting.count == 500)
        #expect(!h.last!.waiting.contains { $0.ref.card == "task-0007" })
        await h.clock.advance(by: .seconds(2), step: .milliseconds(500))
        #expect(!h.banners.contains(.withdraw(CardRef(board: "alpha", card: "task-0007"))))
        await h.stop()
    }
}

@Suite struct PresentationTests {
    @Test func dockPresenterLogsOnePerChange() {
        var presenter = DockPresenter()
        #expect(presenter.update(to: DockState(badge: nil, iconConnected: true)).map(\.message) == ["icon connected"])
        #expect(presenter.update(to: DockState(badge: 1, iconConnected: true)).map(\.message) == ["badge 1"])
        #expect(presenter.update(to: DockState(badge: 2, iconConnected: true)).map(\.message) == ["badge 2"])
        #expect(presenter.update(to: DockState(badge: 2, iconConnected: true)).isEmpty)
        #expect(
            presenter.update(to: DockState(badge: nil, iconConnected: false)).map(\.message) == [
                "icon not-connected", "badge none",
            ])
        #expect(presenter.update(to: DockState(badge: nil, iconConnected: false)).isEmpty)
        #expect(
            presenter.update(to: DockState(badge: 4, iconConnected: true)).map(\.message) == [
                "icon connected", "badge 4",
            ])
    }

    @Test func notConnectedFromLaunchLogsIconAndBadge() {
        var presenter = DockPresenter()
        _ = presenter.update(to: DockState(badge: nil, iconConnected: true))
        #expect(
            presenter.update(to: DockState(badge: nil, iconConnected: false)).map(\.message) == [
                "icon not-connected", "badge none",
            ])
        #expect(
            presenter.update(to: DockState(badge: nil, iconConnected: true)).map(\.message) == [
                "icon connected", "badge none",
            ])
    }

    @Test func menuBarLabels() {
        var snapshot = ConnectionSnapshot.initial(address: .standard)
        #expect(snapshot.menuBarAccessibilityLabel == "Kaban, not connected")
        snapshot.phase = .connected
        snapshot.isCurrent = true
        #expect(snapshot.menuBarAccessibilityLabel == "Kaban, nothing waiting")
        #expect(snapshot.menuHeading == "Nothing waiting")
        snapshot.count = 3
        #expect(snapshot.menuBarAccessibilityLabel == "Kaban, 3 waiting")
        #expect(snapshot.menuBarCount == 3)
        snapshot.count = 12
        #expect(snapshot.menuHeading == "12 waiting for you")
        #expect(snapshot.menuConnectionLine == "Connected to http://127.0.0.1:4100")
    }

    /// Spec `app-settings`, "Status line", and `menu-bar-item`, "Menu contents": every reason, in both lines.
    @Test func statusAndMenuLinesForEveryReason() {
        let wording: [(NotConnectedReason, String)] = [
            (.unreachable, "can't reach http://127.0.0.1:4100"),
            (.notKaban, "http://127.0.0.1:4100 is not a Kaban server"),
            (.refused, "the server at http://127.0.0.1:4100 refused this address"),
            (.tooOld, "the Kaban server at http://127.0.0.1:4100 is too old for this app"),
        ]
        var snapshot = ConnectionSnapshot.initial(address: .standard)
        for (reason, text) in wording {
            snapshot.phase = .notConnected(reason)
            #expect(snapshot.statusLine == "Not connected: " + text)
            #expect(snapshot.menuConnectionLine == "Not connected: " + text)
        }
    }

    /// `and N more` counts from the count, not from the cards listed.
    @Test func andMoreCountsFromTheCount() {
        var snapshot = ConnectionSnapshot.initial(address: .standard)
        let cards = (1...500).map {
            WaitingCard(
                ref: CardRef(board: "alpha", card: "task-\($0)"), title: "T", lane: .approve, boardName: "A",
                laneName: "Approve", asks: false)
        }
        #expect(snapshot.moreCount == nil)
        snapshot.hasRead = true
        snapshot.waiting = cards
        snapshot.count = 620
        #expect(snapshot.moreCount == 610)
        snapshot.waiting = Array(cards.prefix(12))
        snapshot.count = 12
        #expect(snapshot.moreCount == 2)
        snapshot.count = 10
        #expect(snapshot.moreCount == nil)
        snapshot.waiting = Array(cards.prefix(3))
        snapshot.count = 5
        #expect(snapshot.moreCount == 2)
    }

    @Test func explanations() {
        let address = ServerAddress.standard
        #expect(
            Texts.explanation(.noWebApp, address: address)
                == "The Kaban server at http://127.0.0.1:4100 doesn't serve the board yet.")
        #expect(
            Texts.explanation(.unreachable, address: address)
                == "Can't reach the Kaban server at http://127.0.0.1:4100.")
        #expect(Texts.explanation(.stopped, address: address) == "The board stopped.")
        #expect(ExplanationChooser.choose(check: .notServed(status: 404), phase: .connected) == .noWebApp)
        #expect(ExplanationChooser.choose(check: .unreachable, phase: .connecting) == .unreachable)
        #expect(ExplanationChooser.choose(check: .unreachable, phase: .notConnected(.notKaban)) == .notKaban)
        #expect(ExplanationChooser.choose(check: .served, phase: .connected) == nil)
        #expect(ExplanationChooser.choose(check: .refused, phase: .connected) == .refused)
    }

    @Test func bannerTexts() {
        let card = WaitingCard(
            ref: CardRef(board: "alpha", card: "task-0007"), title: "Pick a database", lane: .needsInput,
            boardName: "Alpha project", laneName: "Needs input", asks: true)
        #expect(Texts.bannerTitle == "Needs your answer")
        #expect(Texts.bannerBody(card) == "task-0007 Pick a database")
        #expect(Texts.cardLine(card) == "task-0007  Pick a database")
        #expect(Texts.summaryTitle(4) == "4 cards need your answer")
    }

    /// Spec `menu-bar-item`, "A waiting card is read out with its board" and "Cards of two workflows": one line
    /// holding the id, the title, the board's name and the lane's name.
    @Test func menuEntryNamesItsBoardAndLane() {
        let card = WaitingCard(
            ref: CardRef(board: "alpha", card: "task-0002"), title: "Title two", lane: .approve, boardName: "Alpha",
            laneName: "Approve", asks: false)
        let entry = Texts.menuEntry(card)
        #expect(entry == "task-0002  Title two \u{2014} Alpha \u{00B7} Approve")
        #expect(entry.hasPrefix(Texts.cardLine(card)))
        #expect(!entry.contains("\n"))
        #expect(["task-0002", "Title two", "Alpha", "Approve"].allSatisfy { entry.contains($0) })
        let doc = WaitingCard(
            ref: CardRef(board: "docs", card: "doc-0002"), title: "Pricing page draft", lane: .awaitingDecision,
            boardName: "Document review", laneName: "Awaiting decision", asks: false)
        #expect(
            Texts.menuEntry(doc) == "doc-0002  Pricing page draft \u{2014} Document review \u{00B7} Awaiting decision")
        #expect(Texts.cardPlace(doc) == "Document review \u{00B7} Awaiting decision")
        let untitled = WaitingCard(
            ref: CardRef(board: "beta", card: "task-0010"), title: "", lane: .verify, boardName: "Beta project",
            laneName: "Verify", asks: false)
        #expect(Texts.menuEntry(untitled) == "task-0010 \u{2014} Beta project \u{00B7} Verify")
    }
}
