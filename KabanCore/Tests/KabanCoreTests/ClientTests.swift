import Foundation
import Testing

@testable import KabanCore

@Suite struct ClientTests {
    let clock = ManualClock()

    private func client(_ transport: FakeTransport, address: String = "http://127.0.0.1:4180") -> KabanClient {
        KabanClient(address: ServerAddress(parsing: address)!, transport: transport, clock: clock)
    }

    @Test func requestsAreBareGets() async throws {
        let transport = FakeTransport(clock: clock)
        transport.setBoards([("alpha", "Alpha")])
        let client = client(transport, address: "http://localhost:4999")
        _ = try await client.overview()
        _ = await client.checkWebApp()
        _ = try await client.openEventStream()
        let requests = transport.requests
        #expect(requests.map(\.path) == [overviewTarget, "/", "/api/v1/events/stream"])
        #expect(
            requests[0].request.url?.absoluteString
                == "http://localhost:4999/api/v1/overview?group=waiting-on-me&limit=500")
        for recorded in requests {
            let request = recorded.request
            #expect(request.httpMethod == "GET")
            #expect(request.httpBody == nil)
            #expect(request.httpBodyStream == nil)
            #expect(request.value(forHTTPHeaderField: "Origin") == nil)
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            #expect(request.url?.host == "localhost")
            #expect(request.url?.port == 4999)
        }
        #expect(requests[1].request.url?.query == nil)
        #expect(requests[2].request.url?.query == nil)
        #expect(requests[2].request.value(forHTTPHeaderField: "Accept") == "text/event-stream")
    }

    /// Spec `server-connection`, "Server without the overview": a 404 to the overview is its own error, and enters
    /// the too-old reason at once.
    @Test func notFoundAtTheOverviewIsTooOld() async {
        let transport = FakeTransport(clock: clock)
        transport.override(overviewTarget, .json(404, "{\"error\":\"not found\"}"))
        let client = client(transport)
        await #expect(throws: ClientError.noOverview) { try await client.overview() }
        #expect(ConnectionSupervisor.immediateReason(ClientError.noOverview) == .tooOld)
    }

    @Test func overviewStatuses() async {
        let transport = FakeTransport(clock: clock)
        let client = client(transport)
        transport.override(overviewTarget, .json(503, "{}"))
        await #expect(throws: ClientError.serverError(503)) { try await client.overview() }
        for status in [302, 400] {
            transport.override(overviewTarget, .json(status, "{}"))
            await #expect(throws: (any Error).self) { try await client.overview() }
            do {
                _ = try await client.overview()
            } catch {
                #expect(ConnectionSupervisor.immediateReason(error) == .notKaban, "status \(status)")
            }
        }
    }

    @Test(arguments: [421, 403])
    func refusedAddress(status: Int) async {
        let transport = FakeTransport(clock: clock)
        transport.override(overviewTarget, .json(status, "{\"error\":\"x\"}"))
        transport.overrideStream(.json(status, "{\"error\":\"x\"}"))
        let client = client(transport)
        await #expect(throws: ClientError.refused(status)) { try await client.overview() }
        await #expect(throws: ClientError.refused(status)) { try await client.openEventStream() }
    }

    @Test func otherStatusesAndFailuresAreLost() async {
        let transport = FakeTransport(clock: clock)
        transport.override(overviewTarget, .json(503, "{}"))
        transport.overrideStream(.fail)
        let client = client(transport)
        await #expect(throws: ClientError.serverError(503)) { try await client.overview() }
        await #expect(throws: ClientError.unreachable) { try await client.openEventStream() }
        transport.override(overviewTarget, .fail)
        await #expect(throws: ClientError.unreachable) { try await client.overview() }
    }

    /// A 5xx answer to any of the app's own requests is a failed connection, never "not a Kaban server".
    @Test(arguments: [500, 502, 503, 504, 599])
    func serverErrorsAreFailedConnections(status: Int) async {
        let transport = FakeTransport(clock: clock)
        transport.setBoards([("alpha", "Alpha")])
        transport.override(overviewTarget, .json(status, "{}"))
        transport.override("/", .body(status, "text/html", "<h1>error</h1>"))
        transport.overrideStream(.json(status, "{\"error\":\"x\"}"))
        let client = client(transport)
        await #expect(throws: ClientError.serverError(status)) { try await client.overview() }
        await #expect(throws: ClientError.serverError(status)) { try await client.openEventStream() }
        #expect(await client.checkWebApp() == .unreachable)
        #expect(ConnectionSupervisor.immediateReason(ClientError.serverError(status)) == nil)
        // The window then explains that the server cannot be reached.
        #expect(ExplanationChooser.choose(check: .unreachable, phase: .connected) == .unreachable)
        #expect(ExplanationChooser.choose(check: .unreachable, phase: .notConnected(.unreachable)) == .unreachable)
    }

    /// The edges of the 5xx range, and the answers that still mean "not a Kaban server".
    @Test func otherStatusesStayNotKaban() async {
        let transport = FakeTransport(clock: clock)
        let client = client(transport)
        for status in [400, 418, 499, 600] {
            transport.override(overviewTarget, .json(status, "{}"))
            await #expect(throws: ClientError.badStatus(status)) { try await client.overview() }
            #expect(ConnectionSupervisor.immediateReason(ClientError.badStatus(status)) == .notKaban)
        }
        transport.overrideStream(.json(404, "{}"))
        await #expect(throws: ClientError.notKaban("stream status 404")) { try await client.openEventStream() }
        transport.override("/", .json(302, "{}"))
        #expect(await client.checkWebApp() == .notKaban)
    }

    @Test func notKabanAnswers() async {
        let transport = FakeTransport(clock: clock)
        transport.override(overviewTarget, .body(200, "text/html", "<html></html>"))
        transport.overrideStream(.body(200, "text/plain", "hello"))
        let client = client(transport)
        await #expect(throws: ClientError.notKaban("overview is not a JSON object")) {
            try await client.overview()
        }
        await #expect(throws: ClientError.notKaban("stream content type is text/plain")) {
            try await client.openEventStream()
        }
    }

    @Test func heldRequestFailsAfterTenSeconds() async throws {
        let transport = FakeTransport(clock: clock)
        transport.override(overviewTarget, .hold)
        let client = client(transport)
        let outcome = Locked<(ClientError?, Duration?)>((nil, nil))
        let clock = clock
        let task = Task {
            do {
                _ = try await client.overview()
            } catch {
                outcome.withLock { $0 = (error as? ClientError, clock.now()) }
            }
        }
        await eventually { clock.sleeperCount >= 2 }
        await clock.advance(by: .seconds(9.9))
        #expect(outcome.withLock { $0.0 } == nil)
        await clock.advance(by: .seconds(1))
        await task.value
        let (error, at) = outcome.withLock { $0 }
        #expect(error == .timedOut)
        let seconds = try #require(at).seconds
        #expect(seconds >= 10 && seconds < 11)
    }

    @Test func webAppCheck() async {
        let transport = FakeTransport(clock: clock)
        let client = client(transport)
        #expect(await client.checkWebApp() == .notServed(status: 404))
        transport.override("/", .body(200, "text/html; charset=utf-8", "<h1>Stand-in board</h1>"))
        #expect(await client.checkWebApp() == .served)
        transport.override("/", .json(200, "{}"))
        #expect(await client.checkWebApp() == .notServed(status: 200))
        transport.override("/", .json(421, "{}"))
        #expect(await client.checkWebApp() == .refused)
        transport.override("/", .fail)
        #expect(await client.checkWebApp() == .unreachable)
    }

    @Test(arguments: [301, 302, 303, 307, 308])
    func redirectedPageCheckIsNotKaban(status: Int) async {
        let transport = FakeTransport(clock: clock)
        transport.override("/", .json(status, ""))
        let client = client(transport)
        let check = await client.checkWebApp()
        #expect(check == .notKaban)
        #expect(ExplanationChooser.choose(check: check, phase: .connected) == .notKaban)
        #expect(Texts.explanation(.notKaban, address: .standard) == "http://127.0.0.1:4180 is not a Kaban server.")
    }
}

