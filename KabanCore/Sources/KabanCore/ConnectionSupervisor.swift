import Foundation

/// Owns the connection to the one server (design decision 9): opens the stream first and reads second, follows
/// moves, re-reads on reconnects, for new boards and every five minutes, retries on a schedule, and publishes a
/// snapshot on every change.
public actor ConnectionSupervisor {
    public typealias ClientFactory = @Sendable (ServerAddress) -> KabanClient

    /// Retry delays: 1, 2, 4, 8, then 10 seconds without end.
    public static let retryDelays: [Duration] = [.seconds(1), .seconds(2), .seconds(4), .seconds(8)]
    public static let steadyRetryDelay: Duration = .seconds(10)
    /// How long without a successful connection before the app counts as not connected.
    public static let notConnectedAfter: Duration = .seconds(10)
    /// How long after the last full read the periodic re-read runs.
    public static let periodicReread: Duration = .seconds(300)

    public static func retryDelay(afterFailures failures: Int) -> Duration {
        failures < retryDelays.count ? retryDelays[failures] : steadyRetryDelay
    }

    private enum Job: Hashable, Sendable {
        case newBoard(String)
        case titles(String)
        case periodic
    }

    private struct StreamEnded: Error {}

    private let clock: any KabanClock
    private let log: any ActivityLogSink
    private let makeClient: ClientFactory
    private let onSnapshot: @Sendable (ConnectionSnapshot) -> Void
    /// Banner actions, with the server address they belong to, so that the app can drop those of an old address.
    private let onBanners: @Sendable (ServerAddress, [BannerAction]) -> Void

    private var address: ServerAddress
    private var client: KabanClient
    private var store = WaitingStore()
    private var batcher = BannerBatcher()
    private var phase: ConnectionPhase = .connecting
    private var isCurrent = false
    private var iconConnected = true
    private var hasConnected = false
    private var failures = 0
    private var lastLoggedCount = 0
    private var lastSnapshot: ConnectionSnapshot?

    private var generation = 0
    private var runTask: Task<Void, Never>?
    private var outageID = 0
    private var outageTimer: Task<Void, Never>?
    private var batchTimer: Task<Void, Never>?
    private var jobs: AsyncStream<Job>.Continuation?
    private var queuedJobs: Set<Job> = []
    /// Boards whose cards are being read by a running job.
    private var readingBoards: [String: Int] = [:]
    private var awaitingTitle: [String: [CardRef]] = [:]
    private var started = false
    /// Whether the current attempt's stream is still open; a full read completing after it ended does not connect.
    private var streamOpen = false

    public init(
        address: ServerAddress, clock: any KabanClock, log: any ActivityLogSink, makeClient: @escaping ClientFactory,
        onSnapshot: @escaping @Sendable (ConnectionSnapshot) -> Void,
        onBanners: @escaping @Sendable (ServerAddress, [BannerAction]) -> Void
    ) {
        self.address = address
        self.clock = clock
        self.log = log
        self.makeClient = makeClient
        self.client = makeClient(address)
        self.onSnapshot = onSnapshot
        self.onBanners = onBanners
    }

    // MARK: Commands

    /// Starts connecting. Call once.
    public func start() {
        guard !started else { return }
        started = true
        log.write(.state(.connecting, address))
        beginOutage()
        publish()
        restart()
    }

    /// "Try again": an attempt at once, without waiting for the retry delay.
    public func tryAgain() {
        guard started, phase != .connected else { return }
        restart()
    }

    /// The Mac woke: close the stream and attempt at once, reading every board again.
    public func wake() {
        guard started else { return }
        if phase == .connected {
            setPhase(.connecting)
            beginOutage()
        }
        failures = 0
        restart()
    }

    /// The address changed: close the stream, forget every card, connect to the new address at once.
    public func changeAddress(_ newAddress: ServerAddress) {
        guard newAddress != address else { return }
        cancelRun()
        address = newAddress
        client = makeClient(newAddress)
        store.reset()
        batcher = BannerBatcher()
        batchTimer?.cancel()
        batchTimer = nil
        awaitingTitle = [:]
        isCurrent = false
        failures = 0
        phase = .connecting
        if started {
            log.write(.state(.connecting, address))
            beginOutage()
            publish()
            restart()
        } else {
            publish()
        }
    }

    /// Stops everything; used when the app quits and in tests.
    public func stop() {
        cancelRun()
        outageTimer?.cancel()
        batchTimer?.cancel()
        started = false
    }

    public var currentSnapshot: ConnectionSnapshot {
        snapshot()
    }

    // MARK: Run loop

    private func cancelRun() {
        generation += 1
        runTask?.cancel()
        runTask = nil
        jobs?.finish()
        jobs = nil
        queuedJobs = []
        readingBoards = [:]
        releaseAllAwaiting()
    }

    private func restart() {
        cancelRun()
        let current = generation
        runTask = Task { await self.run(current) }
    }

    private func run(_ current: Int) async {
        while !Task.isCancelled && current == generation {
            await attempt(current)
            guard !Task.isCancelled, current == generation else { return }
            let delay = ConnectionSupervisor.retryDelay(afterFailures: failures)
            failures += 1
            do {
                try await clock.sleep(for: delay)
            } catch {
                return
            }
        }
    }

    private func attempt(_ current: Int) async {
        let client = client
        let stream: EventStream
        do {
            stream = try await client.openEventStream()
        } catch {
            lost(error, current)
            return
        }
        guard current == generation, !Task.isCancelled else { return }
        // An attempt made while not connected never changes the state by itself: it ends in `connected` on a
        // complete full read, or back in `notConnected` with its own failure's reason (design decision 9).

        let (jobStream, continuation) = AsyncStream<Job>.makeStream()
        jobs = continuation
        streamOpen = true
        queuedJobs = []
        let clock = clock
        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    do {
                        try await stream.run { move in await self.handle(move, current) }
                    } catch {
                        await self.streamClosed(current)
                        throw error
                    }
                    await self.streamClosed(current)
                    throw StreamEnded()
                }
                group.addTask {
                    try await self.fullRead(.connect, current)
                    try await self.markConnected(current)
                    for await job in jobStream {
                        try await self.perform(job, current)
                    }
                    throw CancellationError()
                }
                group.addTask {
                    while true {
                        try await clock.sleep(for: ConnectionSupervisor.periodicReread)
                        await self.enqueue(.periodic, current)
                    }
                }
                defer { group.cancelAll() }
                try await group.next()
            }
        } catch {
            continuation.finish()
            if current == generation { jobs = nil }
            lost(error, current)
            return
        }
    }

    // MARK: Reads

    private func fullRead(_ reason: RereadReason, _ current: Int) async throws {
        guard current == generation else { throw CancellationError() }
        log.write(.reread(reason))
        store.beginFullRead()
        let client = client
        let boards: [BoardInfo]
        var lists: [String: [CardSnapshot]] = [:]
        do {
            boards = try await client.boards()
            for board in boards {
                lists[board.key] = try await client.cards(board: board.key)
            }
        } catch {
            if current == generation { store.abandonFullRead() }
            throw error
        }
        guard current == generation else { throw CancellationError() }
        let decisions = store.applyFullRead(boards: boards, cards: lists)
        handle(decisions, found: true)
        for board in boards { releaseAwaiting(board.key) }
        publish()
    }

    private func perform(_ job: Job, _ current: Int) async throws {
        guard current == generation else { throw CancellationError() }
        // Dequeued before the read starts, so that an event arriving during the read queues another one.
        queuedJobs.remove(job)
        let client = client
        switch job {
        case .periodic:
            try await fullRead(.periodic, current)
        case .titles(let key):
            beginReading(key, current)
            defer { endReading(key, current) }
            try await readBoard(key, current)
            publish()
        case .newBoard(let key):
            beginReading(key, current)
            defer { endReading(key, current) }
            if store.readBoards.contains(key) { return }
            log.write(.reread(.newBoard))
            let boards = try await client.boards()
            guard current == generation else { throw CancellationError() }
            store.applyBoardList(boards)
            for board in boards where !store.readBoards.contains(board.key) {
                try await readBoard(board.key, current)
                releaseAwaiting(board.key)
            }
            publish()
        }
    }

    /// Reads one board's cards and swaps them in; a failed read changes nothing.
    private func readBoard(_ key: String, _ current: Int) async throws {
        store.beginBoardRead(key)
        let cards: [CardSnapshot]
        do {
            cards = try await client.cards(board: key)
        } catch {
            if current == generation { store.abandonBoardRead(key) }
            throw error
        }
        guard current == generation else { throw CancellationError() }
        handle(store.applyCards(cards, board: key), found: false)
    }

    private func beginReading(_ board: String, _ current: Int) {
        guard current == generation else { return }
        readingBoards[board, default: 0] += 1
    }

    /// A read of an earlier run ends after `cancelRun` has reset `readingBoards`; it must not touch the count of
    /// the current run, which may be reading the same board key (after an address change, a wake or Try again).
    private func endReading(_ board: String, _ current: Int) {
        guard current == generation else { return }
        let left = (readingBoards[board] ?? 1) - 1
        readingBoards[board] = left > 0 ? left : nil
        releaseAwaiting(board)
    }

    private func enqueue(_ job: Job, _ current: Int) {
        guard current == generation, let jobs, !queuedJobs.contains(job) else { return }
        queuedJobs.insert(job)
        jobs.yield(job)
    }

    // MARK: Events

    private func handle(_ move: MoveEvent, _ current: Int) {
        guard current == generation else { return }
        let outcome = store.apply(move)
        switch outcome.read {
        case .newBoard(let key): enqueue(.newBoard(key), current)
        case .titles(let key): enqueue(.titles(key), current)
        case nil: break
        }
        handle(outcome.banners, found: false)
        publish()
    }

    private func titleReadPending(_ board: String) -> Bool {
        queuedJobs.contains(.titles(board)) || queuedJobs.contains(.newBoard(board)) || readingBoards[board] != nil
    }

    private func handle(_ decisions: [BannerDecision], found: Bool) {
        var actions: [BannerAction] = []
        var posts: [WaitingCard] = []
        for decision in decisions {
            switch decision {
            case .withdraw(let ref):
                if var waiting = awaitingTitle[ref.board], let index = waiting.firstIndex(of: ref) {
                    waiting.remove(at: index)
                    awaitingTitle[ref.board] = waiting
                } else {
                    actions += batcher.withdraw(ref)
                }
            case .post(let ref):
                guard let card = store.waitingCard(ref) else { continue }
                if card.title == nil && !found && titleReadPending(ref.board) {
                    awaitingTitle[ref.board, default: []].append(ref)
                } else {
                    posts.append(card)
                }
            }
        }
        if found {
            actions += batcher.addFound(posts, now: clock.now())
        } else {
            batcher.add(posts, now: clock.now())
        }
        emit(actions)
        scheduleBatch()
    }

    /// Releases the posts waiting for a board's titles: those whose title is now known, and all of them once no
    /// read of that board is queued or running.
    private func releaseAwaiting(_ board: String) {
        guard let refs = awaitingTitle[board], !refs.isEmpty else { return }
        let stillPending = titleReadPending(board)
        let ready = refs.filter { !stillPending || store.title(of: $0) != nil }
        let waiting = refs.filter { !ready.contains($0) }
        awaitingTitle[board] = waiting.isEmpty ? nil : waiting
        let cards = ready.compactMap { ref -> WaitingCard? in
            guard store.lane(of: ref) == .needsInput, store.knownQuestions.contains(ref) else { return nil }
            return store.waitingCard(ref)
        }
        batcher.add(cards, now: clock.now())
        scheduleBatch()
    }

    /// Releases every waiting post, with or without its title (the connection was lost or the run restarted).
    private func releaseAllAwaiting() {
        let refs = awaitingTitle.values.flatMap { $0 }
        awaitingTitle = [:]
        let cards = refs.compactMap { ref -> WaitingCard? in
            guard store.lane(of: ref) == .needsInput, store.knownQuestions.contains(ref) else { return nil }
            return store.waitingCard(ref)
        }
        batcher.add(cards, now: clock.now())
        scheduleBatch()
    }

    private func scheduleBatch() {
        guard batchTimer == nil, let deadline = batcher.deadline else { return }
        let clock = clock
        let wait = deadline - clock.now()
        batchTimer = Task {
            // A cancelled timer (stop, address change) must not fire: firing would clear the reference to a newer
            // timer, or schedule a fresh one after `stop`. The check after the sleep runs on this actor, so a
            // cancellation made before it is always seen.
            guard (try? await clock.sleep(for: max(wait, .zero))) != nil, !Task.isCancelled else { return }
            self.fireBatch()
        }
    }

    private func fireBatch() {
        batchTimer = nil
        emit(batcher.fire(now: clock.now()))
        scheduleBatch()
    }

    private func emit(_ actions: [BannerAction]) {
        guard !actions.isEmpty else { return }
        onBanners(address, actions)
    }

    // MARK: States

    private func streamClosed(_ current: Int) {
        if current == generation { streamOpen = false }
    }

    /// Connected only if the stream is still open once the full read has completed.
    private func markConnected(_ current: Int) throws {
        guard current == generation, streamOpen, !Task.isCancelled else { throw StreamEnded() }
        failures = 0
        outageTimer?.cancel()
        outageTimer = nil
        isCurrent = true
        iconConnected = true
        hasConnected = true
        setPhase(.connected)
    }

    private func lost(_ error: any Error, _ current: Int) {
        guard current == generation else { return }
        releaseAllAwaiting()
        if error is StreamLineTooLong { log.write(.streamLineTooLong(address)) }
        let immediate = ConnectionSupervisor.immediateReason(error)
        if let immediate {
            enterNotConnected(immediate)
            return
        }
        switch phase {
        case .connected:
            setPhase(.connecting)
            beginOutage()
        case .connecting:
            break  // within the 10 seconds after a launch, an address change or a loss: the outage timer decides
        case .notConnected:
            enterNotConnected(.unreachable)
        }
    }

    /// Answers that show at once that the address is not a Kaban server, or refuses it. Everything else (no
    /// connection, a timeout, a stream that ends, a 5xx answer) is `unreachable` once the 10 seconds have passed.
    static func immediateReason(_ error: any Error) -> NotConnectedReason? {
        switch error {
        case ClientError.refused: .refused
        case ClientError.notKaban, ClientError.badStatus: .notKaban
        default: nil
        }
    }

    private func beginOutage() {
        outageID += 1
        let id = outageID
        let clock = clock
        outageTimer?.cancel()
        outageTimer = Task {
            do {
                try await clock.sleep(for: ConnectionSupervisor.notConnectedAfter)
            } catch {
                return
            }
            self.outageElapsed(id)
        }
    }

    private func outageElapsed(_ id: Int) {
        guard id == outageID, phase == .connecting else { return }
        enterNotConnected(.unreachable)
    }

    private func enterNotConnected(_ reason: NotConnectedReason) {
        outageTimer?.cancel()
        outageTimer = nil
        isCurrent = false
        iconConnected = false
        setPhase(.notConnected(reason))
    }

    private func setPhase(_ newPhase: ConnectionPhase) {
        guard newPhase != phase else {
            publish()
            return
        }
        phase = newPhase
        log.write(.state(newPhase.logged, address))
        publish()
    }

    private func snapshot() -> ConnectionSnapshot {
        ConnectionSnapshot(
            address: address, phase: phase, count: store.count, waiting: store.waitingCards, isCurrent: isCurrent,
            iconConnected: iconConnected, hasConnected: hasConnected, hasRead: store.isLive)
    }

    private func publish() {
        let next = snapshot()
        if next.count != lastLoggedCount {
            lastLoggedCount = next.count
            log.write(.count(next.count))
        }
        guard next != lastSnapshot else { return }
        lastSnapshot = next
        onSnapshot(next)
    }
}
