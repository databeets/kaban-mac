import Foundation
import Testing

@testable import KabanCore

@Suite struct LaneTests {
    @Test func sevenLanesAndThreeWaiting() {
        #expect(
            Lane.all.map(\.rawValue) == [
                "inbox", "propose", "approve", "implement", "verify", "needs-input", "archive",
            ])
        #expect(Lane.all.filter(\.isWaiting) == [.approve, .verify, .needsInput])
        #expect(!Lane(rawValue: "done").isWaiting)
    }

    @Test func displayOrderOfWaitingLanes() {
        #expect(Lane.needsInput.waitingRank! < Lane.approve.waitingRank!)
        #expect(Lane.approve.waitingRank! < Lane.verify.waitingRank!)
        #expect(Lane.inbox.waitingRank == nil)
    }
}

@Suite struct ServerAddressTests {
    @Test(arguments: [
        ("http://127.0.0.1:4100", "http://127.0.0.1:4100"),
        ("http://localhost:4200", "http://localhost:4200"),
        ("http://127.0.0.1:65535/", "http://127.0.0.1:65535"),
        ("HTTP://LOCALHOST:80", "http://localhost:80"),
        ("http://127.0.0.1:1", "http://127.0.0.1:1"),
    ])
    func accepted(text: String, normalized: String) throws {
        let address = try #require(ServerAddress(parsing: text))
        #expect(address.description == normalized)
    }

    @Test(arguments: [
        "https://127.0.0.1:4100", "http://192.168.1.5:4100", "http://kaban.example:4100", "http://127.0.0.1",
        "http://127.0.0.1:0", "http://127.0.0.1:65536", "http://127.0.0.1:4100/boards", "127.0.0.1:4100",
        "", " http://127.0.0.1:4100", "http://127.0.0.1:4100 ", " ", "http://", "http://:4100",
        "http://127.0.0.1:4100//", "http://127.0.0.1:+80", "http://127.0.0.1:-1", "http://[::1]:4100",
        "http://user@127.0.0.1:4100", "http://127.0.0.1:4100?x", "http://127.0.0.1:4100#a", "http://127.0.0.1:４१",
        "http://127.0.0.1:999999",
    ])
    func refused(text: String) {
        #expect(ServerAddress(parsing: text) == nil)
    }

    @Test func standardAddress() {
        #expect(ServerAddress.standard.description == "http://127.0.0.1:4100")
        #expect(ServerAddress.standard.rootURL.absoluteString == "http://127.0.0.1:4100/")
    }

    @Test func urls() throws {
        let address = try #require(ServerAddress(parsing: "http://localhost:4999"))
        #expect(address.url(path: "/api/v1/boards").absoluteString == "http://localhost:4999/api/v1/boards")
        #expect(address.boardURL(key: "beta").absoluteString == "http://localhost:4999/boards/beta")
    }

    @Test func sameOrigin() throws {
        let address = try #require(ServerAddress(parsing: "http://127.0.0.1:4100"))
        #expect(address.isSameOrigin(URL(string: "http://127.0.0.1:4100/boards/alpha")!))
        #expect(address.isSameOrigin(URL(string: "HTTP://127.0.0.1:4100/")!))
        #expect(!address.isSameOrigin(URL(string: "http://127.0.0.1:4101/")!))
        #expect(!address.isSameOrigin(URL(string: "http://localhost:4100/")!))
        #expect(!address.isSameOrigin(URL(string: "https://127.0.0.1:4100/")!))
        #expect(!address.isSameOrigin(URL(string: "https://example.org/")!))
        #expect(!address.isSameOrigin(URL(string: "mailto:a@example.org")!))
        let port80 = try #require(ServerAddress(parsing: "http://localhost:80"))
        #expect(port80.isSameOrigin(URL(string: "http://localhost/x")!))
    }
}

@Suite struct ModelTests {
    @Test func boardListIgnoresUnknownKeys() throws {
        let data = Data(#"{"boards":[{"key":"alpha","name":"Alpha","created":"2026","extra":[1]}],"more":true}"#.utf8)
        #expect(try KabanDecoding.boards(from: data) == [BoardInfo(key: "alpha", name: "Alpha")])
    }

    @Test func emptyBoardList() throws {
        #expect(try KabanDecoding.boards(from: Data(#"{"boards":[]}"#.utf8)).isEmpty)
    }

    @Test(arguments: [
        #"{"items":[]}"#, #"{"boards":{}}"#, #"[]"#, "<html><body>Hello</body></html>", "",
        #"{"boards":[{"key":"a"}]}"#, #"{"boards":[{"name":"A"}]}"#, #"{"boards":[{"key":1,"name":"A"}]}"#,
    ])
    func notKabanBoardLists(text: String) {
        #expect(throws: NotKabanError.self) { try KabanDecoding.boards(from: Data(text.utf8)) }
    }

    @Test func cardListIgnoresUnknownKeys() throws {
        let data = Data(
            #"{"cards":[{"id":"task-0001","board":"alpha","title":"T","lane":"verify","revision":3,"type":null,"depends_on":[]}]}"#
                .utf8)
        let cards = try KabanDecoding.cards(from: data)
        #expect(cards == [CardSnapshot(id: "task-0001", board: "alpha", title: "T", lane: .verify, revision: 3)])
    }

    @Test(arguments: [
        #"{"cards":[{"id":"task-0001","board":"alpha","title":"T","revision":3}]}"#,
        #"{"cards":[{"id":"task-0001","board":"alpha","title":"T","lane":"inbox"}]}"#,
        #"{"cards":[{"id":"task-0001","board":"alpha","title":"T","lane":"inbox","revision":"3"}]}"#,
        #"{"cards":[{"id":"task-0001","board":"alpha","title":"T","lane":"inbox","revision":true}]}"#,
        #"{"cards":[{"id":"task-0001","board":"alpha","title":"T","lane":"inbox","revision":1.5}]}"#,
        #"{"cards":[{"board":"alpha","title":"T","lane":"inbox","revision":1}]}"#,
        "<!doctype html><title>x</title>",
        #"{"boards":[]}"#,
    ])
    func notKabanCardLists(text: String) {
        #expect(throws: NotKabanError.self) { try KabanDecoding.cards(from: Data(text.utf8)) }
    }

    @Test func moveEvent() throws {
        let event = try #require(
            KabanDecoding.moveEvent(
                from:
                    #"{"board":"alpha","card":"task-0007","lane":"needs-input","from":"implement","revision":4,"key":"k","actor":"a"}"#
            ))
        #expect(event == MoveEvent(board: "alpha", card: "task-0007", lane: .needsInput, from: .implement, revision: 4))
        let created = try #require(
            KabanDecoding.moveEvent(
                from: #"{"board":"alpha","card":"task-0008","lane":"inbox","from":null,"revision":1}"#))
        #expect(created.from == nil)
    }

    @Test(arguments: [
        "not json", "[]", #"{"board":"alpha","card":"x","lane":"inbox"}"#,
        #"{"board":"alpha","lane":"inbox","revision":1}"#,
        #"{"board":"alpha","card":"x","lane":"inbox","revision":1,"from":3}"#,
    ])
    func ignoredEventData(text: String) {
        #expect(KabanDecoding.moveEvent(from: text) == nil)
    }

    @Test func idsOrderedByNumber() {
        let ids = ["task-10000", "task-0010", "task-0002"].map { CardRef(board: "a", card: $0) }.sorted()
        #expect(ids.map(\.card) == ["task-0002", "task-0010", "task-10000"])
        #expect(CardOrdering.number(of: "task-0042") == 42)
    }
}
