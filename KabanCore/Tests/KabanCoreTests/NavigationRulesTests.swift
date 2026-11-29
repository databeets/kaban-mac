import Foundation
import Testing

@testable import KabanCore

@Suite struct NavigationRulesTests {
    let address = ServerAddress(parsing: "http://127.0.0.1:4100")!

    private func verdict(_ text: String, mainFrame: Bool = true, clicked: Bool = true) -> NavigationVerdict {
        NavigationRules.verdict(for: URL(string: text), mainFrame: mainFrame, userClicked: clicked, address: address)
    }

    @Test func sameOriginLoadsInTheWindow() {
        #expect(verdict("http://127.0.0.1:4100/") == .allow)
        #expect(verdict("http://127.0.0.1:4100/boards/alpha") == .allow)
        #expect(verdict("http://127.0.0.1:4100/boards/alpha", mainFrame: false) == .allow)
    }

    @Test func otherSitesGoToTheDefaultApp() {
        #expect(verdict("https://example.org/") == .external(URL(string: "https://example.org/")!))
        #expect(verdict("http://127.0.0.1:4999/") == .external(URL(string: "http://127.0.0.1:4999/")!))
        #expect(verdict("http://localhost:4100/") == .external(URL(string: "http://localhost:4100/")!))
        #expect(verdict("mailto:someone@example.org") == .external(URL(string: "mailto:someone@example.org")!))
    }

    @Test func otherSchemesAreBlocked() {
        #expect(verdict("ftp://example.org/") == .blocked(URL(string: "ftp://example.org/")!))
        #expect(verdict("file:///etc/hosts") == .blocked(URL(string: "file:///etc/hosts")!))
        #expect(verdict("javascript:alert(1)") == .blocked(URL(string: "javascript:alert(1)")!))
    }

    @Test func scriptNavigationToAnotherSiteIsBlocked() {
        #expect(verdict("https://example.org/", clicked: false) == .blocked(URL(string: "https://example.org/")!))
        #expect(verdict("mailto:a@example.org", clicked: false) == .blocked(URL(string: "mailto:a@example.org")!))
        #expect(verdict("http://127.0.0.1:4100/boards/beta", clicked: false) == .allow)
    }

    @Test func subframesAreNeverHandedOn() {
        #expect(verdict("https://example.org/", mainFrame: false) == .blocked(URL(string: "https://example.org/")!))
        #expect(verdict("about:blank", mainFrame: false) == .allow)
    }

    @Test func noAddress() {
        #expect(NavigationRules.verdict(for: nil, mainFrame: true, userClicked: true, address: address) == .ignore)
    }

