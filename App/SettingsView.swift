import KabanCore
import SwiftUI

/// The settings window (spec `app-settings`).
struct SettingsView: View {
    let model: AppModel
    @State private var addressText = ""
    @State private var refused = false
    @FocusState private var addressFocused: Bool

    var body: some View {
        let snapshot = model.snapshot
        Form {
            Section {
                TextField("Server address", text: $addressText)
                    .textFieldStyle(.roundedBorder)
                    .focused($addressFocused)
                    .onSubmit(commitAddress)
                    .accessibilityLabel("Server address")
                    .accessibilityIdentifier("settings.serverAddress")
                if refused {
                    Text(ServerAddress.refusalMessage)
                        .font(.callout)
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("settings.serverAddress.error")
                }
            }
            // Checkboxes, not switches (the owner's choice): a grouped form would otherwise draw switches.
            Section {
                Toggle(
                    "Show in menu bar",
                    isOn: Binding(get: { model.settings.showMenuBarItem }, set: { model.setShowMenuBarItem($0) })
                )
                .toggleStyle(.checkbox)
                .accessibilityLabel("Show in menu bar")
                .accessibilityIdentifier("settings.showMenuBarItem")
                Toggle(
                    "Show banners for questions",
                    isOn: Binding(get: { model.settings.showBanners }, set: { model.setShowBanners($0) })
                )
                .toggleStyle(.checkbox)
                .accessibilityLabel("Show banners for questions")
                .accessibilityIdentifier("settings.showBanners")
                Toggle(
                    "Open at Login",
                    isOn: Binding(get: { model.loginItemState.isOn }, set: { model.setOpenAtLogin($0) })
                )
                .toggleStyle(.checkbox)
                .disabled(model.loginItemState.isDisabled)
                .accessibilityLabel("Open at Login")
                .accessibilityIdentifier("settings.openAtLogin")
                if let message = model.loginItemState.message {
                    HStack {
                        Text(message)
                            .font(.callout)
                            .accessibilityIdentifier("settings.openAtLogin.message")
                        if model.loginItemState.offersSettings {
                            Button("Open Login Items Settings") { model.openLoginItemsSettings() }
                                .accessibilityIdentifier("settings.openLoginItems")
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.permission.bannerLine)
                        .accessibilityIdentifier("settings.permission")
                    if let badgeLine = model.permission.badgeLine {
                        Text(badgeLine)
                            .accessibilityIdentifier("settings.badge")
                    }
                    if let hint = model.permission.menuBarHint(showMenuBarItem: model.settings.showMenuBarItem) {
                        Text(hint)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("settings.badgeHint")
                    }
                    if model.permission.offersSystemSettings {
                        Button("Open System Settings") { model.openSystemNotificationSettings() }
                            .accessibilityIdentifier("settings.openSystemSettings")
                    }
                }
            }
            Section {
                Text(snapshot.statusLine)
                    .accessibilityIdentifier("settings.status")
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .onAppear {
            addressText = model.settings.serverAddress.description
            refused = false
            model.settingsWindowOpen = true
            model.refreshPermission()
            model.refreshLoginItem()
        }
        .onDisappear { model.settingsWindowOpen = false }
        .onChange(of: addressFocused) { _, focused in
            if !focused { commitAddress() }
        }
    }

    private func commitAddress() {
        if addressText.trimmingCharacters(in: .whitespaces) == model.settings.serverAddress.description {
            refused = false
            return
        }
        refused = !model.setServerAddress(addressText)
        if !refused { addressText = model.settings.serverAddress.description }
    }
}
