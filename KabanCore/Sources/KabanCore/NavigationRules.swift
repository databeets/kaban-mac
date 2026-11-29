import Foundation

/// What the board window does with a navigation (spec `board-window`).
public enum NavigationVerdict: Equatable, Sendable {
    /// Same origin as the server: load it in the window.
    case allow
    /// Another site with `http`, `https` or `mailto`: cancel, and hand it to the system's default app.
    case external(URL)
    /// Anything else: cancel, and hand it to nobody.
    case blocked(URL)
    /// No address at all: nothing to do.
    case ignore
}

public enum NavigationRules {
    /// Decides a navigation in the main frame, or in a subframe. Another site is handed to the default app only when
    /// the person clicked a link to it in the main frame (`userClicked`: WebKit's `.linkActivated`); a navigation or
    /// a new window started by the page's script, or a subframe, is blocked.
    public static func verdict(
        for url: URL?, mainFrame: Bool, userClicked: Bool, address: ServerAddress
    ) -> NavigationVerdict {
        guard let url else { return .ignore }
        if address.isWebOrigin(url) { return .allow }
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "about" {
            return ["about:blank", "about:srcdoc"].contains(url.absoluteString) ? .allow : .blocked(url)
        }
        guard mainFrame, userClicked, ["http", "https", "mailto"].contains(scheme) else { return .blocked(url) }
        return .external(url)
    }

    /// The content rule list for the web view: block every load, then exempt the server's origin (including
    /// `127.0.0.1` when configured with `localhost`) and inline `data:` and `blob:` resources, so a page cannot load
    /// anything from another origin.
    public static func contentRules(for address: ServerAddress) -> String {
        // The host is 127.0.0.1 or localhost and the port is digits, so escaping the dots is enough.
        let hosts =
            address.host == "localhost"
            ? ["localhost", "127\\.0\\.0\\.1"]
            : [address.host.replacingOccurrences(of: ".", with: "\\.")]
        var patterns: [String] = []
        for host in hosts {
            patterns.append("^http://\(host):\(address.port)/")
            // WebKit writes a URL on the default port without it (`http://localhost/` for `http://localhost:80/`), so
            // for port 80 the server's own pages arrive in that form too, and must be exempt in both.
            if address.port == 80 { patterns.append("^http://\(host)/") }
        }
        // WebKit's content-blocker regular expressions have no alternation, hence one rule per pattern.
        patterns += ["^data:", "^blob:"]
        let rules: [[String: Any]] =
            [["trigger": ["url-filter": ".*"], "action": ["type": "block"]]]
            + patterns.map { ["trigger": ["url-filter": $0], "action": ["type": "ignore-previous-rules"]] }
        let data = (try? JSONSerialization.data(withJSONObject: rules, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
}
