import KabanCore
import SwiftUI

/// Scenes: the settings window and the optional menu bar item. The board window is an AppKit window owned by
/// `BoardWindowModel`, so the Dock, banners and menus can open it at a board (README, "Deviations from the design").
@main
struct KabanApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel.shared

    var body: some Scene {
        Settings {
            SettingsView(model: model)
        }
        .commands {
            CommandGroup(after: .toolbar) {
                Button("Reload") { model.board.recheck() }
                    .keyboardShortcut("r")
            }
            CommandGroup(before: .windowList) {
                Button("Open Board") { model.showBoard(nil) }
                Divider()
            }
            CommandGroup(replacing: .newItem) {}
        }

        MenuBarExtra(
            isInserted: Binding(get: { model.settings.showMenuBarItem }, set: { model.setShowMenuBarItem($0) })
        ) {
            MenuBarContent(model: model)
        } label: {
            MenuBarLabel(model: model)
        }
    }
}
