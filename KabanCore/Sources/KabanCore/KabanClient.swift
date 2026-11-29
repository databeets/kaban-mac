import Foundation

/// The status line and content type of an answer.
public struct HTTPHead: Sendable, Equatable {
    public let status: Int
    public let contentType: String?

    public init(status: Int, contentType: String?) {
        self.status = status
        self.contentType = contentType
    }

    /// The media type without parameters, lowercased.
    public var mediaType: String? {
        contentType?.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
    }
}

/// The byte chunks of a streamed answer body. Ends when the server closes the stream.
public typealias ByteChunks = AsyncThrowingStream<[UInt8], any Error>

/// A streamed answer body, and a way to stop receiving it while it is still referenced (dropping it stops it too).
public struct StreamBody: Sendable {
    public let chunks: ByteChunks
    /// Stops the transfer at once: nothing more is received, and the chunks end.
    public let cancel: @Sendable () -> Void
    /// Tells the transport how many bytes the reader has taken, so that it can bound what waits to be read.
    public let taken: @Sendable (Int) -> Void
    /// Whether the transport has seen the stream end (the server closed it, or it failed), even while chunks before
    /// the end still wait to be read.
    public let ended: @Sendable () -> Bool

    public init(
        chunks: ByteChunks, cancel: @escaping @Sendable () -> Void, taken: @escaping @Sendable (Int) -> Void,
        ended: @escaping @Sendable () -> Bool = { false }
    ) {
        self.chunks = chunks
        self.cancel = cancel
        self.taken = taken
        self.ended = ended
    }
}

/// Sends requests. The real one is `URLSessionTransport`; tests use a fake.
public protocol HTTPTransport: Sendable {
    /// Sends a request and returns the whole answer.
    func fetch(_ request: URLRequest) async throws -> (HTTPHead, Data)
    /// Sends a request and returns once the answer's headers have arrived, with its body as a stream.
    func openStream(_ request: URLRequest) async throws -> (HTTPHead, StreamBody)
}

/// Why a request did not give what was asked.
public enum ClientError: Error, Equatable, Sendable {
    /// The request did not connect, or failed in transit.
    case unreachable
    /// No complete answer within the deadline.
    case timedOut
    /// An answer with a status other than 200 that is not a refusal (421, 403), a redirect or a server error (5xx).
    case badStatus(Int)
    /// A 5xx answer: the server is there but failing. Treated exactly like a failed connection (`unreachable`),
    /// not as "not a Kaban server".
    case serverError(Int)
    /// The server answered 421 or 403: it refused this address.
    case refused(Int)
    /// The answer is not what a Kaban server sends.
    case notKaban(String)
    /// The overview request was answered 404: a Kaban server too old to have the overview (spec
    /// `server-connection`, "Server without the overview").
    case noOverview
    /// The task was cancelled.
    case cancelled
}

/// What `GET /` says about the web app.
public enum WebAppCheck: Equatable, Sendable {
    case served
    case notServed(status: Int)
    case unreachable
    case refused
    /// Answered as Kaban never does: a redirect, which the app never follows (spec `server-connection`).
    case notKaban
}

/// The app's own requests to the server: only `GET`, only three, no `Origin`, no `Authorization` and no body
/// (design decision 1).
public struct KabanClient: Sendable {
    public static let streamPath = "/api/v1/events/stream"
    /// The overview's `waiting-on-me` group, written exactly so, query and all.
    public static let overviewPath = "/api/v1/overview?group=waiting-on-me&limit=500"
    public static let rootPath = "/"

    public let address: ServerAddress
    public let transport: any HTTPTransport
    public let clock: any KabanClock
    public let deadline: Duration

    public init(
        address: ServerAddress, transport: any HTTPTransport, clock: any KabanClock,
        deadline: Duration = .seconds(10)
    ) {
        self.address = address
        self.transport = transport
        self.clock = clock
        self.deadline = deadline
    }