    @Test func contentRulesExemptOnlyTheServer() throws {
        let json = NavigationRules.contentRules(for: address)
        let rules = try #require(
            try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: [String: String]]])
        #expect(rules.count == 4)
        #expect(!json.contains("|"))
        #expect(rules[0]["trigger"]?["url-filter"] == ".*")
        #expect(rules[0]["action"]?["type"] == "block")
        let pattern = try #require(rules[1]["trigger"]?["url-filter"])
        #expect(pattern == #"^http://127\.0\.0\.1:4100/"#)
        let regex = try NSRegularExpression(pattern: pattern)
        func matches(_ text: String) -> Bool {
            regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
        }
        #expect(matches("http://127.0.0.1:4100/app.js"))
        #expect(!matches("http://127.0.0.1:41000/app.js"))
        #expect(!matches("http://127.0.0.1:4101/app.js"))
        #expect(!matches("http://127x0.0.1:4100/"))
    }

    /// WebKit writes a URL on port 80 without the port, so the server's own pages arrive as `http://localhost/...`.
    @Test(arguments: ["HTTP://LOCALHOST:80", "http://localhost:80", "Http://LocalHost:80/"])
    func serverOnPort80IsAllowedWithOrWithoutThePort(text: String) throws {
        let address = try #require(ServerAddress(parsing: text))
        func verdict(_ url: String, clicked: Bool = false) -> NavigationVerdict {
            NavigationRules.verdict(for: URL(string: url), mainFrame: true, userClicked: clicked, address: address)
        }
        for url in [
            "http://localhost/", "http://localhost:80/", "HTTP://LOCALHOST/boards/alpha", "http://LocalHost:80/x",
        ] {
            #expect(verdict(url) == .allow, "\(url)")
        }
        #expect(verdict("http://localhost:8080/") == .blocked(URL(string: "http://localhost:8080/")!))
        // The web app's token dialog links from `localhost` to `127.0.0.1` on the same port, so it stays in-window.
        #expect(verdict("http://127.0.0.1/", clicked: true) == .allow)
        #expect(verdict("http://127.0.0.1:80/", clicked: false) == .allow)
        #expect(verdict("http://127.0.0.1:8080/", clicked: true) == .external(URL(string: "http://127.0.0.1:8080/")!))
        #expect(verdict("https://localhost/") == .blocked(URL(string: "https://localhost/")!))
    }

    @Test func localhostAllowsSamePortLoopbackIPAndExemptsContentRules() throws {
        let localhost = try #require(ServerAddress(parsing: "http://localhost:4100"))
        func verdict(_ text: String, mainFrame: Bool = true, clicked: Bool = true) -> NavigationVerdict {
            NavigationRules.verdict(
                for: URL(string: text), mainFrame: mainFrame, userClicked: clicked, address: localhost)
        }
        #expect(verdict("http://127.0.0.1:4100/") == .allow)
        #expect(verdict("http://127.0.0.1:4100/boards/alpha/cards/task-0001", clicked: false) == .allow)
        #expect(verdict("http://127.0.0.1:4100/frame", mainFrame: false, clicked: false) == .allow)
        #expect(verdict("http://127.0.0.1:4999/") == .external(URL(string: "http://127.0.0.1:4999/")!))
        #expect(verdict("https://127.0.0.1:4100/") == .external(URL(string: "https://127.0.0.1:4100/")!))
        #expect(verdict("http://127.0.0.1/") == .external(URL(string: "http://127.0.0.1/")!))

        #expect(try exempted("http://localhost:4100/app.js", by: localhost))
        #expect(try exempted("http://127.0.0.1:4100/app.js", by: localhost))
        #expect(try !exempted("http://127.0.0.1:41000/app.js", by: localhost))
        #expect(try !exempted("http://127.0.0.1:4999/app.js", by: localhost))
        #expect(try !exempted("https://127.0.0.1:4100/app.js", by: localhost))
        #expect(try !exempted("http://127.0.0.1.evil.org:4100/", by: localhost))

        let port80 = try #require(ServerAddress(parsing: "HTTP://LOCALHOST:80"))
        #expect(try exempted("http://127.0.0.1/", by: port80))
        #expect(try exempted("http://127.0.0.1:80/app.js", by: port80))
        #expect(try !exempted("http://127.0.0.1:8080/", by: port80))
        #expect(try !exempted("http://localhost:4100/", by: address))
    }

    /// Whether a load of `url` is exempt from the content rules' block, matched as WebKit matches `url-filter`
    /// (without regard to letter case, since no rule asks otherwise).
    private func exempted(_ url: String, by address: ServerAddress) throws -> Bool {
        let json = NavigationRules.contentRules(for: address)
        #expect(!json.contains("url-filter-is-case-sensitive"))
        let rules = try #require(
            try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: [String: String]]])
        #expect(rules.first?["action"]?["type"] == "block")
        let patterns = rules.filter { $0["action"]?["type"] == "ignore-previous-rules" }
            .compactMap { $0["trigger"]?["url-filter"] }
        return try patterns.contains { pattern in
            let regex = try NSRegularExpression(pattern: pattern, options: .caseInsensitive)
            return regex.firstMatch(in: url, range: NSRange(url.startIndex..., in: url)) != nil
        }
    }

    @Test(arguments: ["HTTP://LOCALHOST:80", "http://127.0.0.1:80"])
    func contentRulesExemptPort80WithOrWithoutThePort(text: String) throws {
        let address = try #require(ServerAddress(parsing: text))
        let host = address.host
        for url in ["http://\(host)/", "http://\(host):80/", "http://\(host)/app.js", "HTTP://\(host.uppercased())/"] {
            #expect(try exempted(url, by: address), "\(url)")
        }
        for url in ["http://\(host):8080/", "http://\(host):81/", "https://\(host)/", "http://\(host).evil.org/"] {
            #expect(try !exempted(url, by: address), "\(url)")
        }
    }

    @Test func noPortlessExemptionOnOtherPorts() throws {
        #expect(try exempted("http://127.0.0.1:4100/", by: address))
        #expect(try !exempted("http://127.0.0.1/", by: address))
    }
}
