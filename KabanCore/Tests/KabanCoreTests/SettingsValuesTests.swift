import Testing

@testable import KabanCore

@Suite struct SettingsValuesTests {
    @Test func defaults() {
        let values = SettingsValues.kept([:])
        #expect(values.serverAddress.description == "http://127.0.0.1:4100")
        #expect(!values.showMenuBarItem)
        #expect(values.showBanners)
    }

    @Test func keptValues() {
        let values = SettingsValues.kept([
            "serverAddress": "http://localhost:4999", "showMenuBarItem": true, "showBanners": false,
        ])
        #expect(values.serverAddress.description == "http://localhost:4999")
        #expect(values.showMenuBarItem)
        #expect(!values.showBanners)
    }

    @Test func overrides() {
        let arguments = SettingsValues.overrideArguments([
            "/x/Kaban", "-serverAddress", "http://127.0.0.1:4999", "-showMenuBarItem", "YES", "-showBanners", "NO",
            "-NSDocumentRevisionsDebugMode", "YES",
        ])
        let result = SettingsValues.defaults.overridden(by: arguments)
        #expect(result.values.serverAddress.description == "http://127.0.0.1:4999")
        #expect(result.values.showMenuBarItem)
        #expect(!result.values.showBanners)
        #expect(result.applied == [.serverAddress, .showMenuBarItem, .showBanners])
        #expect(result.ignored.isEmpty)
    }

    @Test func invalidOverridesAreIgnored() {
        let arguments = SettingsValues.overrideArguments([
            "-serverAddress", "https://example.org", "-showBanners", "maybe",
        ])
        let result = SettingsValues.defaults.overridden(by: arguments)
        #expect(result.values == .defaults)
        #expect(result.ignored == [.serverAddress, .showBanners])
    }
}

final class RecordingBackend: SettingsBackend {
    var writes: [(OverrideName, String)] = []

    func write(_ name: OverrideName, _ value: Any) {
        writes.append((name, "\(value)"))
    }
}

@Suite struct SettingsModelTests {
    @Test func settingTheCurrentValueWritesNothing() {
        let backend = RecordingBackend()
        var model = SettingsModel(values: .defaults, backend: backend)
        let changed = [model.setShowMenuBarItem(false), model.setShowBanners(true), model.setServerAddress(.standard)]
        #expect(changed == [false, false, false])
        #expect(backend.writes.isEmpty)
        #expect(model.values == .defaults)
    }

    @Test func changesAreWrittenOnce() {
        let backend = RecordingBackend()
        var model = SettingsModel(values: .defaults, backend: backend)
        for _ in 0..<10 {
            model.setShowMenuBarItem(true)
            model.setShowBanners(false)
        }
        #expect(backend.writes.map(\.0) == [.showMenuBarItem, .showBanners])
        let changed = model.setServerAddress(ServerAddress(parsing: "http://localhost:4999")!)
        #expect(changed)
        #expect(backend.writes.last?.1 == "http://localhost:4999")
    }
}
