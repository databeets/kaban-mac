import Foundation
import Network
import Synchronization
import Testing

@testable import KabanCore

/// A small loopback HTTP server in the test process, answering like a Kaban server with the overview: the event
/// stream (with pings on request) and `GET /api/v1/overview?group=waiting-on-me&limit=500`, and nothing else.
final class LoopbackServer: @unchecked Sendable {
    struct Request: Sendable {
        let method: String
        let path: String
        let headers: [String: String]
        var at = Date()
    }

    private let queue = DispatchQueue(label: "loopback-server")
    private var listener: NWListener?
    private var streams: [NWConnection] = []
    private(set) var port: UInt16 = 0
    private let lock = NSLock()
    private var _requests: [Request] = []
    private var boards: [String: String] = [:]
    private var cards: [String: [(id: String, lane: String, revision: Int)]] = [:]
    private var lastEvent = 0
    private var overviewMissing = false
    private var redirects: [String: String] = [:]
    private var failingPaths: Set<String> = []
    private var _answeredFailure: [Date] = []
    private var _closedStreams = 0
    private var _floodSent = 0
    private var _burstSent = 0

    /// Answers this path with 503, recording when each such answer was sent.
    func fail(_ path: String) {
        lock.withLock { _ = failingPaths.insert(path) }
    }

    var failureTimes: [Date] {
        lock.withLock { _answeredFailure }
    }

    func redirect(_ path: String, to location: String) {
        lock.withLock { redirects[path] = location }
    }

    var requests: [Request] {
        lock.withLock { _requests }
    }

    func setBoards(_ list: [(String, String)]) {
        lock.withLock { boards = Dictionary(list, uniquingKeysWith: { first, _ in first }) }
    }

    /// Answers the overview with 404, as a Kaban server from before the overview does.
    func dropOverview(_ missing: Bool) {
        lock.withLock { overviewMissing = missing }
    }

    func setCards(_ board: String, _ list: [(id: String, lane: String, revision: Int)]) {
        lock.withLock { cards[board] = list }
    }

    func start(port wanted: UInt16 = 0) async throws {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(
            host: "127.0.0.1", port: NWEndpoint.Port(rawValue: wanted) ?? .any)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        let ready = Locked<Bool>(false)
        listener.stateUpdateHandler = { state in
            if case .ready = state { ready.withLock { $0 = true } }
        }
        listener.start(queue: queue)
        self.listener = listener
        _ = await eventually { ready.withLock { $0 } }
        port = listener.port?.rawValue ?? 0
    }

    func stop() {
        queue.sync {
            listener?.cancel()
            listener = nil
            for stream in streams { stream.cancel() }
            streams = []
        }
    }

    func closeStreams() {
        queue.sync {
            for stream in streams { stream.cancel() }
            streams = []
        }
    }

    var openStreams: Int {
        queue.sync { streams.count }
    }

    /// How many event streams the client has closed.
    var closedStreams: Int {
        lock.withLock { _closedStreams }
    }

    /// How many bytes `flood` has handed to the network so far.
    var floodSent: Int {
        lock.withLock { _floodSent }
    }

    /// Sends `piece` on the first open stream `times` times, each after the one before has been taken by the
    /// network, until the client closes the connection.
    func flood(_ piece: Data, times: Int) {
        queue.async {
            guard let stream = self.streams.first else { return }
            self.floodNext(stream, piece, left: times)
        }
    }

    private func floodNext(_ stream: NWConnection, _ piece: Data, left: Int) {
        guard left > 0 else { return }
        stream.send(
            content: piece,
            completion: .contentProcessed { [weak self] error in
                guard let self, error == nil else { return }
                self.lock.withLock { self._floodSent += piece.count }
                self.floodNext(stream, piece, left: left - 1)
            })
    }

    /// How many pieces `burst` has handed to the network so far.
    var burstSent: Int {
        lock.withLock { _burstSent }
    }

