import Foundation
import Testing

@testable import KabanCore

@Suite struct ClientTests {
    let clock = ManualClock()

    private func client(_ transport: FakeTransport, address: String = "http://127.0.0.1:4100") -> KabanClient {
        KabanClient(address: ServerAddress(parsing: address)!, transport: transport, clock: clock)
    }

    @Test func requestsAreBareGets() async throws {
        let transport = FakeTransport(clock: clock)
        transport.setBoards([("alpha", "Alpha")])
        let client = client(transport, address: "http://localhost:4999")
        _ = try await client.boards()
        _ = try await client.cards(board: "alpha")
        _ = await client.checkWebApp()
        _ = try await client.openEventStream()
        let requests = transport.requests
        #expect(requests.map(\.path) == ["/api/v1/boards", "/api/v1/boards/alpha/cards", "/", "/api/v1/events/stream"])
        for recorded in requests {
            let request = recorded.request
            #expect(request.httpMethod == "GET")
            #expect(request.httpBody == nil)
            #expect(request.httpBodyStream == nil)
            #expect(request.value(forHTTPHeaderField: "Origin") == nil)
            #expect(request.url?.host == "localhost")
            #expect(request.url?.port == 4999)
            #expect(request.url?.query == nil)
        }
        #expect(requests[3].request.value(forHTTPHeaderField: "Accept") == "text/event-stream")
    }

    @Test(arguments: [421, 403])
    func refusedAddress(status: Int) async {
        let transport = FakeTransport(clock: clock)
        transport.override("/api/v1/boards", .json(status, "{\"error\":\"x\"}"))
        transport.overrideStream(.json(status, "{\"error\":\"x\"}"))
        let client = client(transport)
        await #expect(throws: ClientError.refused(status)) { try await client.boards() }
        await #expect(throws: ClientError.refused(status)) { try await client.openEventStream() }
    }

    @Test func otherStatusesAndFailuresAreLost() async {
        let transport = FakeTransport(clock: clock)
        transport.override("/api/v1/boards", .json(503, "{}"))
        transport.overrideStream(.fail)
        let client = client(transport)
        await #expect(throws: ClientError.serverError(503)) { try await client.boards() }
        await #expect(throws: ClientError.unreachable) { try await client.openEventStream() }
        transport.override("/api/v1/boards", .fail)
        await #expect(throws: ClientError.unreachable) { try await client.boards() }
    }

    /// A 5xx answer to any of the app's own requests is a failed connection, never "not a Kaban server".
    @Test(arguments: [500, 502, 503, 504, 599])
    func serverErrorsAreFailedConnections(status: Int) async {
        let transport = FakeTransport(clock: clock)
        transport.setBoards([("alpha", "Alpha")])
        transport.override("/api/v1/boards", .json(status, "{}"))
        transport.override("/api/v1/boards/alpha/cards", .json(status, "{}"))
        transport.override("/", .body(status, "text/html", "<h1>error</h1>"))
        transport.overrideStream(.json(status, "{\"error\":\"x\"}"))
        let client = client(transport)
        await #expect(throws: ClientError.serverError(status)) { try await client.boards() }
        await #expect(throws: ClientError.serverError(status)) { try await client.cards(board: "alpha") }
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
        for status in [404, 418, 499, 600] {
            transport.override("/api/v1/boards", .json(status, "{}"))
            await #expect(throws: ClientError.badStatus(status)) { try await client.boards() }
            #expect(ConnectionSupervisor.immediateReason(ClientError.badStatus(status)) == .notKaban)
        }
        transport.overrideStream(.json(404, "{}"))
        await #expect(throws: ClientError.notKaban("stream status 404")) { try await client.openEventStream() }
        transport.override("/", .json(302, "{}"))
        #expect(await client.checkWebApp() == .notKaban)
    }

    @Test func notKabanAnswers() async {
        let transport = FakeTransport(clock: clock)
        transport.override("/api/v1/boards", .body(200, "text/html", "<html></html>"))
        transport.overrideStream(.body(200, "text/plain", "hello"))
        let client = client(transport)
        await #expect(throws: ClientError.notKaban("board list is not a JSON object with a boards list")) {
            try await client.boards()
        }
        await #expect(throws: ClientError.notKaban("stream content type is text/plain")) {
            try await client.openEventStream()
        }
    }

    @Test func heldRequestFailsAfterTenSeconds() async throws {
        let transport = FakeTransport(clock: clock)
        transport.override("/api/v1/boards", .hold)
        let client = client(transport)
        let outcome = Locked<(ClientError?, Duration?)>((nil, nil))
        let clock = clock
        let task = Task {
            do {
                _ = try await client.boards()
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
        #expect(Texts.explanation(.notKaban, address: .standard) == "http://127.0.0.1:4100 is not a Kaban server.")
    }
}

@Suite struct ActivityLogTests {
    let address = ServerAddress.standard
    let ref = CardRef(board: "alpha", card: "task-0007")

    @Test func formats() {
        let cases: [(ActivityEntry, LogCategory, String)] = [
            (.state(.connecting, address), .connection, "state connecting http://127.0.0.1:4100"),
            (.state(.connected, address), .connection, "state connected http://127.0.0.1:4100"),
            (
                .state(.notConnected(.unreachable), address), .connection,
                "state not-connected http://127.0.0.1:4100 unreachable"
            ),
            (
                .state(.notConnected(.notKaban), address), .connection,
                "state not-connected http://127.0.0.1:4100 not-kaban"
            ),
            (
                .state(.notConnected(.refused), address), .connection,
                "state not-connected http://127.0.0.1:4100 refused"
            ),
            (.overrideIgnored(.serverAddress), .connection, "override-ignored serverAddress"),
            (.count(4), .waiting, "count 4"),
            (.reread(.connect), .waiting, "reread connect"),
            (.reread(.newBoard), .waiting, "reread new-board"),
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
                .load(URL(string: "http://127.0.0.1:4100/boards/beta")!, server: .standard), .window,
                "load http://127.0.0.1:4100/boards/beta"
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

    @Test func noEntryTakesATitleOrBoardName() {
        // Every payload is a fixed word, a number, an address, a URL or a card reference (board key and card id).
        // This test fails to compile if a case gains a free-text payload that is not one of these.
        let entries: [ActivityEntry] = [
            .state(.connected, address), .overrideIgnored(.showBanners), .count(1), .reread(.connect), .badge(1),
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
