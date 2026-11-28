import Foundation
import KabanCore
import Observation

/// Writes kept settings to the app's defaults.
final class DefaultsBackend: SettingsBackend {
    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    func write(_ name: OverrideName, _ value: Any) {
        defaults.set(value, forKey: name.rawValue)
    }
}

/// The settings: kept in the app's defaults, overridable for one launch with command-line arguments that are
/// never saved (spec `app-settings`). No setter writes a value equal to the current one, and observers see a
/// change only when there is one (design decision 21); nothing observes the defaults themselves.
@MainActor @Observable final class AppSettings {
    private(set) var values: SettingsValues
    @ObservationIgnored private var model: SettingsModel
    @ObservationIgnored let ignoredOverrides: [OverrideName]

    init(defaults: UserDefaults = .standard, arguments: [String] = ProcessInfo.processInfo.arguments) {
        let domain = Bundle.main.bundleIdentifier ?? OSLogSink.subsystem
        let kept = SettingsValues.kept(defaults.persistentDomain(forName: domain) ?? [:])
        let result = kept.overridden(by: SettingsValues.overrideArguments(arguments))
        model = SettingsModel(values: result.values, backend: DefaultsBackend(defaults: defaults))
        values = result.values
        ignoredOverrides = result.ignored
    }

    var serverAddress: ServerAddress { values.serverAddress }

    var showMenuBarItem: Bool {
        get { values.showMenuBarItem }
        set { if model.setShowMenuBarItem(newValue) { values = model.values } }
    }

    var showBanners: Bool {
        get { values.showBanners }
        set { if model.setShowBanners(newValue) { values = model.values } }
    }

    /// Sets and keeps a new address; returns `false` and changes nothing when the text is refused.
    func setServerAddress(_ text: String) -> Bool {
        guard let address = ServerAddress(parsing: text) else { return false }
        if model.setServerAddress(address) { values = model.values }
        return true
    }
}