    /// Sends each piece as its own write on the first open stream, each after the one before has been taken by the
    /// network, as a server writing one event at a time does.
    func burst(_ pieces: [Data]) {
        queue.async {
            guard let stream = self.streams.first else { return }
            self.burstNext(stream, pieces[...])
        }
    }

    private func burstNext(_ stream: NWConnection, _ pieces: ArraySlice<Data>) {
        guard let piece = pieces.first else { return }
        stream.send(
            content: piece,
            completion: .contentProcessed { [weak self] error in
                guard let self, error == nil else { return }
                self.lock.withLock { self._burstSent += 1 }
                self.burstNext(stream, pieces.dropFirst())
            })
    }

    /// Notices when the client closes a stream: the client sends nothing on it, so any end of input is a close.
    private func watchForClose(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] _, _, done, error in
            guard let self else { return }
            if done || error != nil {
                self.lock.withLock { self._closedStreams += 1 }
            } else {
                self.watchForClose(connection)
            }
        }
    }

    /// Sends raw bytes on every open stream.
    func sendToStreams(_ data: Data) {
        queue.sync {
            for stream in streams { stream.send(content: data, completion: .contentProcessed { _ in }) }
        }
    }

    /// Moves a card and sends its `card.moved` event, with the next event id.
    func moveWithEvent(_ board: String, _ id: String, to lane: String) {
        let (revision, event): (Int, Int) = lock.withLock {
            lastEvent += 1
            var list = cards[board] ?? []
            guard let index = list.firstIndex(where: { $0.id == id }) else { return (0, lastEvent) }
            list[index].lane = lane
            list[index].revision += 1
            cards[board] = list
            return (list[index].revision, lastEvent)
        }
        let text =
            "event: card.moved\nid: \(eventID(event))\ndata: {\"board\":\"\(board)\",\"card\":\"\(id)\",\"lane\":\"\(lane)\",\"from\":\"inbox\",\"revision\":\(revision)}\n\n"
        sendToStreams(Data(text.utf8))
    }

    func sendPing() {
        sendToStreams(Data("event: stream.ping\ndata: {}\n\n".utf8))
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(connection, buffer: Data())
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
                self.handle(head, connection)
                return
            }
            if done || error != nil {
                connection.cancel()
                return
            }
            self.receive(connection, buffer: buffer)
        }
    }

    private func handle(_ head: String, _ connection: NWConnection) {
        let lines = head.components(separatedBy: "\r\n")
        let parts = lines[0].split(separator: " ")
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(
                in: .whitespaces)
        }
        let request = Request(method: String(parts[0]), path: String(parts[1]), headers: headers)
        lock.withLock { _requests.append(request) }
        if let location = lock.withLock({ redirects[request.path] }) {
            let text = "HTTP/1.1 302 Found\r\nLocation: \(location)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            connection.send(
                content: Data(text.utf8), isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
            return
        }
        if lock.withLock({ failingPaths.contains(request.path) }) {
            let text =
                "HTTP/1.1 503 X\r\nContent-Type: application/json\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}"
            connection.send(
                content: Data(text.utf8), isComplete: true,
                completion: .contentProcessed { [weak self] _ in
                    self?.lock.withLock { self?._answeredFailure.append(Date()) }
                    connection.cancel()
                })
            return
        }
        if request.path == "/api/v1/events/stream" {
            let text =
                "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-cache\r\n\r\n: hello\n\n"
            connection.send(content: Data(text.utf8), completion: .contentProcessed { _ in })
            streams.append(connection)
            watchForClose(connection)
            return
        }
        let (status, body) = answer(request.path)
        let text =
            "HTTP/1.1 \(status) X\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        connection.send(
            content: Data(text.utf8), isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
    }

    /// The default workflow's gates, with their names.
    private static let gates = ["approve": "Approve", "verify": "Verify", "needs-input": "Needs input"]

    private func answer(_ path: String) -> (Int, String) {
        lock.withLock {
            guard path == overviewTarget, !overviewMissing else { return (404, "{\"error\":\"not found\"}") }
            var items: [String] = []
            for key in boards.keys.sorted() {
                for card in cards[key] ?? [] {
                    guard let laneName = LoopbackServer.gates[card.lane] else { continue }
                    items.append(
                        "{\"card\":{\"id\":\"\(card.id)\",\"board\":\"\(key)\",\"title\":\"T\",\"lane\":\"\(card.lane)\","
                            + "\"lane_revision\":\(card.revision),\"open_questions\":[]},\"board_name\":\"\(boards[key]!)\","
                            + "\"lane_name\":\"\(laneName)\",\"lane_entered\":\"2026-11-28T10:00:00Z\",\"reasons\":[]}")
                }
            }
            let last = lastEvent == 0 ? "null" : "\"\(eventID(lastEvent))\""
            return (
                200,
                "{\"at\":\"2026-11-28T10:00:00Z\",\"last_event\":\(last),\"groups\":[{\"group\":\"waiting-on-me\","
                    + "\"count\":\(items.count),\"entries\":[\(items.joined(separator: ","))]}]}"
            )
        }
    }
}

