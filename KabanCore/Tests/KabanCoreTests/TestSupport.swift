import Foundation
import Synchronization

@testable import KabanCore

/// A clock that moves only when a test advances it.
final class ManualClock: KabanClock {
    private struct Sleeper {
        let id: Int
        let deadline: Duration
        let continuation: CheckedContinuation<Void, any Error>
    }

    private struct State {
        var now: Duration = .zero
        var nextID = 0
        var sleepers: [Sleeper] = []
        var cancelled: Set<Int> = []
    }

    private let state = Mutex(State())

    func now() -> Duration {
        state.withLock { $0.now }
    }

    var sleeperCount: Int {
        state.withLock { $0.sleepers.count }
    }

    func sleep(for duration: Duration) async throws {
        let id = state.withLock { s -> Int in
            s.nextID += 1
            return s.nextID
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let resumeNow: Bool? = state.withLock { s in
                    if s.cancelled.remove(id) != nil { return false }
                    if duration <= .zero { return true }
                    s.sleepers.append(Sleeper(id: id, deadline: s.now + duration, continuation: continuation))
                    return nil
                }
                switch resumeNow {
                case true?: continuation.resume()
                case false?: continuation.resume(throwing: CancellationError())
                case nil: break
                }
            }
        } onCancel: {
            let sleeper: Sleeper? = state.withLock { s in
                if let index = s.sleepers.firstIndex(where: { $0.id == id }) {
                    return s.sleepers.remove(at: index)
                }
                s.cancelled.insert(id)
                return nil
            }
            sleeper?.continuation.resume(throwing: CancellationError())
        }
    }

    /// Moves time forward, waking sleepers in deadline order and letting woken tasks run after each step.
    func advance(by duration: Duration) async {
        let target = now() + duration
        while true {
            let due: [Sleeper] = state.withLock { s in
                guard let next = s.sleepers.map(\.deadline).min(), next <= target else { return [] }
                s.now = max(s.now, next)
                let ready = s.sleepers.filter { $0.deadline <= next }
                s.sleepers.removeAll { $0.deadline <= next }
                return ready
            }
            if due.isEmpty { break }
            for sleeper in due { sleeper.continuation.resume() }
            await settle()
        }
        state.withLock { $0.now = max($0.now, target) }
        await settle()
    }

    /// Moves time forward at once, as across a sleep of the Mac: every sleeper due by then wakes at the new time,
    /// not at its own deadline.
    func jump(by duration: Duration) async {
        let due: [Sleeper] = state.withLock { s in
            s.now += duration
            let ready = s.sleepers.filter { $0.deadline <= s.now }
            s.sleepers.removeAll { $0.deadline <= s.now }
            return ready
        }
        for sleeper in due { sleeper.continuation.resume() }
        await settle()
    }

    /// Advances in small steps, so that work started by woken tasks gets its own timers in order.
    func advance(by duration: Duration, step: Duration) async {
        var left = duration
        while left > .zero {
            let next = min(step, left)
            await advance(by: next)
            left -= next
        }
    }
}

/// Lets other tasks run: a few yields and a short real sleep.
func settle() async {
    for _ in 0..<10 { await Task.yield() }
    try? await Task.sleep(for: .milliseconds(3))
    for _ in 0..<10 { await Task.yield() }
}

