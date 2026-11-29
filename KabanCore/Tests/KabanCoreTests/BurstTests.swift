import Foundation
import Testing

@testable import KabanCore

/// Spec `waiting-cards`, "Bursts of events" (design decision 10, task 4.4): 2,000 events against a fake server
/// holding 3,000 cards, which answers each overview request 0.2 seconds after it arrives. Real time, so that the
/// supervisor's own work counts: the point is that an event costs nothing in proportion to the cards held.
@Suite(.serialized) struct BurstTests {
    private struct Run {
        let clock = SystemClock()
        let log = RecordingLogSink()
        let transport: FakeTransport
        let supervisor: ConnectionSupervisor
        let last = Locked<ConnectionSnapshot?>(nil)

        init() {
            let clock = clock
            let transport = FakeTransport(clock: clock)
            self.transport = transport
            let last = last
            supervisor = ConnectionSupervisor(
                address: .standard, clock: clock, log: log,
                makeClient: { KabanClient(address: $0, transport: transport, clock: clock) },
                onSnapshot: { snapshot in last.withLock { $0 = snapshot } }, onBanners: { _, _ in })
        }

        /// Waits in real time until the condition holds; returns how long it took, or `nil` after `seconds`.
        func wait(seconds: Double, _ condition: () -> Bool) async -> Double? {
            let start = clock.now()
            while (clock.now() - start).seconds < seconds {
                if condition() { return (clock.now() - start).seconds }
                try? await Task.sleep(for: .milliseconds(5))
            }
            return condition() ? (clock.now() - start).seconds : nil
        }
    }

