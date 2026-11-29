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

    /// The page for one card on a board: `/boards/<key>/cards/<id>`.
    public func cardURL(board: String, card: String) -> URL {
        url(path: "/boards/\(ServerAddress.pathComponent(board))/cards/\(ServerAddress.pathComponent(card))")
    }

    /// Resolves a board or card target to its page URL, falling back to the board page or `/` when a segment is
    /// missing or invalid.
    public func targetURL(boardKey: String?, cardID: String? = nil) -> URL {
        guard let board = ServerAddress.validPathSegment(boardKey) else { return rootURL }
        guard let card = ServerAddress.validPathSegment(cardID) else { return boardURL(key: board) }
        return cardURL(board: board, card: card)
    }

    /// This address with host `127.0.0.1` on the same port (the same value when `host` is already `127.0.0.1`).
    public var loopbackIPAddress: ServerAddress {
        host == "127.0.0.1" ? self : ServerAddress(validHost: "127.0.0.1", port: port)
    }

    /// Whether a URL has exactly this address's scheme, host and port.
    public func isSameOrigin(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "http", let urlHost = url.host?.lowercased() else { return false }
        let urlPort = url.port ?? 80
        return urlHost == host && urlPort == port
    }

    /// Whether a URL is on this server's origin for the board window: the server's exact origin, or `127.0.0.1` on
    /// the same scheme and port when configured with `localhost` (so the web app's token link stays in the window
    /// instead of opening the browser).
    public func isWebOrigin(_ url: URL) -> Bool {
        if isSameOrigin(url) { return true }
        guard host == "localhost", url.scheme?.lowercased() == "http", url.host?.lowercased() == "127.0.0.1"
        else { return false }
        return (url.port ?? 80) == port
    }

    static func validPathSegment(_ text: String?) -> String? {
        guard let text, !text.isEmpty, text != ".", text != "..",
            text.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) })
        else { return nil }
        return text
    }

    static func pathComponent(_ text: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }
}
