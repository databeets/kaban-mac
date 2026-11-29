import Foundation
import Testing

@testable import KabanCore

@Suite struct LaneTests {
    @Test func theDefaultWorkflowsLanes() {
        #expect(
            Lane.all.map(\.rawValue) == [
                "inbox", "propose", "approve", "implement", "verify", "needs-input", "archive",
            ])
        // Any other slug is held as it is.
        #expect(Lane(rawValue: "awaiting-decision").rawValue == "awaiting-decision")
        #expect(Lane.needsInput.rawValue == "needs-input")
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
        #expect(
            address.url(path: "/api/v1/events/stream").absoluteString == "http://localhost:4999/api/v1/events/stream")
        #expect(
            address.url(path: KabanClient.overviewPath).absoluteString
                == "http://localhost:4999/api/v1/overview?group=waiting-on-me&limit=500")
        #expect(address.boardURL(key: "beta").absoluteString == "http://localhost:4999/boards/beta")
        #expect(
            address.cardURL(board: "beta", card: "task-0007").absoluteString
                == "http://localhost:4999/boards/beta/cards/task-0007")
        #expect(
            address.targetURL(boardKey: "my board", cardID: "a/b?c#d").absoluteString
                == "http://localhost:4999/boards/my%20board/cards/a%2Fb%3Fc%23d")
        #expect(
            address.targetURL(boardKey: "beta", cardID: nil).absoluteString
                == "http://localhost:4999/boards/beta")
        #expect(
            address.targetURL(boardKey: "beta", cardID: "").absoluteString
                == "http://localhost:4999/boards/beta")
        #expect(
            address.targetURL(boardKey: "beta", cardID: "..").absoluteString
                == "http://localhost:4999/boards/beta")
        #expect(
            address.targetURL(boardKey: "beta", cardID: ".").absoluteString
                == "http://localhost:4999/boards/beta")
        #expect(address.targetURL(boardKey: "", cardID: "task-0007").absoluteString == "http://localhost:4999/")
        #expect(address.targetURL(boardKey: "..", cardID: "task-0007").absoluteString == "http://localhost:4999/")
        #expect(address.targetURL(boardKey: nil, cardID: "task-0007").absoluteString == "http://localhost:4999/")
    }

    @Test func sameOrigin() throws {
        let address = try #require(ServerAddress(parsing: "http://127.0.0.1:4100"))
        #expect(address.isSameOrigin(URL(string: "http://127.0.0.1:4100/boards/alpha")!))
        #expect(address.isSameOrigin(URL(string: "HTTP://127.0.0.1:4100/")!))
        #expect(!address.isSameOrigin(URL(string: "http://127.0.0.1:4101/")!))
        #expect(!address.isSameOrigin(URL(string: "http://localhost:4100/")!))
        #expect(!address.isWebOrigin(URL(string: "http://localhost:4100/")!))
        #expect(!address.isSameOrigin(URL(string: "https://127.0.0.1:4100/")!))
        #expect(!address.isSameOrigin(URL(string: "https://example.org/")!))
        #expect(!address.isSameOrigin(URL(string: "mailto:a@example.org")!))
        #expect(address.loopbackIPAddress == address)

        let localhost = try #require(ServerAddress(parsing: "http://localhost:4100"))
        #expect(localhost.loopbackIPAddress.description == "http://127.0.0.1:4100")
        #expect(!localhost.isSameOrigin(URL(string: "http://127.0.0.1:4100/")!))
        #expect(localhost.isWebOrigin(URL(string: "http://127.0.0.1:4100/boards/alpha")!))
        #expect(!localhost.isWebOrigin(URL(string: "http://127.0.0.1:4101/")!))
        #expect(!localhost.isWebOrigin(URL(string: "https://127.0.0.1:4100/")!))

        let port80 = try #require(ServerAddress(parsing: "http://localhost:80"))
        #expect(port80.isSameOrigin(URL(string: "http://localhost/x")!))
        #expect(port80.isWebOrigin(URL(string: "http://127.0.0.1/x")!))
    }
}

@Suite struct ModelTests {
    @Test func idsOrderedByNumber() {
        let ids = ["task-10000", "task-0010", "task-0002"].map { CardRef(board: "a", card: $0) }.sorted()
        #expect(ids.map(\.card) == ["task-0002", "task-0010", "task-10000"])
        #expect(CardOrdering.number(of: "task-0042") == 42)
    }
}
