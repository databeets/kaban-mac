import Foundation
import Testing

@testable import KabanCore

private let streamPath = "/api/v1/events/stream"
private let boardsPath = "/api/v1/boards"

@Suite struct SupervisorAttemptTests {
    @Test func streamFirstThenBoardsThenEachBoard() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha"), ("beta", "Beta"), ("gamma", "Gamma")])
        await h.start()
        #expect(await h.connected())
        #expect(
            h.transport.paths == [
                streamPath, boardsPath, "/api/v1/boards/alpha/cards", "/api/v1/boards/beta/cards",
                "/api/v1/boards/gamma/cards",
            ])
        #expect(h.messages.contains("state connected http://127.0.0.1:4100"))
        #expect(h.last?.statusLine == "Connected to http://127.0.0.1:4100 · 0 waiting")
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
        let boards = h.transport.requests.first { $0.path == boardsPath }
        #expect(boards?.at == .seconds(2))
        await h.stop()
    }

    @Test func moveDuringTheFirstReadIsCounted() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        h.transport.setCards("alpha", [card("task-0001", .inbox)])
        h.transport.delayRead("/api/v1/boards/alpha/cards", .seconds(2))
        await h.start()
        await eventually { h.transport.paths.contains("/api/v1/boards/alpha/cards") }
        h.transport.sendEvent(board: "alpha", card: "task-0001", lane: .approve, from: .inbox, revision: 2)
        await settle()
        await h.clock.advance(by: .seconds(2))
        #expect(await h.connected())
        #expect(h.count() == 1)
        await h.stop()
    }

    @Test func failedBoardReadLosesTheConnection() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha"), ("beta", "Beta")])
        h.transport.override("/api/v1/boards/beta/cards", .json(404, "{}"))
        await h.start()
        await settle()
        #expect(h.last?.phase == .notConnected(.notKaban))
        #expect(!h.messages.contains { $0.hasPrefix("state connected") })
        await eventually { h.transport.openStreamCount == 0 || h.clock.sleeperCount > 0 }
        await h.stop()
    }

    @Test func countAcrossBoards() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha"), ("beta", "Beta")])
        h.transport.setCards(
            "alpha",
            [
                card("task-0001", .inbox), card("task-0002", .approve), card("task-0003", .verify),
                card("task-0004", .archive),
            ])
        h.transport.setCards(
            "beta", [card("task-0005", .needsInput), card("task-0006", .needsInput), card("task-0007", .implement)])
        await h.start()
        #expect(await h.connected())
        #expect(h.count() == 4)
        #expect(h.messages.filter { $0.hasPrefix("count") }.last == "count 4")
        #expect(h.last?.dock == DockState(badge: 4, iconConnected: true))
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

    @Test func newBoardIsRead() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        await h.start()
        #expect(await h.connected())
        h.transport.clearRequests()
        h.transport.setBoards([("alpha", "Alpha"), ("delta", "Delta")])
        h.transport.moveWithEvent("delta", "task-0050", to: .inbox)
        h.transport.moveWithEvent("delta", "task-0050", to: .approve)
        #expect(await eventually { h.count() == 1 })
        await eventually { h.transport.paths.contains("/api/v1/boards/delta/cards") }
        #expect(h.transport.paths.contains(boardsPath))
        #expect(h.transport.paths.filter { $0 == "/api/v1/boards/delta/cards" }.count == 1)
        #expect(h.messages.contains("reread new-board"))
        #expect(await eventually { h.last?.waiting.first?.boardName == "Delta" })
        await h.stop()
    }

    @Test func unknownCardOnAKnownBoard() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        await h.start()
        #expect(await h.connected())
        h.transport.clearRequests()
        h.transport.setCards("alpha", [card("task-0042", .needsInput, 5)])
        h.transport.sendEvent(board: "alpha", card: "task-0042", lane: .needsInput, from: .implement, revision: 5)
        #expect(await eventually { h.count() == 1 })
        #expect(await eventually { h.transport.paths == ["/api/v1/boards/alpha/cards"] })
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
        h.transport.override(boardsPath, .body(200, "text/html", "<html></html>"))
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
        #expect(!h.transport.paths.contains(boardsPath))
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
        h.transport.override(boardsPath, .hold)
        await h.start()
        let start = h.clock.now()
        await h.clock.advance(by: .milliseconds(9500), step: .milliseconds(500))
        #expect(h.transport.paths == [streamPath, boardsPath])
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
        #expect(await eventually { h.transport.paths.contains("/api/v1/boards/alpha/cards") })
        #expect(await h.connected())
        #expect(h.transport.paths.first == streamPath)
        let after = Array(h.messages.dropFirst(before))
        #expect(after.contains("reread connect"))
        #expect(after.last { $0.hasPrefix("state") } == "state connected http://127.0.0.1:4100")
        await h.stop()
    }

    @Test func periodicReread() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        h.transport.setCards("alpha", [card("task-0001", .inbox)])
        await h.start()
        #expect(await h.connected())
        h.transport.move("alpha", "task-0001", to: .approve)
        await h.clock.advance(by: .seconds(299), step: .seconds(10))
        #expect(h.count() == 0)
        #expect(!h.messages.contains("reread periodic"))
        await h.clock.advance(by: .seconds(2), step: .seconds(1))
        #expect(await eventually { h.count() == 1 })
        #expect(h.messages.contains("reread periodic"))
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

    @Test func boardListFailingAfterTheStreamOpensReturnsToNotConnected() async {
        let h = await notConnectedHarness()
        #expect(h.last?.phase == .notConnected(.unreachable))
        let before = h.messages.count
        h.transport.overrideStream(nil)
        h.transport.override(boardsPath, .json(404, "{}"))
        await h.clock.advance(by: .seconds(120), step: .milliseconds(500))
        #expect(h.last?.phase == .notConnected(.notKaban))
        #expect(h.transport.requests.filter { $0.path == boardsPath }.count > 5)
        let states = h.messages.dropFirst(before).filter { $0.hasPrefix("state") }
        #expect(Array(states) == ["state not-connected http://127.0.0.1:4100 not-kaban"])
        await h.stop()
    }

    @Test func streamClosingAtOnceReturnsToNotConnected() async {
        let h = await notConnectedHarness()
        h.transport.overrideStream(.body(200, "text/event-stream", ""))
        h.transport.delayRead(boardsPath, .seconds(1))
        let before = h.messages.count
        await h.clock.advance(by: .seconds(120), step: .milliseconds(500))
        #expect(h.last?.phase == .notConnected(.unreachable))
        #expect(!h.messages.dropFirst(before).contains { $0.hasPrefix("state") })
        #expect(h.transport.requests.filter { $0.path == streamPath }.count > 10)
        await h.stop()
    }

    @Test func neverConnectingWithoutATimeout() async {
        // Whatever happens after the stream opens from the not-connected state, the app is back in it within the
        // deadline: here the board list never answers.
        let h = await notConnectedHarness()
        h.transport.overrideStream(nil)
        h.transport.override(boardsPath, .hold)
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
        h.transport.override(boardsPath, .json(404, "{}"))
        await h.clock.advance(by: .seconds(15), step: .milliseconds(500))
        #expect(h.last?.phase == .notConnected(.notKaban))
        let streams = h.transport.requests.filter { $0.path == streamPath }.count
        let before = h.messages.count
        await h.supervisor.wake()
        #expect(await eventually { h.transport.requests.filter { $0.path == streamPath }.count == streams + 1 })
        await h.clock.advance(by: .seconds(60), step: .milliseconds(500))
        #expect(h.last?.phase == .notConnected(.notKaban))
        #expect(!h.messages.dropFirst(before).contains { $0.hasPrefix("state") })
        h.transport.override(boardsPath, nil)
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
    @Test(arguments: ["/api/v1/boards", "/api/v1/boards/alpha/cards", streamPath])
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
        for path in [boardsPath, "/api/v1/boards/alpha/cards"] { h.transport.override(path, .json(500, "{}")) }
        h.transport.overrideStream(.json(500, "{}"))
        h.transport.closeStreams()
        #expect(await eventually { h.last?.phase == .connecting })
        var docks: [DockState] = []
        for _ in 0..<8 {
            await h.clock.advance(by: .milliseconds(500))
            if let dock = h.last?.dock { docks.append(dock) }
        }
        for path in [boardsPath, "/api/v1/boards/alpha/cards"] { h.transport.override(path, nil) }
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
        h.transport.override(boardsPath, .json(500, "{}"))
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
        h.transport.override(boardsPath, .json(503, "{}"))
        await h.clock.advance(by: .seconds(60), step: .milliseconds(500))
        #expect(h.last?.phase == .notConnected(.unreachable))
        #expect(h.transport.requests.filter { $0.path == boardsPath }.count >= 5)
        #expect(!h.messages.dropFirst(before).contains { $0.hasPrefix("state") })
        await h.stop()
    }
}

