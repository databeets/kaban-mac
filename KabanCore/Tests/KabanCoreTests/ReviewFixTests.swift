import Foundation
import Testing

@testable import KabanCore

private func ref(_ board: String, _ id: String) -> CardRef {
    CardRef(board: board, card: id)
}

private func snap(_ board: String, _ id: String, _ lane: Lane, _ revision: Int) -> CardSnapshot {
    CardSnapshot(id: id, board: board, title: "T", lane: lane, revision: revision)
}

@Suite struct BannerLedgerTests {
    @Test func cardBannerWithdrawnWhenAnswered() {
        var ledger = BannerLedger()
        ledger.didPost(ref("alpha", "task-0007"))
        #expect(ledger.withdraw(ref("alpha", "task-0007")).map(\.entry.message) == ["withdrawn alpha/task-0007"])
        #expect(ledger.withdraw(ref("alpha", "task-0007")).isEmpty)
    }

    @Test func summaryWithdrawnAfterTheLastOfItsCards() {
        var ledger = BannerLedger()
        let refs = (1...4).map { ref("alpha", "task-000\($0)") }
        ledger.didPostSummary(refs)
        for r in refs.dropLast() { #expect(ledger.withdraw(r).isEmpty) }
        #expect(ledger.withdraw(refs[3]).map(\.entry.message) == ["withdrawn-summary"])
        #expect(ledger.summary == nil)
    }

    @Test func everythingGoesOnAnAddressChange() {
        var ledger = BannerLedger()
        ledger.didPost(ref("alpha", "task-0001"))
        ledger.didPost(ref("alpha", "task-0002"))
        #expect(ledger.withdrawAll().map(\.entry.message) == ["withdrawn-all"])
        #expect(ledger.posted.isEmpty)
    }

    @Test func leftoversAtLaunch() {
        var ledger = BannerLedger()
        let removals = ledger.cleanUpLeftovers(
            delivered: [.card(ref("alpha", "task-0007")), .card(ref("alpha", "task-0008")), .summary],
            questions: [ref("alpha", "task-0008")])
        #expect(removals.map(\.entry.message) == ["withdrawn alpha/task-0007", "withdrawn-summary"])
        #expect(ledger.posted == [ref("alpha", "task-0008")])
        #expect(ledger.withdraw(ref("alpha", "task-0008")).map(\.entry.message) == ["withdrawn alpha/task-0008"])
        #expect(ledger.cleanUpLeftovers(delivered: [.card(ref("alpha", "task-0009"))], questions: []).isEmpty)
    }

    @Test func leftoverCleanupKeepsThisRunsBanners() {
        var ledger = BannerLedger()
        ledger.didPost(ref("alpha", "task-0001"))
        ledger.didPostSummary([ref("alpha", "task-0002")])
        let removals = ledger.cleanUpLeftovers(delivered: [.card(ref("alpha", "task-0001")), .summary], questions: [])
        #expect(removals.isEmpty)
    }
}

@Suite struct LineLimitParserTests {
    private func feed(_ bytes: [UInt8], chunk: Int) -> SSEParser {
        var parser = SSEParser()
        var index = 0
        while index < bytes.count {
            _ = parser.feed(bytes[index..<min(index + chunk, bytes.count)])
            index += chunk
        }
        return parser
    }

    @Test(arguments: [Int.max, 4096, 7])
    func lineAtTheLimitIsAccepted(chunk: Int) {
        let line = Array(("data: " + String(repeating: "x", count: SSEParser.lineLimit - 6)).utf8)
        #expect(line.count == SSEParser.lineLimit)
        var parser = feed(line + [0x0A], chunk: min(chunk, line.count + 1))
        #expect(!parser.lineTooLong)
        #expect(parser.feed(Array("\n".utf8)).count == 1)
    }

    @Test(arguments: [Int.max, 4096, 7])
    func oneByteOverIsReported(chunk: Int) {
        let line = Array(("data: " + String(repeating: "x", count: SSEParser.lineLimit - 5)).utf8)
        #expect(line.count == SSEParser.lineLimit + 1)
        var parser = feed(line, chunk: min(chunk, line.count))
        #expect(parser.lineTooLong)
        #expect(parser.feed(Array("\n\ndata: y\n\n".utf8)).isEmpty)
    }

    @Test func streamThrowsOnALongLine() async {
        let (chunks, continuation) = ByteChunks.makeStream()
        continuation.yield(Array(repeating: 0x61, count: SSEParser.lineLimit + 1))
        continuation.finish()
        await #expect(throws: StreamLineTooLong.self) { try await EventStream(chunks: chunks, cancel: {}).run { _ in } }
    }
}

@Suite struct ReviewFormatTests {
    /// The configured server, for the URL entries.
    private let server = ServerAddress.standard

