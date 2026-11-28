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
                    SSEMessage(event: "card.moved", data: "{\"a\":1}", id: "7", hasOwnID: true),
                    SSEMessage(event: "message", data: "two", id: "7", hasOwnID: false),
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
        #expect(messages.map(\.ownID) == ["01H", nil])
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

@Suite struct OwnIDTests {
    private func parse(_ text: String) -> [SSEMessage] {
        var parser = SSEParser()
        return parser.feed(Array(text.utf8))
    }

    @Test func aPingAfterAnEventHasNoOwnID() {
        let messages = parse(
            "id: 1764324000000-000001\nevent: card.moved\ndata: {}\n\nevent: stream.ping\ndata: {}\n\n")
        #expect(messages.map(\.ownID) == ["1764324000000-000001", nil])
        // The standard's last event ID buffer is still kept.
        #expect(messages.map(\.id) == ["1764324000000-000001", "1764324000000-000001"])
    }

    @Test func anIDWithANulIsIgnored() {
        let messages = parse("id: 7\ndata: x\n\nid: 8\u{0}9\ndata: y\n\n")
        #expect(messages.map(\.ownID) == ["7", nil])
        #expect(messages.map(\.id) == ["7", "7"])
    }

    @Test func anEmptyIDIsNotAnOwnID() {
        #expect(parse("id:\ndata: x\n\n").map(\.ownID) == [nil])
        #expect(parse("id\ndata: x\n\n").map(\.ownID) == [nil])
        #expect(parse("id: 3\nid:\ndata: x\n\n").map(\.ownID) == [nil])
    }

    @Test func theOwnIDEndsWithItsMessage() {
        // An id line in a message without data dispatches nothing and is not carried to the next message as its own.
        #expect(parse("id: 4\n\ndata: x\n\n").map(\.ownID) == [nil])
    }
}

@Suite struct EventStreamTests {
    private func stream(_ parts: [String], error: (any Error)? = nil) -> EventStream {
        let (chunks, continuation) = ByteChunks.makeStream()
        for part in parts { continuation.yield(Array(part.utf8)) }
        continuation.finish(throwing: error)
        return EventStream(chunks: chunks, cancel: {})
    }

    @Test func passesEveryMessageWithoutReadingItsData() async throws {
        let messages = Locked<[StreamMessage]>([])
        let chunks = Locked(0)
        let source = stream([
            ": comment\n\n",
            "event: card.created\ndata: {}\n\n",
            "id: E2\nevent: card.moved\ndata: not json\n\n",
            "event: stream.ping\ndata: {}\n\n",
            "id: E3\nevent: something.new\ndata: {\"board\":",
            "\"a\"}\n\n",
        ])
        try await source.run(
            onMessage: { message in messages.withLock { $0.append(message) } },
            onBytes: { chunks.withLock { $0 += 1 } })
        #expect(
            messages.withLock { $0 } == [
                StreamMessage(ownID: nil, isPing: false), StreamMessage(ownID: "E2", isPing: false),
                StreamMessage(ownID: nil, isPing: true), StreamMessage(ownID: "E3", isPing: false),
            ])
        #expect(chunks.withLock { $0 } == 6)
    }

    @Test func bytesAreReportedForCommentsAndPartialLines() async throws {
        let chunks = Locked(0)
        try await stream([": keep-alive\n", "data: par"]).run(
            onMessage: { _ in }, onBytes: { chunks.withLock { $0 += 1 } })
        #expect(chunks.withLock { $0 } == 2)
    }

    @Test func endOfStreamReturns() async throws {
        try await stream([]).run(onMessage: { _ in })
    }

    @Test func failureThrows() async {
        await #expect(throws: URLError.self) {
            try await stream(["data: x\n"], error: URLError(.networkConnectionLost)).run(onMessage: { _ in })
        }
    }
}