@Suite(.serialized) struct IntegrationTests {
    @Test(.timeLimit(.minutes(1))) func realClientAgainstALoopbackServer() async throws {
        let server = LoopbackServer()
        server.setBoards([("alpha", "Alpha")])
        server.setCards("alpha", [("task-0001", "inbox", 1), ("task-0002", "verify", 1)])
        try await server.start()
        let port = server.port
        let address = try #require(ServerAddress(parsing: "http://localhost:\(port)"))
        let log = RecordingLogSink()
        let last = Locked<ConnectionSnapshot?>(nil)
        let clock = SystemClock()
        let transport = URLSessionTransport()
        let supervisor = ConnectionSupervisor(
            address: address, clock: clock, log: log,
            makeClient: { KabanClient(address: $0, transport: transport, clock: clock) },
            onSnapshot: { snapshot in last.withLock { $0 = snapshot } }, onBanners: { _, _ in })
        await supervisor.start()

        func wait(_ condition: @escaping @Sendable () -> Bool, seconds: Double) async -> Bool {
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline {
                if condition() { return true }
                try? await Task.sleep(for: .milliseconds(20))
            }
            return condition()
        }

        // Connects and counts.
        #expect(await wait({ last.withLock { $0?.phase == .connected && $0?.count == 1 } }, seconds: 5))
        let first = server.requests
        #expect(first.map(\.path) == ["/api/v1/events/stream", overviewTarget])
        for request in first {
            #expect(request.method == "GET")
            #expect(request.headers["host"] == "localhost:\(port)")
            #expect(request.headers["origin"] == nil)
            #expect(request.headers["content-length"] == nil)
            #expect(request.headers["authorization"] == nil)
        }
        // Pings keep the stream and call for no read.
        server.sendPing()

        // Follows a move within two seconds.
        let movedAt = Date()
        server.moveWithEvent("alpha", "task-0001", to: "approve")
        #expect(await wait({ last.withLock { $0?.count == 2 } }, seconds: 2))
        #expect(Date().timeIntervalSince(movedAt) < 2)
        #expect(server.requests.filter { $0.path == overviewTarget }.count == 2)

        // Survives the server closing the stream: reconnects and reads again.
        let before = server.requests.count
        let closedAt = Date()
        server.closeStreams()
        #expect(await wait({ last.withLock { $0?.phase != .connected } }, seconds: 2))
        #expect(Date().timeIntervalSince(closedAt) < 2)
        #expect(
            await wait({ server.requests.count >= before + 2 && last.withLock { $0?.phase == .connected } }, seconds: 5)
        )
        #expect(log.messages.filter { $0 == "reread connect" }.count == 2)

