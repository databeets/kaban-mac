import Foundation

/// The address of the one Kaban server the app talks to: `http`, host `127.0.0.1` or `localhost`, a port.
public struct ServerAddress: Hashable, Sendable, CustomStringConvertible {
    public let host: String
    public let port: Int

    /// `http://127.0.0.1:4100`, used when no address is set.
    public static let standard = ServerAddress(validHost: "127.0.0.1", port: 4100)

    public static let allowedHosts: Set<String> = ["127.0.0.1", "localhost"]

    /// The message shown under the address field when a value is refused.
    public static let refusalMessage =
        "Use http://127.0.0.1:<port> or http://localhost:<port>, with a port from 1 to 65535."

    private init(validHost: String, port: Int) {
        self.host = validHost
        self.port = port
    }

    /// Parses an address. Accepts only `http://`, then `127.0.0.1` or `localhost` (any letter case), a colon and
    /// a port from 1 to 65535, with at most one trailing `/`. Returns `nil` for anything else, including
    /// surrounding spaces.
    public init?(parsing text: String) {
        let scheme = "http://"
        guard text.count > scheme.count, text.prefix(scheme.count).lowercased() == scheme else { return nil }
        var rest = Substring(text.dropFirst(scheme.count))
        if rest.hasSuffix("/") {
            rest = rest.dropLast()
        }
        guard let colon = rest.lastIndex(of: ":") else { return nil }
        let host = rest[..<colon].lowercased()
        let portText = rest[rest.index(after: colon)...]
        guard ServerAddress.allowedHosts.contains(host) else { return nil }
        guard !portText.isEmpty, portText.count <= 5, portText.allSatisfy({ $0.isASCII && $0.isNumber }),
            let port = Int(portText), (1...65535).contains(port)
        else { return nil }
        self.init(validHost: host, port: port)
    }

    /// The address as the app writes it: `http://<host>:<port>`.
    public var description: String { "http://\(host):\(port)" }

    /// The origin's root URL, `http://<host>:<port>/`.
    public var rootURL: URL { URL(string: "\(description)/")! }

    /// The URL of an absolute path on this server, such as `/api/v1/events/stream`.
    public func url(path: String) -> URL {
        URL(string: description + path)!
    }

    /// The page for one board: `/boards/<key>`.
    public func boardURL(key: String) -> URL {
        url(path: "/boards/" + ServerAddress.pathComponent(key))
    }

    /// Whether a URL has exactly this address's scheme, host and port.
    public func isSameOrigin(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "http", let urlHost = url.host?.lowercased() else { return false }
        let urlPort = url.port ?? 80
        return urlHost == host && urlPort == port
    }

    static func pathComponent(_ text: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }
}
