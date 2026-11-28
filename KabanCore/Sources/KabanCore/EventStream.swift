import Foundation

/// The stream sent a line longer than `SSEParser.lineLimit`.
public struct StreamLineTooLong: Error, Equatable {}

/// An open event stream: its body, parsed into move events.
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

    /// Calls `onMove` for each `card.moved` message whose data is a move, ignoring comments, other event types
    /// and data that is not such an object. Returns when the server ends the stream; throws when it fails, and
    /// `StreamLineTooLong` when a line passes the limit.
    public func run(onMove: (MoveEvent) async -> Void) async throws {
        var parser = SSEParser()
        for try await chunk in chunks {
            taken(chunk.count)
            let messages = parser.feed(chunk)
            for message in messages {
                guard message.event == "card.moved", let move = KabanDecoding.moveEvent(from: message.data) else {
                    continue
                }
                await onMove(move)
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
