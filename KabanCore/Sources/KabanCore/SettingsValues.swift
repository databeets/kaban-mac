import Foundation

/// The three settings, resolved from the kept values and the one-launch overrides (spec `app-settings`).
public struct SettingsValues: Equatable, Sendable {
    public var serverAddress: ServerAddress
    public var showMenuBarItem: Bool
    public var showBanners: Bool

    public static let defaults = SettingsValues(serverAddress: .standard, showMenuBarItem: false, showBanners: true)

    public init(serverAddress: ServerAddress, showMenuBarItem: Bool, showBanners: Bool) {
        self.serverAddress = serverAddress
        self.showMenuBarItem = showMenuBarItem
        self.showBanners = showBanners
    }

    /// Reads a kept value: a string address, a Boolean switch. Anything unreadable falls back to the default.
    public static func kept(_ stored: [String: Any]) -> SettingsValues {
        var values = SettingsValues.defaults
        if let text = stored[OverrideName.serverAddress.rawValue] as? String,
            let address = ServerAddress(parsing: text)
        {
            values.serverAddress = address
        }
        if let flag = stored[OverrideName.showMenuBarItem.rawValue] as? Bool { values.showMenuBarItem = flag }
        if let flag = stored[OverrideName.showBanners.rawValue] as? Bool { values.showBanners = flag }
        return values
    }

    /// Applies one-launch overrides given as text (`-serverAddress <address>`, `-showMenuBarItem YES|NO`,
    /// `-showBanners YES|NO`). Returns the overridden names and the ignored ones.
    public func overridden(by arguments: [String: String]) -> (
        values: SettingsValues, applied: Set<OverrideName>, ignored: [OverrideName]
    ) {
        var values = self
        var applied: Set<OverrideName> = []
        var ignored: [OverrideName] = []
        for name in OverrideName.allCases {
            guard let text = arguments[name.rawValue] else { continue }
            switch name {
            case .serverAddress:
                if let address = ServerAddress(parsing: text) {
                    values.serverAddress = address
                    applied.insert(name)
                } else {
                    ignored.append(name)
                }
            case .showMenuBarItem, .showBanners:
                guard let flag = SettingsValues.flag(text) else {
                    ignored.append(name)
                    continue
                }
                if name == .showMenuBarItem { values.showMenuBarItem = flag } else { values.showBanners = flag }
                applied.insert(name)
            }
        }
        return (values, applied, ignored)
    }

    static func flag(_ text: String) -> Bool? {
        switch text.uppercased() {
        case "YES": true
        case "NO": false
        default: nil
        }
    }

    /// Picks the overrides out of command-line arguments: `-name value` pairs.
    public static func overrideArguments(_ arguments: [String]) -> [String: String] {
        var found: [String: String] = [:]
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            if argument.hasPrefix("-"), let name = OverrideName(rawValue: String(argument.dropFirst())) {
                found[name.rawValue] = index + 1 < arguments.count ? arguments[index + 1] : ""
                index += 2
            } else {
                index += 1
            }
        }
        return found
    }
}

/// Where kept settings are written: the app's defaults in the app, a recorder in tests.
public protocol SettingsBackend: AnyObject {
    func write(_ name: OverrideName, _ value: Any)
}

/// The settings with the rule of design decision 21: no setter writes a value equal to the current one. Each
/// setter returns whether anything changed, so the app updates what observers see only then.
public struct SettingsModel {
    public private(set) var values: SettingsValues
    private let backend: any SettingsBackend

    public init(values: SettingsValues, backend: any SettingsBackend) {
        self.values = values
        self.backend = backend
    }

    @discardableResult
    public mutating func setShowMenuBarItem(_ on: Bool) -> Bool {
        guard on != values.showMenuBarItem else { return false }
        values.showMenuBarItem = on
        backend.write(.showMenuBarItem, on)
        return true
    }

    @discardableResult
    public mutating func setShowBanners(_ on: Bool) -> Bool {
        guard on != values.showBanners else { return false }
        values.showBanners = on
        backend.write(.showBanners, on)
        return true
    }

    /// Sets a parsed address; `false` when it equals the current one, `nil`-free by construction.
    @discardableResult
    public mutating func setServerAddress(_ address: ServerAddress) -> Bool {
        guard address != values.serverAddress else { return false }
        values.serverAddress = address
        backend.write(.serverAddress, address.description)
        return true
    }
}