@Suite struct SupervisorReadTests {
    @Test func boardThatDisappearsIsNoLongerCounted() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha"), ("beta", "Beta")])
        h.transport.setCards("alpha", [card("task-0001", .verify)])
        h.transport.setCards("beta", [card("task-0002", .approve), card("task-0003", .needsInput)])
        await h.start()
        #expect(await h.connected())
        #expect(h.count() == 3)
        h.transport.setBoards([("alpha", "Alpha")])
        await h.clock.advance(by: .seconds(301), step: .seconds(10))
        #expect(await eventually { h.count() == 1 })
        #expect(h.last?.waiting.map(\.ref.board) == ["alpha"])
        #expect(await eventually { h.banners.contains(.withdraw(CardRef(board: "beta", card: "task-0003"))) })
        await h.stop()
    }

    @Test func questionDuringTheFirstReadGetsABanner() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        h.transport.setCards("alpha", [card("task-0001", .implement), card("task-0002", .needsInput)])
        h.transport.delayRead("/api/v1/boards/alpha/cards", .seconds(2))
        await h.start()
        await eventually { h.transport.paths.contains("/api/v1/boards/alpha/cards") }
        h.transport.moveWithEvent("alpha", "task-0001", to: .needsInput)
        await settle()
        await h.clock.advance(by: .seconds(3), step: .milliseconds(500))
        #expect(await h.connected())
        #expect(await eventually { h.banners.count == 1 })
        guard case .post(let posted)? = h.banners.first else {
            Issue.record("no post")
            return
        }
        #expect(posted.ref.card == "task-0001")
        await h.stop()
    }

    @Test func secondUnknownCardDuringATitleReadIsReadToo() async {
        let h = Harness()
        h.transport.setBoards([("alpha", "Alpha")])
        await h.start()
        #expect(await h.connected())
        h.transport.clearRequests()
        let cardsPath = "/api/v1/boards/alpha/cards"
        h.transport.delayRead(cardsPath, .seconds(2))
        h.transport.setCards("alpha", [card("task-0041", .needsInput, 2)], title: "First")
        h.transport.sendEvent(board: "alpha", card: "task-0041", lane: .needsInput, from: .implement, revision: 2)
        await eventually { h.transport.paths.contains(cardsPath) }
        h.transport.setCards(
            "alpha", [card("task-0041", .needsInput, 2), card("task-0042", .needsInput, 3)], title: "T")
        h.transport.sendEvent(board: "alpha", card: "task-0042", lane: .needsInput, from: .implement, revision: 3)
        await settle()
        await h.clock.advance(by: .seconds(6), step: .milliseconds(500))
        #expect(await eventually { h.banners.count == 2 })
        #expect(h.transport.paths.filter { $0 == cardsPath }.count == 2)
        let titles = h.banners.compactMap { action -> String? in
            if case .post(let card) = action { return card.title }
            return nil
        }
        #expect(titles.count == 2)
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
        case boardListError
        case boardListHeld
        case boardListNotKaban
        case cardsError
        case cardsHeld
    }

    private func apply(_ failure: Failure, _ transport: FakeTransport) {
        switch failure {
        case .streamRefusesConnection: transport.overrideStream(.fail)
        case .streamErrorStatus: transport.overrideStream(.json(500, "{}"))
        case .streamWrongType: transport.overrideStream(.body(200, "text/plain", "x"))
        case .streamEndsAtOnce: transport.overrideStream(.body(200, "text/event-stream", ""))
        case .streamHeld: transport.overrideStream(.hold)
        case .boardListError: transport.override("/api/v1/boards", .json(503, "{}"))
        case .boardListHeld: transport.override("/api/v1/boards", .hold)
        case .boardListNotKaban: transport.override("/api/v1/boards", .body(200, "text/html", "<html>"))
        case .cardsError: transport.override("/api/v1/boards/alpha/cards", .fail)
        case .cardsHeld: transport.override("/api/v1/boards/alpha/cards", .hold)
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
        #expect(await eventually { h.transport.paths.contains("/api/v1/boards/alpha/cards") })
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
        h.transport.override(boardsPath, .json(503, "{}"))
        h.transport.delayRead(boardsPath, .seconds(3))
        await h.clock.advance(by: .seconds(25), step: .milliseconds(100))
        let streams = h.transport.requests.filter { $0.path == streamPath }.map(\.at.seconds)
        let boards = h.transport.requests.filter { $0.path == boardsPath }.map(\.at.seconds)
        // The attempt at 25 s gets its 503 at 28 s; the next stream request comes 10 s after the 503.
        #expect(streams.contains(25))
        #expect(boards.first == 25)
        #expect(streams.contains { abs($0 - 38) < 0.15 })
        #expect(!streams.contains { $0 > 25 && $0 < 37.9 })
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

    /// A board read of the old address that ends after the change must not count against the new address's read
    /// of the same board key: the new question's banner waits for its title.
    @Test func oldReadEndingAfterTheChangeKeepsTheNewBannerWaitingForItsTitle() async throws {
        let clock = ManualClock()
        let a = FakeTransport(clock: clock)
        a.setBoards([("alpha", "Alpha")])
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
        let cardsPath = "/api/v1/boards/alpha/cards"
        await supervisor.start()
        #expect(await eventually { phase.withLock { $0 } == .connected })

        // On A: a question about a card the app has not read; its title read is held past the address change.
        a.gate(cardsPath)
        a.setCards("alpha", [card("task-0041", .needsInput, 2)], title: "Old")
        a.sendEvent(board: "alpha", card: "task-0041", lane: .needsInput, from: .implement, revision: 2)
        #expect(await eventually { a.paths.filter { $0 == cardsPath }.count == 2 })

        await supervisor.changeAddress(addressB)
        #expect(await eventually { phase.withLock { $0 } == .connected })

        // On B: a question about another unread card on the same board key; its title read takes 3 seconds.
        b.delayRead(cardsPath, .seconds(3))
        b.setCards("alpha", [card("task-0042", .needsInput, 2)], title: "New")
        b.sendEvent(board: "alpha", card: "task-0042", lane: .needsInput, from: .implement, revision: 2)
        #expect(await eventually { b.paths.filter { $0 == cardsPath }.count == 2 })

        // A's read now ends (as cancelled). The new question still waits for its own read.
        a.openGate()
        await settle()
        await clock.advance(by: .milliseconds(2_500), step: .milliseconds(100))
        #expect(banners.withLock { $0 }.isEmpty)

        await clock.advance(by: .seconds(2), step: .milliseconds(100))
        #expect(await eventually { !banners.withLock { $0 }.isEmpty })
        let titles = banners.withLock { $0 }.compactMap { action -> String?? in
            if case .post(let card) = action { return .some(card.title) }
            return nil
        }
        #expect(titles == [.some("New task-0042")])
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

    @Test func unknownCardWaitsForItsTitle() async {
        let h = await connectedHarness([])
        h.transport.setCards("alpha", [card("task-0042", .needsInput, 4)], title: "Pick")
        h.transport.sendEvent(board: "alpha", card: "task-0042", lane: .needsInput, from: .implement, revision: 4)
        await settle()
        await h.clock.advance(by: .seconds(1))
        #expect(await eventually { h.banners.count == 1 })
        guard case .post(let card)? = h.banners.first else {
            Issue.record("no post")
            return
        }
        #expect(card.title == "Pick task-0042")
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
            ref: CardRef(board: "alpha", card: "task-0007"), boardName: "Alpha project", lane: .needsInput,
            title: "Pick a database")
        #expect(Texts.bannerTitle == "Needs your answer")
        #expect(Texts.bannerBody(card) == "task-0007 Pick a database")
        #expect(Texts.cardLine(card) == "task-0007  Pick a database")
        #expect(Texts.summaryTitle(4) == "4 cards need your answer")
    }

    @Test func menuEntryNamesItsBoard() {
        let card = WaitingCard(
            ref: CardRef(board: "alpha", card: "task-0002"), boardName: "Alpha", lane: .needsInput,
            title: "Title two")
        let entry = Texts.menuEntry(card)
        #expect(entry == "task-0002  Title two \u{2014} Alpha")
        #expect(entry.hasPrefix(Texts.cardLine(card)))
        #expect(entry.contains("task-0002") && entry.contains("Title two") && entry.contains("Alpha"))
        let untitled = WaitingCard(
            ref: CardRef(board: "beta", card: "task-0010"), boardName: "Beta project", lane: .verify, title: nil)
        #expect(Texts.menuEntry(untitled) == "task-0010 \u{2014} Beta project")
    }
}