    /// A `GET` for a path on the server, with no body and no `Origin`.
    public func request(path: String, accept: String) -> URLRequest {
        var request = URLRequest(url: address.url(path: path))
        request.httpMethod = "GET"
        request.httpBody = nil
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue(accept, forHTTPHeaderField: "Accept")
        return request
    }

    /// Reads the overview's `waiting-on-me` group. A 404 is `noOverview`; every other status is classified as for
    /// any request (`check`), and an answer that is not what Kaban sends is `notKaban`.
    public func overview() async throws(ClientError) -> OverviewAnswer {
        let (head, data) = try await fetch(path: KabanClient.overviewPath, accept: "application/json")
        if head.status == 404 { throw .noOverview }
        try KabanClient.check(head)
        do {
            return try KabanDecoding.overview(from: data)
        } catch {
            throw .notKaban(error.detail)
        }
    }

    /// Asks `GET /` whether the web app is served: 200 with `text/html`.
    public func checkWebApp() async -> WebAppCheck {
        do {
            let (head, _) = try await fetch(path: KabanClient.rootPath, accept: "text/html")
            if head.status == 200 && head.mediaType == "text/html" { return .served }
            if head.status == 421 || head.status == 403 { return .refused }
            // A server error counts as a failed connection, like every other request's (see `check`).
            if (500..<600).contains(head.status) { return .unreachable }
            // A redirect is never followed, and a 3xx answer counts as an answer from something that is not Kaban.
            if (300..<400).contains(head.status) { return .notKaban }
            return .notServed(status: head.status)
        } catch {
            return .unreachable
        }
    }

    /// Opens the event stream and returns once its headers have arrived and been checked.
    public func openEventStream() async throws(ClientError) -> EventStream {
        let request = request(path: KabanClient.streamPath, accept: "text/event-stream")
        let transport = transport
        let result: (HTTPHead, StreamBody) = try await withDeadline {
            var streamRequest = request
            streamRequest.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
            return try await transport.openStream(streamRequest)
        }
        let (head, body) = result
        // Something answers on the port: any status but 200 (refusals apart), or the wrong content type, means it
        // is not a Kaban event stream.
        do {
            try KabanClient.check(head)
        } catch .badStatus(let status) {
            throw .notKaban("stream status \(status)")
        }
        guard head.mediaType == "text/event-stream" else {
            throw .notKaban("stream content type is \(head.contentType ?? "missing")")
        }
        return EventStream(chunks: body.chunks, cancel: body.cancel, taken: body.taken, ended: body.ended)
    }

    static func check(_ head: HTTPHead) throws(ClientError) {
        switch head.status {
        case 200: return
        case 421, 403: throw .refused(head.status)
        case 300..<400: throw .notKaban("redirect (\(head.status)), which the app never follows")
        case 500..<600: throw .serverError(head.status)
        default: throw .badStatus(head.status)
        }
    }

    private func fetch(path: String, accept: String) async throws(ClientError) -> (HTTPHead, Data) {
        let request = request(path: path, accept: accept)
        let transport = transport
        return try await withDeadline { try await transport.fetch(request) }
    }

    /// Runs an operation with the whole-request deadline, enforced on the clock rather than by an idle timer.
    private func withDeadline<T: Sendable>(
        _ operation: @escaping @Sendable () async throws -> T
    ) async throws(ClientError) -> T {
        let clock = clock
        let deadline = deadline
        do {
            return try await withThrowingTaskGroup(of: T?.self) { group in
                group.addTask { try await operation() }
                group.addTask {
                    try await clock.sleep(for: deadline)
                    return nil
                }
                defer { group.cancelAll() }
                guard let first = try await group.next(), let value = first else {
                    throw ClientError.timedOut
                }
                return value
            }
        } catch let error as ClientError {
            throw error
        } catch is CancellationError {
            throw .cancelled
        } catch {
            if Task.isCancelled { throw .cancelled }
            throw .unreachable
        }
    }
}
