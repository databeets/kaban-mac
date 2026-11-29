import Foundation
import Synchronization

/// The categories of the activity log (spec `activity-log`).
public enum LogCategory: String, Sendable, CaseIterable {
    case connection
    case waiting
    case badge
    case banner
    case window
    case login
}

/// Why the app is not connected.
public enum NotConnectedReason: String, Sendable, Equatable {
    case unreachable
    case notKaban = "not-kaban"
    case refused
    /// A Kaban server without the overview.
    case tooOld = "too-old"
}

/// Why a full read starts (spec `activity-log`, "Waiting entries").
public enum RereadReason: String, Sendable {
    /// The first read of a connection attempt.
    case connect
    /// A read an event called for.
    case event
    /// The read 60 seconds after the last.
    case periodic
}

/// Why a banner was not posted.
public enum SkipReason: String, Sendable {
    case off
    case notAllowed = "not-allowed"
}

/// The one-launch overrides, by argument name.
public enum OverrideName: String, Sendable, CaseIterable {
    case serverAddress
    case showMenuBarItem
    case showBanners
}

/// What the board window shows instead of a page.
public enum ExplanationCase: String, Sendable, Equatable {
    case connecting
    case unreachable
    case notKaban = "not-kaban"
    case refused
    case noWebApp = "no-web-app"
    case stopped
}

/// The connection state as the log names it.
public enum LoggedState: Sendable, Equatable {
    case connecting
    case connected
    case notConnected(NotConnectedReason)
}

/// One activity log entry. No case takes a card title, a board name or a lane name, so none can reach the log.
public enum ActivityEntry: Sendable, Equatable {
    case state(LoggedState, ServerAddress)
    case overrideIgnored(OverrideName)
    case streamLineTooLong(ServerAddress)
    case streamSilent(ServerAddress)
    case count(Int)
    case reread(RereadReason)
    case badge(Int?)
    case icon(connected: Bool)
    case posted(CardRef)
    case postedSummary(Int)
    case withdrawn(CardRef)
    case withdrawnSummary
    case withdrawnAll
    case skipped(CardRef, SkipReason)
    case postFailed(CardRef, String, Int)
    case postFailedSummary(String, Int)
    case permission(NotificationPermissions)
    case permissionRequest(granted: Bool)
    case permissionRequestFailed(String, Int)
    /// The URL entries carry the configured server, which decides how much of the URL is logged (`loggable`).
    case load(URL, server: ServerAddress)
    case explain(ExplanationCase)
    case external(URL, server: ServerAddress)
    case blocked(URL, server: ServerAddress)
    case launched(LaunchKind)
    case loginItem(LoginItemStatus)
    case loginItemRefused(Int)

    public var category: LogCategory {
        switch self {
        case .state, .overrideIgnored, .streamLineTooLong, .streamSilent: .connection
        case .count, .reread: .waiting
        case .badge, .icon: .badge
        case .posted, .postedSummary, .withdrawn, .withdrawnSummary, .withdrawnAll, .skipped, .postFailed,
            .postFailedSummary, .permission, .permissionRequest, .permissionRequestFailed:
            .banner
        case .load, .explain, .external, .blocked: .window
        case .launched, .loginItem, .loginItemRefused: .login
        }
    }

    /// A web address as the log writes it (spec `activity-log`, "No card content in the log").
    ///
    /// For `http` and `https`: never the user name and password (credentials), the query string or the fragment
    /// (which may carry page content). The path is kept only for a page of the configured server, where it names a
    /// board; another site's address is written as scheme, host and port, since its path can carry anything the
    /// page put there. For every other scheme only the scheme, such as `data:` or `mailto:`: the rest of such an
    /// address is not a place but content, for example the text of a `data:` link or the recipient of a `mailto:`
    /// link, and it can be as long as the page likes.
    public static func loggable(_ url: URL, server: ServerAddress) -> String {
        let scheme = url.scheme?.lowercased() ?? ""
        guard scheme == "http" || scheme == "https",
            var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return scheme + ":" }
        parts.scheme = scheme
        parts.host = parts.host?.lowercased()
        parts.user = nil
        parts.password = nil
        parts.query = nil
        parts.fragment = nil
        // Same scheme, host and port, with port 80 equal whether written or not (and 127.0.0.1 on localhost).
        if !server.isWebOrigin(url) { parts.percentEncodedPath = "" }
        return parts.string ?? scheme + ":"
    }

    /// The entry's text, exactly as the spec writes it.
    public var message: String {
        switch self {
        case .state(.connecting, let address): "state connecting \(address)"
        case .state(.connected, let address): "state connected \(address)"
        case .state(.notConnected(let reason), let address): "state not-connected \(address) \(reason.rawValue)"
        case .overrideIgnored(let name): "override-ignored \(name.rawValue)"
        case .streamLineTooLong(let address): "stream-line-too-long \(address)"
        case .streamSilent(let address): "stream-silent \(address)"
        case .count(let count): "count \(count)"
        case .reread(let reason): "reread \(reason.rawValue)"
        case .badge(let count?): "badge \(count)"
        case .badge(nil): "badge none"
        case .icon(let connected): connected ? "icon connected" : "icon not-connected"
        case .posted(let ref): "posted \(ref)"
        case .postedSummary(let count): "posted-summary \(count)"
        case .withdrawn(let ref): "withdrawn \(ref)"
        case .withdrawnSummary: "withdrawn-summary"
        case .withdrawnAll: "withdrawn-all"
        case .skipped(let ref, let reason): "skipped \(ref) \(reason.rawValue)"
        case .postFailed(let ref, let domain, let code): "post-failed \(ref) \(domain) \(code)"
        case .postFailedSummary(let domain, let code): "post-failed-summary \(domain) \(code)"
        case .permission(let p):
            "permission authorization=\(p.authorization.rawValue) alert=\(p.alert.rawValue) sound=\(p.sound.rawValue) badge=\(p.badge.rawValue)"
        case .permissionRequest(let granted):
            "permission-request \(NotificationPermissions.requestedOptions.joined(separator: "+")) \(granted ? "granted" : "refused")"
        case .permissionRequestFailed(let domain, let code): "permission-request failed \(domain) \(code)"
        case .load(let url, let server): "load \(ActivityEntry.loggable(url, server: server))"
        case .explain(let explanation): "explain \(explanation.rawValue)"
        case .external(let url, let server): "external \(ActivityEntry.loggable(url, server: server))"
        case .blocked(let url, let server): "blocked \(ActivityEntry.loggable(url, server: server))"
        case .launched(.atLogin): "launched at-login"
        case .launched(.byPerson): "launched by-person"
        case .loginItem(let status): "login-item \(status.rawValue)"
        case .loginItemRefused(let code): "login-item refused \(code)"
        }
    }
}

/// Where entries go: the unified log in the app, a recorder in tests.
public protocol ActivityLogSink: Sendable {
    func write(_ entry: ActivityEntry)
}

/// Keeps every entry, for tests and for reading back.
public final class RecordingLogSink: ActivityLogSink {
    private let storage = Mutex<[ActivityEntry]>([])

    public init() {}

    public func write(_ entry: ActivityEntry) {
        storage.withLock { $0.append(entry) }
    }

    public var entries: [ActivityEntry] {
        storage.withLock { $0 }
    }

    public var messages: [String] {
        entries.map(\.message)
    }
}
