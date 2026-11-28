import Foundation
import Synchronization

/// The real transport: two ephemeral sessions with no cache, no cookies and no proxy, one for the event stream
/// (an idle timeout of a day, so a quiet stream is never cut by the app) and one for everything else.
public final class URLSessionTransport: HTTPTransport {
    private let listSession: URLSession
    private let streamSession: URLSession

    public init() {
        let delegate = RefuseRedirects()
        listSession = URLSession(
            configuration: URLSessionTransport.configuration(idleTimeout: 10), delegate: delegate, delegateQueue: nil)
        streamSession = URLSession(
            configuration: URLSessionTransport.configuration(idleTimeout: 86_400), delegate: delegate,
            delegateQueue: nil)
    }

    deinit {
        listSession.invalidateAndCancel()
        streamSession.invalidateAndCancel()
    }

    static func configuration(idleTimeout: TimeInterval) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = idleTimeout
        configuration.timeoutIntervalForResource = 7 * 86_400
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCredentialStorage = nil
        configuration.connectionProxyDictionary = [:]
        configuration.waitsForConnectivity = false
        return configuration
    }

    public func fetch(_ request: URLRequest) async throws -> (HTTPHead, Data) {
        let (data, response) = try await listSession.data(for: request)
        return (URLSessionTransport.head(response), data)
    }

    /// Opens the stream and returns once its headers have arrived. The body's bytes are handed on as the network
    /// delivers them, so the parser sees every byte at once, including the one that takes a line past the limit
    /// when no line end follows (`StreamTaskDelegate`). At most `StreamTaskDelegate.bufferLimit` bytes wait to be
    /// read; the stream fails when more would.
    public func openStream(_ request: URLRequest) async throws -> (HTTPHead, StreamBody) {
        let (chunks, continuation) = ByteChunks.makeStream()
        let waiting = WaitingBytes()
        let end = StreamEnd()
        let delegate = StreamTaskDelegate(chunks: continuation, waiting: waiting, end: end)
        let task = streamSession.dataTask(with: request)
        task.delegate = delegate
        continuation.onTermination = { _ in task.cancel() }
        let head = try await withTaskCancellationHandler {
            try await delegate.start(task)
        } onCancel: {
            task.cancel()
        }
        return (
            head,
            StreamBody(
                chunks: chunks, cancel: { task.cancel() }, taken: { waiting.take($0) }, ended: { end.hasEnded })
        )
    }

    static func head(_ response: URLResponse) -> HTTPHead {
        guard let http = response as? HTTPURLResponse else { return HTTPHead(status: 0, contentType: nil) }
        return HTTPHead(status: http.statusCode, contentType: http.value(forHTTPHeaderField: "Content-Type"))
    }
}

/// Never follows a redirect: the 3xx answer itself is returned, and the client treats it as not Kaban.
final class RefuseRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }
}

/// Set once the stream's task has completed or failed.
final class StreamEnd: Sendable {
    private let ended = Mutex(false)

    var hasEnded: Bool { ended.withLock { $0 } }

    func set() {
        ended.withLock { $0 = true }
    }
}

/// The bytes handed to the reader and not yet taken by it, counted by the delegate and the reader together.
final class WaitingBytes: Sendable {
    private let count = Mutex(0)

    /// Adds `bytes` unless that would pass `limit`; returns whether they were added.
    func add(_ bytes: Int, limit: Int) -> Bool {
        count.withLock { waiting in
            guard waiting + bytes <= limit else { return false }
            waiting += bytes
            return true
        }
    }

    func take(_ bytes: Int) {
        count.withLock { $0 -= bytes }
    }
}

/// The event stream's task delegate: resumes with the response's head, then yields each received block of bytes,
/// and ends the chunks when the task completes. Refuses redirects like the session.
///
/// The bytes waiting between the network and the reader are bounded, counted in bytes whatever the size of the
/// blocks (`URLSession` delivers each small server write as its own block, so a count of blocks would bound almost
/// nothing for a burst of small events, and too much for large ones). `URLSession` keeps receiving whether or not
/// anyone reads, so without a bound the buffer grows as fast as the server sends (about 1 GB in a second was
/// measured when the reader stopped). When a block would take the waiting bytes past `bufferLimit`, the task is
/// cancelled and the stream fails, which the supervisor treats as a lost connection: it reconnects and reads every
/// board again, so nothing that was dropped is missed.
final class StreamTaskDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    /// 8 MiB: eight times the longest line the stream may carry (`SSEParser.lineLimit`).
    static let bufferLimit = 8 * 1024 * 1024

    /// The stream failed because its reader fell `bufferLimit` bytes behind.
    struct BufferFull: Error {}

    private let lock = NSLock()
    private let chunks: ByteChunks.Continuation
    private let waiting: WaitingBytes
    private let end: StreamEnd
    private var head: CheckedContinuation<HTTPHead, any Error>?

    init(chunks: ByteChunks.Continuation, waiting: WaitingBytes, end: StreamEnd = StreamEnd()) {
        self.chunks = chunks
        self.waiting = waiting
        self.end = end
    }

    func start(_ task: URLSessionDataTask) async throws -> HTTPHead {
        try await withCheckedThrowingContinuation { continuation in
            lock.withLock { head = continuation }
            task.resume()
        }
    }

    private func takeHead() -> CheckedContinuation<HTTPHead, any Error>? {
        lock.withLock {
            let pending = head
            head = nil
            return pending
        }
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse
    ) async -> URLSession.ResponseDisposition {
        takeHead()?.resume(returning: URLSessionTransport.head(response))
        return .allow
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard waiting.add(data.count, limit: StreamTaskDelegate.bufferLimit) else {
            // The blocks already waiting are still read; then the stream ends with this error.
            end.set()
            chunks.finish(throwing: BufferFull())
            dataTask.cancel()
            return
        }
        chunks.yield(Array(data))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        takeHead()?.resume(throwing: error ?? URLError(.badServerResponse))
        end.set()
        if let error { chunks.finish(throwing: error) } else { chunks.finish() }
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }
}
