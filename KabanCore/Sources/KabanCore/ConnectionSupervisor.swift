import Foundation

/// Owns the connection to the one server (design decisions 4 and 9 of the first change, 3, 4 and 7 of this one):
/// opens the stream first and reads the overview second, reads again when an event calls for it, after every
/// reconnect and 60 seconds after the last read, one read at a time; retries on a schedule; notices a silent stream;
/// and publishes a snapshot after every read and every change of state.
public actor ConnectionSupervisor {
    public typealias ClientFactory = @Sendable (ServerAddress) -> KabanClient

    /// Retry delays: 1, 2, 4, 8, then 10 seconds without end.
    public static let retryDelays: [Duration] = [.seconds(1), .seconds(2), .seconds(4), .seconds(8)]
    public static let steadyRetryDelay: Duration = .seconds(10)
    /// How long without a successful connection before the app counts as not connected.
    public static let notConnectedAfter: Duration = .seconds(10)
    /// How long after the last answered read the periodic read runs.
    public static let periodicReread: Duration = .seconds(60)
    /// How long a stream that has carried a ping may stay without a byte before it counts as lost.
    public static let silenceLimit: Duration = .seconds(15)
    /// How often the silence is judged.
    public static let silenceCheck: Duration = .seconds(1)
    /// A gap between two silence checks longer than this is not silence but the clock jumping, as across a sleep
    /// of the Mac: it is left to the wake, and the silence is counted again from then.
    public static let clockJump: Duration = .seconds(5)

    public static func retryDelay(afterFailures failures: Int) -> Duration {
        failures < retryDelays.count ? retryDelays[failures] : steadyRetryDelay
    }

    private struct StreamEnded: Error {}
    /// The stream carried a ping and then nothing for `silenceLimit`.
    struct StreamSilent: Error {}

    private let clock: any KabanClock
    private let log: any ActivityLogSink
    private let makeClient: ClientFactory
    private let onSnapshot: @Sendable (ConnectionSnapshot) -> Void
    /// Banner actions, with the server address they belong to, so that the app can drop those of an old address.
    private let onBanners: @Sendable (ServerAddress, [BannerAction]) -> Void

    private var address: ServerAddress
    private var client: KabanClient
    private var store = WaitingStore()
    /// The earlier run's leftover banners, until the first answer after launch has decided on them.
    private var leftovers: Set<CardRef>?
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
    private var started = false
    /// Whether the current attempt's stream is still open; a full read completing after it ended does not connect.
    private var streamOpen = false

    // The current attempt's reads: when to read, the signal that wakes its reader, and the 60-second timer.
    private var scheduler = ReadScheduler()
    private var reads: AsyncStream<RereadReason>.Continuation?
    private var intervalTimer: Task<Void, Never>?
    // The current attempt's stream: when its last byte arrived, and whether it has carried a ping.
    private var lastByte: Duration = .zero
    private var lastSilenceCheck: Duration = .zero
    private var pingSeen = false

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
        failures = 0
        restart()
    }

    /// The Mac woke: close the stream and attempt at once, with a full read.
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
        leftovers = nil
        batcher = BannerBatcher()
        batchTimer?.cancel()
        batchTimer = nil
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

    /// The cards of the banners an earlier run left for `server`, read before `start`. The first answer decides on
    /// them as part of its own handling, before any later answer can be applied: those it keeps are held as asks
    /// and handed to the app with `keepLeftovers` (spec `question-banners`, "Leftover banners at launch"). Ignored
    /// for another address, or once that answer has been applied.
    public func setLeftovers(_ refs: Set<CardRef>, of server: ServerAddress) {
        guard server == address, !store.isLive else { return }
        leftovers = refs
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
        endReads()
    }

    /// Ends the current attempt's reads: nothing more is started, and its timer stops.
    private func endReads() {
        reads?.finish()
        reads = nil
        intervalTimer?.cancel()
        intervalTimer = nil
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

    /// One attempt: the stream, then the reads the scheduler asks for, until something fails. An attempt made
    /// while not connected never changes the state by itself: it ends in `connected` once the stream is open and the
    /// first read has succeeded, or back in `notConnected` with its own failure's reason.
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

        // The reader waits on this signal; the scheduler, not the buffer, makes sure at most one read waits.
        let (readSignal, continuation) = AsyncStream<RereadReason>.makeStream(bufferingPolicy: .bufferingNewest(1))
        reads = continuation
        scheduler = ReadScheduler()
        streamOpen = true
        pingSeen = false
        lastByte = clock.now()
        lastSilenceCheck = lastByte
        continuation.yield(scheduler.connect())
        let clock = clock
        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    do {
                        try await stream.run(
                            onMessage: { message in await self.received(message, current) },
                            onBytes: { await self.bytesArrived(current) })
                    } catch {
                        await self.streamClosed(current)
                        throw error
                    }
                    await self.streamClosed(current)
                    throw StreamEnded()
                }
                group.addTask {
                    var connected = false
                    for await reason in readSignal {
                        try await self.read(reason, client, stream, current)
                        if !connected {
                            try await self.markConnected(stream, current)
                            connected = true
                        }
                    }
                    throw CancellationError()
                }
                group.addTask {
                    while true {
                        try await clock.sleep(for: ConnectionSupervisor.silenceCheck)
                        try await self.checkSilence(current)
                    }
                }
                defer { group.cancelAll() }
                try await group.next()
            }
        } catch {
            if current == generation { endReads() }
            lost(error, current)
            return
        }
    }

    // MARK: Reads

    /// One overview read: logged, applied whole, published, and followed by the read the scheduler asks for.
    private func read(
        _ reason: RereadReason, _ client: KabanClient, _ stream: EventStream, _ current: Int
    ) async throws {
        guard current == generation else { throw CancellationError() }
        log.write(.reread(reason))
        let answer = try await client.overview()
        guard current == generation, !Task.isCancelled else { throw CancellationError() }
        // When the stream's end and the answer are both there, the end comes first: the attempt is lost, and its
        // answer is not applied.
        guard streamOpen, !stream.hasEnded else { throw StreamEnded() }
        let baseline = !store.isLive
        handle(store.apply(answer))
        if baseline, let refs = leftovers {
            leftovers = nil
            let kept = LeftoverSweep(answer).kept(refs)
            store.holdLeftovers(kept)
            emit([.keepLeftovers(kept)])
        }
        publish()
        if let next = scheduler.answered(lastEvent: answer.lastEvent) { reads?.yield(next) }
        restartInterval(current)
    }

    /// Every answered read starts the 60 seconds again.
    private func restartInterval(_ current: Int) {
        intervalTimer?.cancel()
        let clock = clock
        intervalTimer = Task {
            // A cancelled timer must not fire; the check after the sleep runs on this actor, so a cancellation
            // made before it is always seen.
            guard (try? await clock.sleep(for: ConnectionSupervisor.periodicReread)) != nil, !Task.isCancelled
            else { return }
            self.intervalElapsed(current)
        }
    }

    private func intervalElapsed(_ current: Int) {
        guard current == generation, let reason = scheduler.intervalElapsed() else { return }
        reads?.yield(reason)
    }

    // MARK: The stream

    /// A message costs a comparison and a flag, never work in proportion to the cards held.
    private func received(_ message: StreamMessage, _ current: Int) {
        guard current == generation else { return }
        if message.isPing { pingSeen = true }
        guard let id = message.ownID, let reason = scheduler.event(id) else { return }
        reads?.yield(reason)
    }

    private func bytesArrived(_ current: Int) {
        guard current == generation else { return }
        lastByte = clock.now()
    }

    /// Once the stream has carried a ping, `silenceLimit` without a byte ends the attempt (spec
    /// `server-connection`, "Silent stream"). A stream that never carried one is not judged.
    private func checkSilence(_ current: Int) throws {
        guard current == generation else { throw CancellationError() }
        let now = clock.now()
        defer { lastSilenceCheck = now }
        if now - lastSilenceCheck > ConnectionSupervisor.clockJump {
            // Far more time passed than the check's own interval: the Mac slept. The wake reconnects; until it
            // does (or if it never comes), the silence counts from now.
            lastByte = now
            return
        }
        if pingSeen && clock.now() - lastByte >= ConnectionSupervisor.silenceLimit { throw StreamSilent() }
    }

    // MARK: Banners

    /// Posts from one read are found together: more than three make one summary at once.
    private func handle(_ decisions: [BannerDecision]) {
        var actions: [BannerAction] = []
        var posts: [WaitingCard] = []
        for decision in decisions {
            switch decision {
            case .withdraw(let ref):
                actions += batcher.withdraw(ref)
            case .post(let ref):
                if let card = store.waitingCard(ref) { posts.append(card) }
            }
        }
        actions += batcher.addFound(posts, now: clock.now())
        emit(actions)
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
    /// Connected only if the stream has not ended, as far as the transport knows, once the first read is applied.
    private func markConnected(_ stream: EventStream, _ current: Int) throws {
        guard current == generation, streamOpen, !stream.hasEnded, !Task.isCancelled else { throw StreamEnded() }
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
        if error is StreamLineTooLong { log.write(.streamLineTooLong(address)) }
        if error is StreamSilent { log.write(.streamSilent(address)) }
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

    /// Answers that show at once that the address is not a Kaban server, refuses it, or is a Kaban server too old
    /// for the app. Everything else (no connection, a timeout, a stream that ends or falls silent, a 5xx answer) is
    /// `unreachable` once the 10 seconds have passed.
    static func immediateReason(_ error: any Error) -> NotConnectedReason? {
        switch error {
        case ClientError.refused: .refused
        case ClientError.noOverview: .tooOld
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