        // Recounts after the server comes back with changed cards.
        server.stop()
        #expect(await wait({ last.withLock { $0?.phase == .connecting } }, seconds: 3))
        server.setCards(
            "alpha", [("task-0001", "archive", 3), ("task-0002", "verify", 1), ("task-0003", "needs-input", 2)])
        try await server.start(port: port)
        #expect(await wait({ last.withLock { $0?.phase == .connected && $0?.count == 2 } }, seconds: 12))
        #expect(last.withLock { $0?.waiting.map(\.ref.card) } == ["task-0003", "task-0002"])
        #expect(last.withLock { $0?.waiting.map(\.laneName) } == ["Needs input", "Verify"])
        #expect(!server.requests.contains { $0.path.hasPrefix("/api/v1/boards") })

        await supervisor.stop()
        server.stop()
    }

    /// A server answering 404 at the overview after its stream opened is too old (spec `server-connection`,
    /// "Server without the overview").
    @Test(.timeLimit(.minutes(1))) func olderServerIsTooOld() async throws {
        let server = LoopbackServer()
        server.setBoards([("alpha", "Alpha")])
        server.dropOverview(true)
        try await server.start()
        let address = try #require(ServerAddress(parsing: "http://127.0.0.1:\(server.port)"))
        let log = RecordingLogSink()
        let last = Locked<ConnectionSnapshot?>(nil)
        let clock = SystemClock()
        let transport = URLSessionTransport()
        let supervisor = ConnectionSupervisor(
            address: address, clock: clock, log: log,
            makeClient: { KabanClient(address: $0, transport: transport, clock: clock) },
            onSnapshot: { snapshot in last.withLock { $0 = snapshot } }, onBanners: { _, _ in })
        await supervisor.start()
        let started = Date()
        _ = try await waitUntil(seconds: 3) { last.withLock { $0?.phase == .notConnected(.tooOld) } }
        #expect(last.withLock { $0?.phase } == .notConnected(.tooOld))
        #expect(Date().timeIntervalSince(started) < 2)
        #expect(log.messages.contains("state not-connected \(address) too-old"))
        #expect(
            last.withLock { $0?.statusLine }
                == "Not connected: the Kaban server at \(address) is too old for this app")
        // An updated server is picked up on the next retry.
        server.dropOverview(false)
        _ = try await waitUntil(seconds: 4) { last.withLock { $0?.phase == .connected } }
        #expect(last.withLock { $0?.phase } == .connected)
        #expect(!server.requests.contains { $0.path.hasPrefix("/api/v1/boards") })
        await supervisor.stop()
        server.stop()
    }

    @Test(.timeLimit(.minutes(1))) func redirectsAreNeverFollowed() async throws {
        let other = LoopbackServer()
        other.setBoards([("alpha", "Alpha")])
        try await other.start()
        let server = LoopbackServer()
        for path in [overviewTarget, "/api/v1/events/stream", "/"] {
            server.redirect(path, to: "http://127.0.0.1:\(other.port)\(path)")
        }
        try await server.start()
        let address = try #require(ServerAddress(parsing: "http://127.0.0.1:\(server.port)"))
        let client = KabanClient(address: address, transport: URLSessionTransport(), clock: SystemClock())

        await #expect(throws: ClientError.notKaban("redirect (302), which the app never follows")) {
            try await client.overview()
        }
        await #expect(throws: ClientError.notKaban("redirect (302), which the app never follows")) {
            try await client.openEventStream()
        }
        #expect(await client.checkWebApp() == .notKaban)
        #expect(server.requests.count == 3)
        #expect(other.requests.isEmpty)
        server.stop()
        other.stop()
    }

    /// Spec `server-connection`, "Redirected board list": the app never asks for the board list, so a redirect
    /// there is never seen, and nothing reaches the other server.
    @Test(.timeLimit(.minutes(1))) func redirectedBoardList() async throws {
        let other = LoopbackServer()
        other.setBoards([("alpha", "Alpha")])
        try await other.start()
        let server = LoopbackServer()
        server.setBoards([("alpha", "Alpha")])
        server.setCards("alpha", [("task-0001", "approve", 1)])
        server.redirect("/api/v1/boards", to: "http://127.0.0.1:\(other.port)/api/v1/boards")
        try await server.start()
        let address = try #require(ServerAddress(parsing: "http://127.0.0.1:\(server.port)"))
        let last = Locked<ConnectionSnapshot?>(nil)
        let clock = SystemClock()
        let transport = URLSessionTransport()
        let supervisor = ConnectionSupervisor(
            address: address, clock: clock, log: RecordingLogSink(),
            makeClient: { KabanClient(address: $0, transport: transport, clock: clock) },
            onSnapshot: { snapshot in last.withLock { $0 = snapshot } }, onBanners: { _, _ in })
        await supervisor.start()
        _ = try await waitUntil(seconds: 5) { last.withLock { $0?.phase == .connected } }
        #expect(last.withLock { $0?.statusLine } == "Connected to \(address) · 1 waiting")
        try await Task.sleep(for: .seconds(1))
        #expect(!server.requests.contains { $0.path.hasPrefix("/api/v1/boards") })
        #expect(other.requests.isEmpty)
        await supervisor.stop()
        server.stop()
        other.stop()
    }

    /// The real stream reader (`URLSessionTransport` and `EventStream`) refuses a line one byte over the limit that
    /// arrives with no line end (spec `server-connection`, "Line over the limit").
    @Test(.timeLimit(.minutes(1))) func realReaderRefusesALineOverTheLimit() async throws {
        let server = LoopbackServer()
        try await server.start()
        let address = try #require(ServerAddress(parsing: "http://127.0.0.1:\(server.port)"))
        let client = KabanClient(address: address, transport: URLSessionTransport(), clock: SystemClock())
        let stream = try await client.openEventStream()
        let line = Data(("data: " + String(repeating: "x", count: SSEParser.lineLimit + 1 - 6)).utf8)
        #expect(line.count == 1_048_577)
        let sentAt = Date()
        server.sendToStreams(line)
        await #expect(throws: StreamLineTooLong.self) { try await stream.run(onMessage: { _ in }) }
        #expect(Date().timeIntervalSince(sentAt) < 2)
        server.stop()
    }

    /// Waits, in real time, until a condition holds or the seconds have passed.
    private func waitUntil(seconds: Double, _ condition: () -> Bool) async throws -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline, !condition() { try await Task.sleep(for: .milliseconds(20)) }
        return condition()
    }

    /// After a line over the limit the connection is closed at once, even while the stream is still held, so a
    /// server that keeps sending fills no buffer.
    @Test(.timeLimit(.minutes(1))) func realReaderClosesTheConnectionOnALongLine() async throws {
        let server = LoopbackServer()
        try await server.start()
        let address = try #require(ServerAddress(parsing: "http://127.0.0.1:\(server.port)"))
        let client = KabanClient(address: address, transport: URLSessionTransport(), clock: SystemClock())
        let stream = try await client.openEventStream()
        server.sendToStreams(Data(("data: " + String(repeating: "x", count: SSEParser.lineLimit + 1 - 6)).utf8))
        await #expect(throws: StreamLineTooLong.self) { try await stream.run(onMessage: { _ in }) }
        // The stream is still held here, as a caller may hold it.
        let closed = try await waitUntil(seconds: 2) { server.closedStreams == 1 }
        #expect(closed)
        withExtendedLifetime(stream) {}
        server.stop()
    }

    /// While nobody reads the stream and the server keeps sending, the transport buffers at most its limit, then
    /// closes the connection; the reader gets what was buffered and then a failure.
    @Test(.timeLimit(.minutes(1))) func realReaderBoundsWhatWaitsToBeRead() async throws {
        let server = LoopbackServer()
        try await server.start()
        let address = try #require(ServerAddress(parsing: "http://127.0.0.1:\(server.port)"))
        let client = KabanClient(address: address, transport: URLSessionTransport(), clock: SystemClock())
        let stream = try await client.openEventStream()
        // 1 MiB of comment lines of 1 KiB each, 256 times over: valid stream content, nothing for the reader to act on.
        let line = ": " + String(repeating: "x", count: 1021) + "\n"
        let piece = Data(String(repeating: line, count: 1024).utf8)
        #expect(piece.count == 1_048_576)
        server.flood(piece, times: 256)
        let closed = try await waitUntil(seconds: 10) { server.closedStreams == 1 }
        #expect(closed)
        // The limit (8 MiB) plus what the operating system's socket buffers and URLSession hold on the way.
        #expect(server.floodSent < 64 * 1_048_576, "the server could send \(server.floodSent) bytes")
        await #expect(throws: (any Error).self) { try await stream.run(onMessage: { _ in }) }
        server.stop()
    }

    /// One `card.moved` event of about 150 bytes, with its own id.
    private func moveEvent(_ revision: Int, lane: String = "verify") -> Data {
        Data(
            ("id: \(eventID(revision))\nevent: card.moved\ndata: {\"board\":\"alpha\",\"card\":\"task-0001\","
                + "\"lane\":\"\(lane)\",\"from\":\"inbox\",\"revision\":\(revision)}\n\n").utf8)
    }

    /// The buffer's bound is in bytes, not in pieces: thousands of small events, each its own write, waiting for a
    /// reader slower than the sender, are far below 8 MiB and keep the connection.
    @Test(.timeLimit(.minutes(1))) func realReaderKeepsTheConnectionThroughABurstOfSmallEvents() async throws {
        let server = LoopbackServer()
        try await server.start()
        let address = try #require(ServerAddress(parsing: "http://127.0.0.1:\(server.port)"))
        let client = KabanClient(address: address, transport: URLSessionTransport(), clock: SystemClock())
        let stream = try await client.openEventStream()
        let count = 5_000
        let received = Locked(0)
        let failed = Locked(false)
        let reader = Task {
            do {
                try await stream.run(onMessage: { _ in
                    received.withLock { $0 += 1 }
                    try? await Task.sleep(for: .microseconds(200))
                })
            } catch {
                failed.withLock { $0 = true }
            }
        }
        server.burst((1...count).map { moveEvent($0) })
        _ = try await waitUntil(seconds: 40) { received.withLock { $0 } == count || failed.withLock { $0 } }
        #expect(received.withLock { $0 } == count)
        #expect(!failed.withLock { $0 })
        #expect(server.closedStreams == 0)
        reader.cancel()
        server.stop()
    }

    /// The same through the supervisor: a burst of small events stays on one connection, with no `state` entry.
    @Test(.timeLimit(.minutes(1))) func burstOfSmallEventsStaysOnOneConnection() async throws {
        let server = LoopbackServer()
        server.setBoards([("alpha", "Alpha")])
        server.setCards("alpha", [("task-0001", "inbox", 1)])
        try await server.start()
        let address = try #require(ServerAddress(parsing: "http://127.0.0.1:\(server.port)"))
        let log = RecordingLogSink()
        let connected = Locked<Bool>(false)
        let clock = SystemClock()
        let transport = URLSessionTransport()
        let supervisor = ConnectionSupervisor(
            address: address, clock: clock, log: log,
            makeClient: { KabanClient(address: $0, transport: transport, clock: clock) },
            onSnapshot: { snapshot in connected.withLock { $0 = snapshot.phase == .connected } }, onBanners: { _, _ in }
        )
        await supervisor.start()
        _ = try await waitUntil(seconds: 4) { connected.withLock { $0 } }
        let states = log.messages.filter { $0.hasPrefix("state") }.count
        // 3000 moves between verify and implement, ending in verify at revision 3001.
        let count = 3_000
        server.burst((1...count).map { moveEvent($0 + 1, lane: $0 % 2 == 1 ? "verify" : "implement") })
        _ = try await waitUntil(seconds: 20) { server.burstSent == count }
        #expect(server.burstSent == count)
        // Time for the supervisor to take the last events, or to have lost the stream and connected again.
        try await Task.sleep(for: .seconds(2))
        #expect(log.messages.filter { $0.hasPrefix("state") }.count == states)
        #expect(server.requests.filter { $0.path == "/api/v1/events/stream" }.count == 1)
        #expect(server.closedStreams == 0)
        await supervisor.stop()
        server.stop()
    }

    /// The same through the supervisor: logged, the stream closed, and a new stream and full read follow.
    @Test(.timeLimit(.minutes(1))) func lineOverTheLimitReconnectsWithTheRealReader() async throws {
        let server = LoopbackServer()
        server.setBoards([("alpha", "Alpha")])
        try await server.start()
        let address = try #require(ServerAddress(parsing: "http://127.0.0.1:\(server.port)"))
        let log = RecordingLogSink()
        let connected = Locked<Bool>(false)
        let clock = SystemClock()
        let transport = URLSessionTransport()
        let supervisor = ConnectionSupervisor(
            address: address, clock: clock, log: log,
            makeClient: { KabanClient(address: $0, transport: transport, clock: clock) },
            onSnapshot: { snapshot in connected.withLock { $0 = snapshot.phase == .connected } }, onBanners: { _, _ in }
        )
        await supervisor.start()
        _ = await eventually { connected.withLock { $0 } }
        let before = server.requests.count
        let sentAt = Date()
        server.sendToStreams(Data(("data: " + String(repeating: "x", count: SSEParser.lineLimit + 1 - 6)).utf8))
        let deadline = Date().addingTimeInterval(4)
        while Date() < deadline, !log.messages.contains("stream-line-too-long \(address)") {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(log.messages.contains("stream-line-too-long \(address)"))
        #expect(Date().timeIntervalSince(sentAt) < 2)
        let reconnectBy = Date().addingTimeInterval(4)
        while Date() < reconnectBy, server.requests.dropFirst(before).filter({ $0.path == overviewTarget }).isEmpty {
            try await Task.sleep(for: .milliseconds(20))
        }
        let after = server.requests.dropFirst(before).map(\.path)
        #expect(after.prefix(2) == ["/api/v1/events/stream", overviewTarget])
        await supervisor.stop()
        server.stop()
    }

    /// Real time, real `URLSession`: how long after a failed attempt's 503 the next stream request arrives, for the
    /// first delays of the schedule (1, 2, 4 and 8 seconds). Spec `server-connection`, "Retry timing": from 0.1 s early
    /// to 0.5 s late.
    @Test(.timeLimit(.minutes(1))) func retryDelayCountsFromTheFailureInRealTime() async throws {
        let server = LoopbackServer()
        server.setBoards([("alpha", "Alpha")])
        server.fail(overviewTarget)
        try await server.start()
        let address = try #require(ServerAddress(parsing: "http://127.0.0.1:\(server.port)"))
        let clock = SystemClock()
        let transport = URLSessionTransport()
        let supervisor = ConnectionSupervisor(
            address: address, clock: clock, log: RecordingLogSink(),
            makeClient: { KabanClient(address: $0, transport: transport, clock: clock) },
            onSnapshot: { _ in }, onBanners: { _, _ in })
        await supervisor.start()
        try await Task.sleep(for: .seconds(17))
        await supervisor.stop()
        let streams = server.requests.filter { $0.path == "/api/v1/events/stream" }.map(\.at)
        let failures = server.failureTimes
        #expect(streams.count >= 4)
        var late: [Double] = []
        for (index, failure) in failures.prefix(4).enumerated() where index + 1 < streams.count {
            let expected = [1.0, 2.0, 4.0, 8.0][index]
            late.append(streams[index + 1].timeIntervalSince(failure) - expected)
        }
        #expect(late.count == 4)
        for value in late { #expect(value > -0.1 && value < 0.5, "next stream request \(value) s after the delay") }
        print("RETRY-LATENESS seconds after each delay: \(late.map { String(format: "%.3f", $0) })")
        let attempt = zip(failures, streams).map { $0.timeIntervalSince($1) }
        print("RETRY-ATTEMPT seconds from stream request to 503: \(attempt.map { String(format: "%.3f", $0) })")
        server.stop()
    }
}