@Suite struct ActivityLogTests {
    let address = ServerAddress.standard
    let ref = CardRef(board: "alpha", card: "task-0007")

    @Test func formats() {
        let cases: [(ActivityEntry, LogCategory, String)] = [
            (.state(.connecting, address), .connection, "state connecting http://127.0.0.1:4180"),
            (.state(.connected, address), .connection, "state connected http://127.0.0.1:4180"),
            (
                .state(.notConnected(.unreachable), address), .connection,
                "state not-connected http://127.0.0.1:4180 unreachable"
            ),
            (
                .state(.notConnected(.notKaban), address), .connection,
                "state not-connected http://127.0.0.1:4180 not-kaban"
            ),
            (
                .state(.notConnected(.refused), address), .connection,
                "state not-connected http://127.0.0.1:4180 refused"
            ),
            (
                .state(.notConnected(.tooOld), address), .connection,
                "state not-connected http://127.0.0.1:4180 too-old"
            ),
            (.streamSilent(address), .connection, "stream-silent http://127.0.0.1:4180"),
            (.overrideIgnored(.serverAddress), .connection, "override-ignored serverAddress"),
            (.count(4), .waiting, "count 4"),
            (.reread(.connect), .waiting, "reread connect"),
            (.reread(.event), .waiting, "reread event"),
            (.reread(.periodic), .waiting, "reread periodic"),
            (.badge(1234), .badge, "badge 1234"),
            (.badge(nil), .badge, "badge none"),
            (.icon(connected: true), .badge, "icon connected"),
            (.icon(connected: false), .badge, "icon not-connected"),
            (.posted(ref), .banner, "posted alpha/task-0007"),
            (.postedSummary(4), .banner, "posted-summary 4"),
            (.withdrawn(ref), .banner, "withdrawn alpha/task-0007"),
            (.skipped(ref, .off), .banner, "skipped alpha/task-0007 off"),
            (.skipped(ref, .notAllowed), .banner, "skipped alpha/task-0007 not-allowed"),
            (
                .load(URL(string: "http://127.0.0.1:4180/boards/beta")!, server: .standard), .window,
                "load http://127.0.0.1:4180/boards/beta"
            ),
            (.explain(.noWebApp), .window, "explain no-web-app"),
            (.explain(.stopped), .window, "explain stopped"),
            (
                .external(URL(string: "https://example.org/")!, server: .standard), .window,
                "external https://example.org"
            ),
            // Only the scheme of an address that is not http or https (see ReviewFormatTests).
            (.blocked(URL(string: "ftp://example.org/")!, server: .standard), .window, "blocked ftp:"),
        ]
        for (entry, category, message) in cases {
            #expect(entry.category == category)
            #expect(entry.message == message)
        }
    }

    @Test func noEntryTakesATitleBoardNameOrLaneName() {
        // Every payload is a fixed word, a number, an address, a URL or a card reference (board key and card id):
        // never a title, a board's name or a lane's name.
        // This test fails to compile if a case gains a free-text payload that is not one of these.
        let entries: [ActivityEntry] = [
            .state(.connected, address), .overrideIgnored(.showBanners), .count(1), .reread(.connect),
            .reread(.event), .streamSilent(address), .state(.notConnected(.tooOld), address), .badge(1),
            .icon(connected: true), .posted(ref), .postedSummary(1), .withdrawn(ref), .skipped(ref, .off),
            .load(address.rootURL, server: address), .explain(.connecting), .external(address.rootURL, server: address),
            .blocked(address.rootURL, server: address),
        ]
        for entry in entries {
            #expect(!entry.message.lowercased().contains("zebracorn"))
        }
        let mirror = Mirror(reflecting: CardRef(board: "alpha", card: "task-0001"))
        #expect(mirror.children.map(\.label) == ["board", "card"])
    }

    @Test func recorder() {
        let sink = RecordingLogSink()
        sink.write(.count(2))
        sink.write(.badge(nil))
        #expect(sink.messages == ["count 2", "badge none"])
    }
}
