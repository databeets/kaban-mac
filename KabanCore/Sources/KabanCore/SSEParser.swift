import Foundation

/// One server-sent events message.
public struct SSEMessage: Equatable, Sendable {
    public var event: String
    public var data: String
    /// The last event ID buffer of the SSE standard: the id of this message, or the one an earlier message left.
    public var id: String?
    /// Whether this message carried a non-empty `id` line of its own (design decision 7). Only then is `id` this
    /// message's own id; a message without one, such as a ping, never counts as an event.
    public var hasOwnID: Bool

    public init(event: String, data: String, id: String?, hasOwnID: Bool = false) {
        self.event = event
        self.data = data
        self.id = id
        self.hasOwnID = hasOwnID
    }

    /// The message's own id, or `nil` when it has none.
    public var ownID: String? {
        hasOwnID ? id : nil
    }
}

/// The server-sent events framing, fed byte by byte: lines ended by CR, LF or CRLF; `event:`, `data:` and `id:`
/// fields; comment lines starting with `:`; a blank line dispatches the message. A message not followed by a
/// blank line is never dispatched.
public struct SSEParser: Sendable {
    /// The longest line accepted, not counting its line end: the server's own request-body limit, so no event it
    /// emits can need more.
    public static let lineLimit = 1_048_576

    /// Set once a line grew past `lineLimit`; the parser then ignores everything after it.
    public private(set) var lineTooLong = false
    private var line: [UInt8] = []
    private var lastWasCR = false
    private var atStart = true
    private var eventType = ""
    private var dataLines: [String] = []
    private var hasData = false
    private var hasOwnID = false
    private var lastEventID: String?

    public init() {}

    /// Feeds bytes and returns the messages they complete.
    public mutating func feed<Bytes: Sequence>(_ bytes: Bytes) -> [SSEMessage] where Bytes.Element == UInt8 {
        var messages: [SSEMessage] = []
        guard !lineTooLong else { return messages }
        for byte in bytes {
            if lastWasCR {
                lastWasCR = false
                if byte == 0x0A { continue }
            }
            switch byte {
            case 0x0D:
                lastWasCR = true
                if let message = endLine() { messages.append(message) }
            case 0x0A:
                if let message = endLine() { messages.append(message) }
            default:
                guard line.count < SSEParser.lineLimit else {
                    lineTooLong = true
                    line.removeAll()
                    return messages
                }
                line.append(byte)
            }
        }
        return messages
    }

    private mutating func endLine() -> SSEMessage? {
        var bytes = line
        line.removeAll(keepingCapacity: true)
        if atStart {
            atStart = false
            if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes.removeFirst(3) }
        }
        if bytes.isEmpty { return dispatch() }
        if bytes.first == 0x3A { return nil }  // comment
        let text = String(decoding: bytes, as: UTF8.self)
        let field: Substring
        var value: Substring
        if let colon = text.firstIndex(of: ":") {
            field = text[..<colon]
            value = text[text.index(after: colon)...]
            if value.first == " " { value = value.dropFirst() }
        } else {
            field = Substring(text)
            value = ""
        }
        switch field {
        case "event": eventType = String(value)
        case "data":
            dataLines.append(String(value))
            hasData = true
        case "id":
            if !value.contains("\0") {
                lastEventID = String(value)
                hasOwnID = !value.isEmpty
            }
        default: break
        }
        return nil
    }

    private mutating func dispatch() -> SSEMessage? {
        defer {
            eventType = ""
            dataLines.removeAll()
            hasData = false
            hasOwnID = false
        }
        guard hasData else { return nil }
        let type = eventType.isEmpty ? "message" : eventType
        return SSEMessage(
            event: type, data: dataLines.joined(separator: "\n"), id: lastEventID, hasOwnID: hasOwnID)
    }
}
