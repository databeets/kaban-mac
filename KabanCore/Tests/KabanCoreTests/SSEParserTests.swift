import Foundation
import Testing

@testable import KabanCore

@Suite struct SSEParserTests {
    private func parse(_ text: String) -> [SSEMessage] {
        var parser = SSEParser()
        return parser.feed(Array(text.utf8))
    }

    @Test(arguments: ["\n", "\r", "\r\n"])
    func lineEnds(end: String) {
        let text = ["event: card.moved", "data: {}", "", ""].joined(separator: end)
        #expect(parse(text) == [SSEMessage(event: "card.moved", data: "{}", id: nil)])
    }

    @Test func splitAcrossArbitraryChunks() {
        let text = "id: 7\r\nevent: card.moved\r\ndata: {\"a\":1}\r\n\r\n: keep-alive\r\n\r\ndata: two\r\n\r\n"
        let bytes = Array(text.utf8)
        for size in 1...bytes.count {
            var parser = SSEParser()
            var messages: [SSEMessage] = []
            var index = 0
            while index < bytes.count {
                messages += parser.feed(bytes[index..<min(index + size, bytes.count)])
                index += size
            }
            #expect(
                messages == [
                    SSEMessage(event: "card.moved", data: "{\"a\":1}", id: "7"),
                    SSEMessage(event: "message", data: "two", id: "7"),
                ], "chunk size \(size)")
        }
    }

    @Test func severalDataLines() {
        #expect(parse("data: one\ndata:two\ndata\n\n") == [SSEMessage(event: "message", data: "one\ntwo\n", id: nil)])
    }

    @Test func idAndEventFields() {
        let messages = parse("event: card.moved\nid: 01H\ndata: x\n\nevent: other\ndata: y\n\n")
        #expect(messages.map(\.event) == ["card.moved", "other"])
        #expect(messages.map(\.id) == ["01H", "01H"])
    }

    @Test func commentsCarryNothing() {
        #expect(parse(": keep-alive\n\n:another\n\n").isEmpty)
    }

    @Test func eventTypeResetsAfterDispatch() {
        let messages = parse("event: card.created\ndata: x\n\ndata: y\n\n")
        #expect(messages.map(\.event) == ["card.created", "message"])
    }

    @Test func blankLineWithoutDataDispatchesNothing() {
        #expect(parse("event: card.moved\n\n").isEmpty)
    }

    @Test func finalMessageWithoutBlankLineIsNotDispatched() {
        #expect(parse("event: card.moved\ndata: x\n").isEmpty)
        #expect(parse("event: card.moved\ndata: x").isEmpty)
    }

    @Test func leadingByteOrderMarkIsIgnored() {
        #expect(parse("\u{FEFF}data: x\n\n") == [SSEMessage(event: "message", data: "x", id: nil)])
    }
}

@Suite struct EventStreamTests {
    private func stream(_ parts: [String], error: (any Error)? = nil) -> EventStream {
        let (chunks, continuation) = ByteChunks.makeStream()
        for part in parts { continuation.yield(Array(part.utf8)) }
        continuation.finish(throwing: error)
        return EventStream(chunks: chunks, cancel: {})
    }

    @Test func yieldsMovesAndIgnoresNoise() async throws {
        let moves = Locked<[MoveEvent]>([])
        let source = stream([
            ": comment\n\n",
            "event: card.created\ndata: {\"board\":\"a\",\"card\":\"task-0001\",\"lane\":\"verify\",\"revision\":2}\n\n",
            "event: card.moved\ndata: not json\n\n",
            "event: card.moved\ndata: {\"board\":\"a\",\"card\":\"task-0001\",",
            "\"lane\":\"verify\",\"from\":\"inbox\",\"revision\":2,\"new\":{}}\n\n",
        ])
        try await source.run { move in moves.withLock { $0.append(move) } }
        #expect(
            moves.withLock { $0 } == [
                MoveEvent(board: "a", card: "task-0001", lane: .verify, from: .inbox, revision: 2)
            ])
    }

    @Test func endOfStreamReturns() async throws {
        try await stream([]).run { _ in }
    }

    @Test func failureThrows() async {
        await #expect(throws: URLError.self) {
            try await stream(["data: x\n"], error: URLError(.networkConnectionLost)).run { _ in }
        }
    }
}