    private func external(_ text: String) -> String {
        ActivityEntry.external(URL(string: text)!, server: server).message
    }

    private func blocked(_ text: String) -> String {
        ActivityEntry.blocked(URL(string: text)!, server: server).message
    }

    private func load(_ text: String) -> String {
        ActivityEntry.load(URL(string: text)!, server: server).message
    }

    @Test func addressesAreLoggedWithoutQueryOrFragment() {
        #expect(load("http://127.0.0.1:4100/boards/a?x=1") == "load http://127.0.0.1:4100/boards/a")
        #expect(load("http://127.0.0.1:4100/") == "load http://127.0.0.1:4100/")
        #expect(load("http://127.0.0.1:4100/boards/a#zebracorn") == "load http://127.0.0.1:4100/boards/a")
    }

    /// Another site's path can carry anything the page put there: only scheme, host and port are logged.
    @Test func otherSitesAreLoggedWithoutTheirPath() {
        let message = external("https://example.org/path?q=zebracorn#zebracorn")
        #expect(message == "external https://example.org")
        #expect(!message.contains("zebracorn") && !message.contains("?"))
        #expect(external("https://example.org/zebracorn/title") == "external https://example.org")
        #expect(blocked("http://127.0.0.1:4999/boards/zebracorn") == "blocked http://127.0.0.1:4999")
        #expect(external("http://localhost:4100/boards/zebracorn") == "external http://localhost:4100")
        #expect(external("https://127.0.0.1:4100/boards/zebracorn") == "external https://127.0.0.1:4100")
        #expect(external("https://example.org:8443/a") == "external https://example.org:8443")
        #expect(external("HTTPS://Example.ORG/Zebracorn") == "external https://example.org")
    }

    /// The configured server's own pages keep their path, whatever the letter case and, on port 80, whether or not
    /// the port is written.
    @Test func ownServerKeepsThePath() throws {
        #expect(load("HTTP://127.0.0.1:4100/boards/beta") == "load http://127.0.0.1:4100/boards/beta")
        let port80 = try #require(ServerAddress(parsing: "HTTP://LOCALHOST:80"))
        // The port is written when the address names it.
        for (text, logged) in [
            ("http://localhost/boards/a", "load http://localhost/boards/a"),
            ("http://localhost:80/boards/a", "load http://localhost:80/boards/a"),
            ("http://LOCALHOST/boards/a?q=zebracorn", "load http://localhost/boards/a"),
        ] {
            #expect(ActivityEntry.load(URL(string: text)!, server: port80).message == logged)
        }
        #expect(
            ActivityEntry.blocked(URL(string: "http://localhost:8080/boards/a")!, server: port80).message
                == "blocked http://localhost:8080")
    }

    /// For a scheme other than `http` and `https` the rest of the address is content, not a place: only the scheme
    /// is logged.
    @Test func otherSchemesAreLoggedByTheirSchemeOnly() {
        let content = "data:text/plain," + String(repeating: "zebracorn%20title", count: 10_000)
        #expect(blocked(content) == "blocked data:")
        #expect(blocked("data:text/plain,zebracorn%20title") == "blocked data:")
        #expect(external("mailto:someone@example.com") == "external mailto:")
        #expect(external("mailto:a@example.org?subject=zebracorn") == "external mailto:")
        #expect(blocked("javascript:alert('zebracorn')") == "blocked javascript:")
        #expect(blocked("ftp://user:pass@x.org/a#b") == "blocked ftp:")
        #expect(blocked("blob:http://127.0.0.1:4100/1234") == "blocked blob:")
        #expect(blocked("MAILTO:someone@example.com") == "blocked mailto:")
    }

    @Test func credentialsAreNeverLogged() {
        #expect(external("https://user:pass@host/") == "external https://host")
        #expect(blocked("http://user:pass@example.org:8080/a/b?q=1#f") == "blocked http://example.org:8080")
        #expect(external("https://user@host/path") == "external https://host")
        #expect(external("https://:pass@host/") == "external https://host")
        let message = load("http://zebracorn:secret@127.0.0.1:4100/boards/a")
        #expect(message == "load http://127.0.0.1:4100/boards/a")
        #expect(!message.contains("zebracorn") && !message.contains("secret") && !message.contains("@"))
    }