/// Waits, in real time, until a condition holds; fails the wait after two seconds.
@discardableResult
func eventually(_ condition: @Sendable () async -> Bool) async -> Bool {
    for _ in 0..<400 {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return await condition()
}

/// The overview request, path and query, as the app sends it and the fakes match it.
let overviewTarget = "/api/v1/overview?group=waiting-on-me&limit=500"
let streamPath = "/api/v1/events/stream"

/// An event id in the server's form, `<13 digits>-<6 digits>`; `eventID(n)` sorts in the order of `n`.
func eventID(_ number: Int) -> String {
    String(format: "1764324000000-%06d", number)
}

/// A scriptable Kaban server in memory: boards with their gate lanes, cards, an event counter, and the overview
/// computed from them when it is asked. Answers by path and query, holds requests, and records each with the
/// clock's time.
final class FakeTransport: HTTPTransport {
    enum Answer: Sendable {
        case json(Int, String)
        case body(Int, String, String)  // status, content type, body
        case fail
        case hold
    }

    struct Recorded: Sendable {
        let request: URLRequest
        let at: Duration
        /// The path with its query, if any: what the app asked for.
        var path: String {
            guard let url = request.url else { return "" }
            return url.path + (url.query.map { "?" + $0 } ?? "")
        }
    }

    /// The default workflow's gate lanes, with their display names.
    static let defaultGates: [String: String] = [
        "approve": "Approve", "verify": "Verify", "needs-input": "Needs input",
    ]
    /// The `document-review` example's one gate.
    static let documentReviewGates: [String: String] = ["awaiting-decision": "Awaiting decision"]

    struct Board: Sendable {
        var name: String
        var gates: [String: String]
    }

    struct Card: Sendable {
        var board: String
        var id: String
        var title: String
        var lane: Lane
        var laneRevision: Int
        /// `nil` leaves the key out of the overview's card.
        var openQuestions: [String]?
        /// When it entered its lane, as a sequence number: the overview lists the oldest first.
        var entered: Int
    }

    private struct State {
        var boards: [String: Board] = [:]
        /// By `<board>/<id>`.
        var cards: [String: Card] = [:]
        var nextEntered = 0
        var lastEvent = 0
        var overrides: [String: Answer] = [:]
        var streamAnswer: Answer?
        var streams: [Int: ByteChunks.Continuation] = [:]
        var nextStream = 0
        var requests: [Recorded] = []
        var readDelay: [String: Duration] = [:]
        var holdStreamHeaders: Duration?
        var gated: Set<String> = []
        var gateWaiters: [CheckedContinuation<Void, Never>] = []
        var openReads = 0
        var mostOpenReads = 0
        /// Streams whose end the transport has seen, whether or not the reader has reached it.
        var endedStreams: Set<Int> = []
        var endStreamsAtOpen = false
        var answerWhenSent = false
    }

    private let state = Mutex(State())
    let clock: any KabanClock

    init(clock: any KabanClock) {
        self.clock = clock
    }

    // Scripting: data

    /// Boards with the default workflow.
    func setBoards(_ boards: [(String, String)]) {
        for (key, name) in boards { setBoard(key, name) }
    }

    func setBoard(_ key: String, _ name: String, gates: [String: String] = FakeTransport.defaultGates) {
        state.withLock { $0.boards[key] = Board(name: name, gates: gates) }
    }

    /// Deletes a board and its cards.
    func removeBoard(_ key: String) {
        state.withLock { s in
            s.boards[key] = nil
            s.cards = s.cards.filter { $0.value.board != key }
        }
    }

    /// Replaces the whole data with none, as a server started on a fresh data directory: no boards, no cards, and
    /// no event yet (`last_event` is `null`).
    func replaceData() {
        state.withLock { s in
            s.boards = [:]
            s.cards = [:]
            s.lastEvent = 0
        }
    }

    /// Replaces a board's cards; a board not set yet gets the default workflow and its key as its name.
    func setCards(_ board: String, _ cards: [(id: String, lane: Lane, revision: Int)], title: String = "Title") {
        state.withLock { s in
            if s.boards[board] == nil { s.boards[board] = Board(name: board, gates: FakeTransport.defaultGates) }
            s.cards = s.cards.filter { $0.value.board != board }
            for card in cards {
                s.nextEntered += 1
                s.cards["\(board)/\(card.id)"] = Card(
                    board: board, id: card.id, title: "\(title) \(card.id)", lane: card.lane,
                    laneRevision: card.revision, openQuestions: nil, entered: s.nextEntered)
            }
        }
    }

    /// Changes one card's lane on the server without an event (a new card when unknown); returns its new
    /// `lane_revision`.
    @discardableResult
    func move(_ board: String, _ id: String, to lane: Lane) -> Int {
        state.withLock { s in
            s.nextEntered += 1
            let key = "\(board)/\(id)"
            if var card = s.cards[key] {
                card.lane = lane
                card.laneRevision += 1
                card.entered = s.nextEntered
                s.cards[key] = card
                return card.laneRevision
            }
            if s.boards[board] == nil { s.boards[board] = Board(name: board, gates: FakeTransport.defaultGates) }
            s.cards[key] = Card(
                board: board, id: id, title: "Title \(id)", lane: lane, laneRevision: 1, openQuestions: nil,
                entered: s.nextEntered)
            return 1
        }
    }

    /// Sets a card's open questions (`nil` leaves the key out), without an event.
    func setQuestions(_ board: String, _ id: String, _ questions: [String]?) {
        state.withLock { $0.cards["\(board)/\(id)"]?.openQuestions = questions }
    }

    func setTitle(_ board: String, _ id: String, _ title: String) {
        state.withLock { $0.cards["\(board)/\(id)"]?.title = title }
    }

    // Scripting: the stream

    /// Moves a card and sends the matching `card.moved` event on every open stream.
    func moveWithEvent(_ board: String, _ id: String, to lane: Lane) {
        let revision = move(board, id, to: lane)
        sendEvent(
            data: "{\"board\":\"\(board)\",\"card\":\"\(id)\",\"lane\":\"\(lane.rawValue)\",\"revision\":\(revision)}")
    }

    /// Sends an event with the next event id on every open stream; returns that id.
    @discardableResult
    func sendEvent(type: String = "card.moved", data: String = "{}") -> String {
        let id = nextEventID()
        send("id: \(id)\nevent: \(type)\ndata: \(data)\n\n")
        return id
    }

    /// Takes the next event id, as the server does when it changes something; the event text is the caller's.
    func nextEventID() -> String {
        eventID(
            state.withLock { s in
                s.lastEvent += 1
                return s.lastEvent
            })
    }

    /// The id the overview gives as `last_event`, or `nil` before the first event.
    var lastEventID: String? {
        let last = state.withLock { $0.lastEvent }
        return last == 0 ? nil : eventID(last)
    }

    func sendPing() {
        send("event: stream.ping\ndata: {}\n\n")
    }

    func send(_ text: String) {
        send(Array(text.utf8))
    }

    func send(_ bytes: [UInt8]) {
        let streams = state.withLock { $0.streams.values }
        for stream in streams { stream.yield(bytes) }
    }

    func closeStreams() {
        let streams = state.withLock { s -> [ByteChunks.Continuation] in
            let all = Array(s.streams.values)
            s.endedStreams.formUnion(s.streams.keys)
            s.streams = [:]
            return all
        }
        for stream in streams { stream.finish() }
    }

    // Scripting: answers

    /// Answers this path (with its query) so, or as the data says when `nil`.
    func override(_ path: String, _ answer: Answer?) {
        state.withLock { $0.overrides[path] = answer }
    }

    /// From now on every stream is closed by the server right after its headers, and the transport knows it, but
    /// the reader does not get to the end until the test closes the streams: the close is there, not yet read.
    func endStreamsAtOpen(_ on: Bool) {
        state.withLock { $0.endStreamsAtOpen = on }
    }

    func overrideStream(_ answer: Answer?) {
        state.withLock { $0.streamAnswer = answer }
    }

    func delayRead(_ path: String, _ delay: Duration?) {
        state.withLock { $0.readDelay[path] = delay }
    }

    /// Makes the overview when its answer is sent, after any delay, rather than when the request arrives: a
    /// server that takes its time to start, so its answer reflects what changed meanwhile.
    func answerWhenSent(_ on: Bool) {
        state.withLock { $0.answerWhenSent = on }
    }

    func holdStreamHeaders(_ delay: Duration?) {
        state.withLock { $0.holdStreamHeaders = delay }
    }

    /// Holds every answer for this path until `openGate`, even when the request is cancelled: a read that is slow
    /// to notice its cancellation.
    func gate(_ path: String) {
        state.withLock { _ = $0.gated.insert(path) }
    }

    func openGate() {
        let waiters = state.withLock { s -> [CheckedContinuation<Void, Never>] in
            s.gated = []
            defer { s.gateWaiters = [] }
            return s.gateWaiters
        }
        for waiter in waiters { waiter.resume() }
    }

    // Reading back

    var requests: [Recorded] {
        state.withLock { $0.requests }
    }

    var paths: [String] {
        requests.map(\.path)
    }

    /// The overview requests received so far.
    var overviewRequests: [Recorded] {
        requests.filter { $0.path == overviewTarget }
    }

    var openStreamCount: Int {
        state.withLock { $0.streams.count }
    }

    /// The most overview requests that were open at the same moment.
    var mostOpenReads: Int {
        state.withLock { $0.mostOpenReads }
    }

    func clearRequests() {
        state.withLock { $0.requests = [] }
    }

    /// The overview the server would answer now: every card in a gate lane of its board, oldest in its lane
    /// first, at most 500 listed, with the true count and the last event's id.
    func overviewBody() -> String {
        let (boards, cards, last) = state.withLock { ($0.boards, $0.cards, $0.lastEvent) }
        let waiting = cards.values.filter { boards[$0.board]?.gates[$0.lane.rawValue] != nil }
            .sorted { $0.entered < $1.entered }
        let entries: [[String: Any]] = waiting.prefix(500).map { card in
            var object: [String: Any] = [
                "id": card.id, "board": card.board, "title": card.title, "lane": card.lane.rawValue,
                "lane_revision": card.laneRevision, "revision": card.laneRevision, "comment_count": 0,
            ]
            if let questions = card.openQuestions { object["open_questions"] = questions }
            let board = boards[card.board]
            return [
                "card": object, "board_name": board?.name ?? card.board,
                "lane_name": board?.gates[card.lane.rawValue] ?? card.lane.rawValue,
                "lane_entered": "2026-11-28T10:00:00Z", "reasons": [] as [Any],
            ]
        }
        let answer: [String: Any] = [
            "at": "2026-11-28T10:00:00Z", "last_event": last == 0 ? NSNull() : eventID(last) as Any,
            "groups": [["group": "waiting-on-me", "count": waiting.count, "entries": entries]],
        ]
        let data = try! JSONSerialization.data(withJSONObject: answer, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    // HTTPTransport

    private func record(_ request: URLRequest) -> String {
        let recorded = Recorded(request: request, at: clock.now())
        state.withLock { $0.requests.append(recorded) }
        return recorded.path
    }

    func fetch(_ request: URLRequest) async throws -> (HTTPHead, Data) {
        let path = record(request)
        let isOverview = path == overviewTarget
        if isOverview {
            state.withLock { s in
                s.openReads += 1
                s.mostOpenReads = max(s.mostOpenReads, s.openReads)
            }
        }
        defer { if isOverview { state.withLock { $0.openReads -= 1 } } }
        // The answer is what the server holds when it is asked; a delay only holds it back (unless
        // `answerWhenSent`).
        let late = state.withLock { $0.answerWhenSent }
        var answer: Answer =
            state.withLock { $0.overrides[path] }
            ?? (isOverview ? .json(200, overviewBody()) : .json(404, "{\"error\":\"not found\"}"))
        if let delay = state.withLock({ $0.readDelay[path] }) {
            try await clock.sleep(for: delay)
        }
        await withCheckedContinuation { (waiter: CheckedContinuation<Void, Never>) in
            let held = state.withLock { s in
                guard s.gated.contains(path) else { return false }
                s.gateWaiters.append(waiter)
                return true
            }
            if !held { waiter.resume() }
        }
        if late, isOverview, state.withLock({ $0.overrides[path] }) == nil { answer = .json(200, overviewBody()) }
        return try await respond(answer)
    }

    private func respond(_ answer: Answer) async throws -> (HTTPHead, Data) {
        switch answer {
        case .json(let status, let body):
            return (HTTPHead(status: status, contentType: "application/json"), Data(body.utf8))
        case .body(let status, let type, let body):
            return (HTTPHead(status: status, contentType: type), Data(body.utf8))
        case .fail:
            throw URLError(.cannotConnectToHost)
        case .hold:
            try await clock.sleep(for: .seconds(100_000))
            throw URLError(.timedOut)
        }
    }

    func openStream(_ request: URLRequest) async throws -> (HTTPHead, StreamBody) {
        _ = record(request)
        if let hold = state.withLock({ $0.holdStreamHeaders }) {
            try await clock.sleep(for: hold)
        }
        if let answer = state.withLock({ $0.streamAnswer }) {
            let (head, data) = try await respond(answer)
            let (chunks, continuation) = ByteChunks.makeStream()
            continuation.yield(Array(data))
            continuation.finish()
            return (
                head, StreamBody(chunks: chunks, cancel: { continuation.finish() }, taken: { _ in }, ended: { true })
            )
        }
        let (chunks, continuation) = ByteChunks.makeStream()
        let id = state.withLock { s -> Int in
            s.nextStream += 1
            s.streams[s.nextStream] = continuation
            if s.endStreamsAtOpen { s.endedStreams.insert(s.nextStream) }
            return s.nextStream
        }
        let ended: @Sendable () -> Bool = { [weak self] in
            self?.state.withLock { $0.endedStreams.contains(id) } ?? true
        }
        continuation.onTermination = { [weak self] _ in
            self?.state.withLock { _ = $0.streams.removeValue(forKey: id) }
        }
        // Cancelling closes the stream, as the real transport's cancelled task does.
        return (
            HTTPHead(status: 200, contentType: "text/event-stream; charset=utf-8"),
            StreamBody(chunks: chunks, cancel: { continuation.finish() }, taken: { _ in }, ended: ended)
        )
    }
}

/// A shareable lock around a value.
final class Locked<Value: Sendable>: Sendable {
    private let mutex: Mutex<Value>

    init(_ value: Value) {
        mutex = Mutex(value)
    }

    func withLock<R: Sendable>(_ body: (inout Value) -> R) -> R {
        mutex.withLock { body(&$0) }
    }
}

/// A supervisor on a fake server and a manual clock, with everything it publishes recorded.
final class Harness: Sendable {
    let clock = ManualClock()
    let log = RecordingLogSink()
    let transport: FakeTransport
    let supervisor: ConnectionSupervisor
    private let snapshots = Locked<[ConnectionSnapshot]>([])
    private let bannerActions = Locked<[BannerAction]>([])

    init(address: ServerAddress = .standard, transport: FakeTransport? = nil) {
        let clock = clock
        let transport = transport ?? FakeTransport(clock: clock)
        self.transport = transport
        let snapshots = snapshots
        let bannerActions = bannerActions
        supervisor = ConnectionSupervisor(
            address: address, clock: clock, log: log,
            makeClient: { KabanClient(address: $0, transport: transport, clock: clock) },
            onSnapshot: { snapshot in snapshots.withLock { $0.append(snapshot) } },
            onBanners: { _, actions in bannerActions.withLock { $0.append(contentsOf: actions) } })
    }

    var last: ConnectionSnapshot? {
        snapshots.withLock { $0.last }
    }

    var banners: [BannerAction] {
        bannerActions.withLock { $0 }
    }

    var messages: [String] {
        log.messages
    }

    func start() async {
        await supervisor.start()
        await settle()
    }

    func connected() async -> Bool {
        await eventually { self.last?.phase == .connected }
    }

    func count() -> Int? {
        last?.count
    }

    func stop() async {
        await supervisor.stop()
    }

    /// Advances the clock in steps of 100 ms until the condition holds, for at most `limit`: for a timer that a
    /// task registers only once it runs, such as the banners' one-second batch.
    @discardableResult
    func advance(until condition: () -> Bool, limit: Duration = .seconds(5)) async -> Bool {
        let start = clock.now()
        while !condition() && clock.now() - start < limit {
            await clock.advance(by: .milliseconds(100))
        }
        return condition()
    }
}

/// A card for `FakeTransport.setCards`; `revision` is its `lane_revision`.
func card(_ id: String, _ lane: Lane, _ revision: Int = 1) -> (id: String, lane: Lane, revision: Int) {
    (id: id, lane: lane, revision: revision)
}

extension Lane {
    /// The `document-review` example's lanes.
    static let drafted = Lane(rawValue: "drafted")
    static let openForComment = Lane(rawValue: "open-for-comment")
    static let revising = Lane(rawValue: "revising")
    static let awaitingDecision = Lane(rawValue: "awaiting-decision")
    static let decided = Lane(rawValue: "decided")
}

extension BannerAction {
    /// The number of cards in a summary, or `nil` for other actions.
    var summaryCount: Int? {
        if case .summary(let cards) = self { return cards.count }
        return nil
    }
}
