import Foundation

/// The stream sent a line longer than `SSEParser.lineLimit`.
public struct StreamLineTooLong: Error, Equatable {}

/// What the app reads of a stream message (design decision 7): its own id, if it has one, and whether it is a ping.
/// Its data is never decoded.
public struct StreamMessage: Equatable, Sendable {
    /// The message's own non-empty `id`, or `nil` (a ping, a message without an `id` line).
    public let ownID: String?
    /// The event type is `stream.ping`.
    public let isPing: Bool

    public init(ownID: String?, isPing: Bool) {
        self.ownID = ownID
        self.isPing = isPing
    }

    public static let pingType = "stream.ping"
}

/// An open event stream: its body, parsed into messages.
public struct EventStream: Sendable {
    private let chunks: ByteChunks
    private let cancel: @Sendable () -> Void
    private let taken: @Sendable (Int) -> Void

    /// `cancel` stops the transfer; it is called when the stream is given up on a line over the limit. `taken`
    /// reports each chunk's size as it is taken, so the transport can bound the bytes still waiting.
    init(
        chunks: ByteChunks, cancel: @escaping @Sendable () -> Void,
        taken: @escaping @Sendable (Int) -> Void = { _ in }
    ) {
        self.chunks = chunks
        self.cancel = cancel
        self.taken = taken
    }

    /// Calls `onBytes` for every chunk taken, whatever it holds, and `onMessage` for every message the chunk
    /// completes. Comment lines complete no message. Returns when the server ends the stream; throws when it fails,
    /// and `StreamLineTooLong` when a line passes the limit.
    public func run(
        onMessage: (StreamMessage) async -> Void, onBytes: () async -> Void = {}
    ) async throws {
        var parser = SSEParser()
        for try await chunk in chunks {
            taken(chunk.count)
            await onBytes()
            for message in parser.feed(chunk) {
                await onMessage(StreamMessage(ownID: message.ownID, isPing: message.event == StreamMessage.pingType))
            }
            if parser.lineTooLong {
                // Stop receiving now, rather than when whoever holds this stream lets go of it: a server that
                // keeps sending would otherwise keep filling the transport's buffer.
                cancel()
                throw StreamLineTooLong()
            }
        }
    }
}