    @Test func newEntries() {
        #expect(ActivityEntry.streamLineTooLong(.standard).message == "stream-line-too-long http://127.0.0.1:4100")
        #expect(ActivityEntry.streamLineTooLong(.standard).category == .connection)
        #expect(ActivityEntry.withdrawnSummary.message == "withdrawn-summary")
        #expect(ActivityEntry.withdrawnAll.message == "withdrawn-all")
        #expect(ActivityEntry.withdrawnAll.category == .banner)
    }

    @Test func badgeEntriesOnEnteringAndLeavingNotConnected() {
        var presenter = DockPresenter()
        _ = presenter.update(to: DockState(badge: nil, iconConnected: true))
        // Connected with nothing waiting, then not connected: both entries even though no badge was shown.
        #expect(
            presenter.update(to: DockState(badge: nil, iconConnected: false)).map(\.message) == [
                "icon not-connected", "badge none",
            ])
        #expect(
            presenter.update(to: DockState(badge: 2, iconConnected: true)).map(\.message) == [
                "icon connected", "badge 2",
            ])
        #expect(presenter.update(to: DockState(badge: 2, iconConnected: true)).isEmpty)
        #expect(presenter.update(to: DockState(badge: 3, iconConnected: true)).map(\.message) == ["badge 3"])
    }

    @Test func lastKnownHeadings() {
        var snapshot = ConnectionSnapshot.initial(address: .standard)
        #expect(snapshot.menuHeading == "Not connected")
        #expect(snapshot.explanationListHeading == nil)
        snapshot.phase = .connected
        snapshot.isCurrent = true
        snapshot.hasRead = true
        snapshot.count = 3
        #expect(snapshot.menuHeading == "3 waiting for you")
        #expect(snapshot.explanationListHeading == "Waiting for you")
        snapshot.phase = .notConnected(.unreachable)
        snapshot.isCurrent = false
        #expect(snapshot.menuHeading == "Last known: 3 waiting (not connected)")
        #expect(snapshot.explanationListHeading == "Last known: 3 waiting (not connected)")
    }
}

@Suite struct ReadStagingTests {
    private func live(_ cards: [CardSnapshot]) -> WaitingStore {
        var store = WaitingStore()
        store.beginFullRead()
        _ = store.applyFullRead(boards: [BoardInfo(key: "alpha", name: "A")], cards: ["alpha": cards])
        return store
    }

    @Test func olderEventDoesNotUndoTheRead() {
        var store = live([])
        store.beginFullRead()
        _ = store.apply(MoveEvent(board: "alpha", card: "task-0001", lane: .approve, from: .inbox, revision: 2))
        _ = store.applyFullRead(
            boards: [BoardInfo(key: "alpha", name: "A")], cards: ["alpha": [snap("alpha", "task-0001", .implement, 3)]])
        #expect(store.count == 0)
    }

    @Test func failedReadLeavesTheHeldStateUnchanged() {
        var store = live([snap("alpha", "task-0001", .verify, 2)])
        store.beginFullRead()
        store.abandonFullRead()
        #expect(store.count == 1)
        store.beginBoardRead("alpha")
        store.abandonBoardRead("alpha")
        #expect(store.count == 1)
    }

    @Test func oneBoardReadReplacesThatBoard() {
        var store = WaitingStore()
        store.beginFullRead()
        _ = store.applyFullRead(
            boards: [BoardInfo(key: "alpha", name: "A"), BoardInfo(key: "beta", name: "B")],
            cards: [
                "alpha": [snap("alpha", "task-0001", .verify, 5), snap("alpha", "task-0002", .approve, 1)],
                "beta": [snap("beta", "task-0003", .approve, 1)],
            ])
        store.beginBoardRead("alpha")
        _ = store.applyCards([snap("alpha", "task-0001", .inbox, 1)], board: "alpha")
        #expect(store.count == 1)
        #expect(store.lane(of: ref("beta", "task-0003")) == .approve)
    }

    @Test func eventDuringABoardReadIsKept() {
        var store = live([snap("alpha", "task-0001", .inbox, 1)])
        store.beginBoardRead("alpha")
        _ = store.apply(MoveEvent(board: "alpha", card: "task-0001", lane: .verify, from: .inbox, revision: 2))
        _ = store.applyCards([snap("alpha", "task-0001", .inbox, 1)], board: "alpha")
        #expect(store.count == 1)
    }

    @Test func eventsBetweenReadsNeverGoBackwards() {
        var store = live([snap("alpha", "task-0001", .verify, 3)])
        _ = store.apply(MoveEvent(board: "alpha", card: "task-0001", lane: .implement, from: .verify, revision: 2))
        #expect(store.count == 1)
    }
}