    /// Spec "Two thousand events against three thousand cards": 2,000 `card.moved` events sent `over` the given
    /// time, after which the overview counts 250.
    @Test(arguments: [0.0, 1.0])
    func twoThousandEventsAgainstThreeThousandCards(over seconds: Double) async throws {
        let run = Run()
        let gates: [String: Lane] = ["alpha": .approve, "beta": .approve, "docs": .awaitingDecision]
        let others: [String: Lane] = ["alpha": .implement, "beta": .implement, "docs": .revising]
        run.transport.setBoards([("alpha", "Alpha"), ("beta", "Beta")])
        run.transport.setBoard("docs", "Document review", gates: FakeTransport.documentReviewGates)
        // 400 waiting: 134 on alpha, 133 on beta, 133 on docs.
        let waitingPerBoard = ["alpha": 134, "beta": 133, "docs": 133]
        for board in ["alpha", "beta", "docs"] {
            run.transport.setCards(
                board,
                (0..<1000).map {
                    card(String(format: "task-%04d", $0), $0 < waitingPerBoard[board]! ? gates[board]! : others[board]!)
                })
        }
        run.transport.delayRead(overviewTarget, .milliseconds(200))
        await run.supervisor.start()
        _ = await run.wait(seconds: 5) { run.last.withLock { $0?.phase == .connected } }
        #expect(run.last.withLock { $0?.count } == 400)
        let statesBefore = run.log.messages.filter { $0.hasPrefix("state") }.count
        let readsBefore = run.transport.overviewRequests.count

        // 150 of the waiting cards leave their gate, spread evenly so that the last event is one of them; the
        // other 1,850 events move cards that do not wait between two lanes that are not gates.
        var moves: [(board: String, id: String, lane: Lane)] = []
        var leaving = (0..<150).map { index -> (String, String) in
            let board = ["alpha", "beta", "docs"][index % 3]
            return (board, String(format: "task-%04d", index / 3))
        }
        var shuffling = 0
        for number in 1...2_000 {
            // 150 of the 2,000 numbers, evenly spaced, the last one among them.
            if number * 150 / 2_000 != (number - 1) * 150 / 2_000, let (board, id) = leaving.popLast() {
                moves.append((board, id, others[board]!))
            } else {
                let board = ["alpha", "beta", "docs"][shuffling % 3]
                let id = String(format: "task-%04d", 500 + (shuffling / 3) % 500)
                moves.append((board, id, shuffling % 2 == 0 ? .inbox : others[board]!))
                shuffling += 1
            }
        }
        #expect(leaving.isEmpty)
        #expect(moves.count == 2_000)

        // In twenty batches of 100, each batch due at its share of the time (or at once for 0 seconds).
        let first = run.clock.now()
        for (index, move) in moves.enumerated() {
            run.transport.moveWithEvent(move.board, move.id, to: move.lane)
            guard seconds > 0, index % 100 == 99, index < moves.count - 1 else { continue }
            let due = first + .seconds(seconds * Double(index + 1) / 2_000)
            let ahead = due - run.clock.now()
            if ahead > .zero { try await Task.sleep(for: ahead) }
        }
        let lastSent = run.clock.now()
        let shown = await run.wait(seconds: 4) {
            run.last.withLock { $0?.count == 250 } && run.log.messages.last { $0.hasPrefix("count") } == "count 250"
        }
        let finished = run.clock.now()
        // Two seconds after the last event, to count the reads the spec bounds.
        try await Task.sleep(for: .seconds(max(0, 2 - (finished - lastSent).seconds)))
        await run.supervisor.stop()

        let reads = run.transport.overviewRequests.dropFirst(readsBefore).filter { $0.at >= first }
        let sending = (lastSent - first).seconds
        let whole = (finished - first).seconds
        print(
            "BURST over \(seconds) s: sending took \(String(format: "%.3f", sending)) s; count 250 shown "
                + "\(shown.map { String(format: "%.3f", $0) } ?? "never") s after the last event; whole run "
                + "\(String(format: "%.3f", whole)) s; \(reads.count) overview reads; at most "
                + "\(run.transport.mostOpenReads) open at once")
        #expect(shown != nil && shown! < 2, "count shown \(String(describing: shown)) s after the last event")
        #expect(run.last.withLock { $0?.count } == 250)
        #expect(run.transport.mostOpenReads == 1)
        #expect(reads.count <= 10, "\(reads.count) overview reads")
        #expect(run.log.messages.filter { $0.hasPrefix("state") }.count == statesBefore)
        #expect(run.transport.requests.filter { $0.path == streamPath }.count == 1)
        if seconds == 0 { #expect(whole < 2, "the whole burst took \(whole) s") }
    }

    /// Spec "A burst of events of other kinds": the title edit after 2,000 other events shows within 2 seconds.
    @Test func aBurstOfEventsOfOtherKinds() async throws {
        let run = Run()
        run.transport.setBoards([("alpha", "Alpha"), ("beta", "Beta"), ("docs", "Docs")])
        for board in ["alpha", "beta", "docs"] {
            run.transport.setCards(
                board, (0..<1000).map { card(String(format: "task-%04d", $0), $0 < 100 ? .verify : .implement) })
        }
        run.transport.delayRead(overviewTarget, .milliseconds(200))
        await run.supervisor.start()
        _ = await run.wait(seconds: 5) { run.last.withLock { $0?.phase == .connected } }
        for number in 0..<2_000 {
            run.transport.sendEvent(type: number % 2 == 0 ? "card.updated" : "run.changed", data: "{\"n\":\(number)}")
        }
        run.transport.setTitle("alpha", "task-0007", "Final title")
        run.transport.sendEvent(type: "card.updated")
        let shown = await run.wait(seconds: 4) {
            run.last.withLock { snapshot in
                snapshot?.waiting.contains {
                    $0.ref == CardRef(board: "alpha", card: "task-0007")
                        && Texts.cardLine($0) == "task-0007  Final title"
                } ?? false
            }
        }
        await run.supervisor.stop()
        print(
            "BURST of other kinds: the title shown \(shown.map { String(format: "%.3f", $0) } ?? "never") s after the last event"
        )
        #expect(shown != nil && shown! < 2)
        #expect(run.transport.mostOpenReads == 1)
    }
}
