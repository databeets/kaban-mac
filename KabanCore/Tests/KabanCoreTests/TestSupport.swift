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

/// A scriptable server in memory: answers by path, holds requests, and records each with the clock's time.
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
        var path: String { request.url?.path ?? "" }
    }

    private struct State {
        var boards: [(key: String, name: String)] = []
        var cards: [String: [CardSnapshot]] = [:]
        var overrides: [String: Answer] = [:]
        var streamAnswer: Answer?
        var streams: [Int: ByteChunks.Continuation] = [:]
        var nextStream = 0
        var requests: [Recorded] = []
        var readDelay: [String: Duration] = [:]
        var holdStreamHeaders: Duration?
        var gated: Set<String> = []
        var gateWaiters: [CheckedContinuation<Void, Never>] = []
    }

    private let state = Mutex(State())
    let clock: any KabanClock

    init(clock: any KabanClock) {
        self.clock = clock
    }

    // Scripting

    func setBoards(_ boards: [(String, String)]) {
        state.withLock { $0.boards = boards.map { (key: $0.0, name: $0.1) } }
    }

    func setCards(_ board: String, _ cards: [(id: String, lane: Lane, revision: Int)], title: String = "Title") {
        state.withLock { s in
            s.cards[board] = cards.map {
                CardSnapshot(id: $0.id, board: board, title: "\(title) \($0.id)", lane: $0.lane, revision: $0.revision)
            }
        }
    }

    /// Changes one card's lane on the server without an event; returns its new revision.
    @discardableResult
    func move(_ board: String, _ id: String, to lane: Lane) -> Int {
        state.withLock { s in
            var list = s.cards[board] ?? []
            if let index = list.firstIndex(where: { $0.id == id }) {
                let old = list[index]
                list[index] = CardSnapshot(
                    id: id, board: board, title: old.title, lane: lane, revision: old.revision + 1)
                s.cards[board] = list
                return old.revision + 1
            }
            list.append(CardSnapshot(id: id, board: board, title: "Title \(id)", lane: lane, revision: 1))
            s.cards[board] = list
            return 1
        }
    }

    /// Moves a card and sends the event on every open stream.
    func moveWithEvent(_ board: String, _ id: String, to lane: Lane) {
        let from = state.withLock { s in s.cards[board]?.first(where: { $0.id == id })?.lane }
        let revision = move(board, id, to: lane)
        sendEvent(board: board, card: id, lane: lane, from: from, revision: revision)
    }

    func sendEvent(board: String, card: String, lane: Lane, from: Lane?, revision: Int) {
        let fromJSON = from.map { "\"\($0.rawValue)\"" } ?? "null"
        send(
            "event: card.moved\ndata: {\"board\":\"\(board)\",\"card\":\"\(card)\",\"lane\":\"\(lane.rawValue)\","
                + "\"from\":\(fromJSON),\"revision\":\(revision),\"extra\":1}\n\n")
    }

    func send(_ text: String) {
        let streams = state.withLock { $0.streams.values }
        for stream in streams { stream.yield(Array(text.utf8)) }
    }

    func closeStreams() {
        let streams = state.withLock { s -> [ByteChunks.Continuation] in
            let all = Array(s.streams.values)
            s.streams = [:]
            return all
        }
        for stream in streams { stream.finish() }
    }

    func override(_ path: String, _ answer: Answer?) {
        state.withLock { $0.overrides[path] = answer }
    }

    func overrideStream(_ answer: Answer?) {
        state.withLock { $0.streamAnswer = answer }
    }

    func delayRead(_ path: String, _ delay: Duration?) {
        state.withLock { $0.readDelay[path] = delay }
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

    var requests: [Recorded] {
        state.withLock { $0.requests }
    }

    var paths: [String] {
        requests.map(\.path)
    }

    var openStreamCount: Int {
        state.withLock { $0.streams.count }
    }

    func clearRequests() {
        state.withLock { $0.requests = [] }
    }

    // HTTPTransport

    private func record(_ request: URLRequest) -> String {
        let now = clock.now()
        return state.withLock { s in
            s.requests.append(Recorded(request: request, at: now))
            return request.url?.path ?? ""
        }
    }

    func fetch(_ request: URLRequest) async throws -> (HTTPHead, Data) {
        let path = record(request)
        // The answer is what the server holds when it is asked; a delay only holds it back.
        let answer: Answer = state.withLock { s in
            if let override = s.overrides[path] { return override }
            if path == "/api/v1/boards" {
                let items = s.boards.map { "{\"key\":\"\($0.key)\",\"name\":\"\($0.name)\",\"created\":\"x\"}" }
                return .json(200, "{\"boards\":[\(items.joined(separator: ","))]}")
            }
            let parts = path.split(separator: "/")
            if parts.count == 5, parts[0] == "api", parts[3] != "", parts[4] == "cards" {
                let key = String(parts[3])
                guard s.boards.contains(where: { $0.key == key }) else { return .json(404, "{\"error\":\"x\"}") }
                let items = (s.cards[key] ?? []).map {
                    "{\"id\":\"\($0.id)\",\"board\":\"\(key)\",\"title\":\"\($0.title)\",\"lane\":\"\($0.lane.rawValue)\","
                        + "\"revision\":\($0.revision),\"type\":null}"
                }
                return .json(200, "{\"cards\":[\(items.joined(separator: ","))]}")
            }
            return .json(404, "{\"error\":\"not found\"}")
        }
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
            return (head, StreamBody(chunks: chunks, cancel: { continuation.finish() }, taken: { _ in }))
        }
        let (chunks, continuation) = ByteChunks.makeStream()
        let id = state.withLock { s -> Int in
            s.nextStream += 1
            s.streams[s.nextStream] = continuation
            return s.nextStream
        }
        continuation.onTermination = { [weak self] _ in
            self?.state.withLock { _ = $0.streams.removeValue(forKey: id) }
        }
        // Cancelling closes the stream, as the real transport's cancelled task does.
        return (
            HTTPHead(status: 200, contentType: "text/event-stream; charset=utf-8"),
            StreamBody(chunks: chunks, cancel: { continuation.finish() }, taken: { _ in })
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
}

func card(_ id: String, _ lane: Lane, _ revision: Int = 1) -> (id: String, lane: Lane, revision: Int) {
    (id: id, lane: lane, revision: revision)
}

extension BannerAction {
    /// The number of cards in a summary, or `nil` for other actions.
    var summaryCount: Int? {
        if case .summary(let cards) = self { return cards.count }
        return nil
    }
}
