import AppKit
import KabanCore
import UserNotifications

/// `UNUserNotificationCenter` behind the core's `NotificationCenterClient`; every rule (when to ask, what to log,
/// what to withdraw) is in `NotificationService` in the core.
@MainActor final class UserNotificationsClient: NotificationCenterClient {
    private let center = UNUserNotificationCenter.current()

    func permissions() async -> NotificationPermissions {
        UserNotificationsClient.permissions(await center.notificationSettings())
    }

    func requestAlertSoundBadge() async throws -> Bool {
        try await center.requestAuthorization(options: [.alert, .sound, .badge])
    }

    func add(_ request: BannerRequest) async throws {
        let content = UNMutableNotificationContent()
        content.title = request.title
        if let subtitle = request.subtitle { content.subtitle = subtitle }
        if let body = request.body { content.body = body }
        if let thread = request.threadIdentifier { content.threadIdentifier = thread }
        content.sound = .default
        var info: [String: Any] = [:]
        for (key, values) in request.userInfo {
            info[key] = key == "cards" ? values : (values.first ?? "")
        }
        content.userInfo = info
        try await center.add(UNNotificationRequest(identifier: request.identifier, content: content, trigger: nil))
    }

    func remove(identifiers: [String]) {
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    func removeAll() {
        center.removeAllDeliveredNotifications()
        center.removeAllPendingNotificationRequests()
    }

    func delivered() async -> [DeliveredBanner] {
        await center.deliveredNotifications().compactMap(UserNotificationsClient.delivered)
    }

    static func delivered(_ notification: UNNotification) -> DeliveredBanner? {
        let request = notification.request
        if request.identifier == BannerLedger.summaryIdentifier { return .summary }
        guard request.identifier.hasPrefix("needs-input.") else { return nil }
        let info = request.content.userInfo
        if let board = info["board"] as? String, let card = info["card"] as? String {
            return .card(CardRef(board: board, card: card))
        }
        // Banners of the first build carried only the board; the card id (no dots) ends the identifier.
        let rest = request.identifier.dropFirst("needs-input.".count)
        guard let dot = rest.lastIndex(of: ".") else { return nil }
        return .card(CardRef(board: String(rest[..<dot]), card: String(rest[rest.index(after: dot)...])))
    }

    static func permissions(_ settings: UNNotificationSettings) -> NotificationPermissions {
        let authorization: AuthorizationState =
            switch settings.authorizationStatus {
            case .authorized: .authorized
            case .denied: .denied
            case .provisional: .provisional
            case .ephemeral: .ephemeral
            case .notDetermined: .notDetermined
            @unknown default: .denied
            }
        return NotificationPermissions(
            authorization: authorization, alert: setting(settings.alertSetting), sound: setting(settings.soundSetting),
            badge: setting(settings.badgeSetting))
    }

    private static func setting(_ value: UNNotificationSetting) -> PermissionSetting {
        switch value {
        case .enabled: .enabled
        case .disabled: .disabled
        case .notSupported: .notSupported
        @unknown default: .notSupported
        }
    }
}

/// The notification centre's delegate: foreground presentation and clicks; and opening the system's settings.
@MainActor final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    var onOpen: ((BannerDestination) -> Void)?

    /// Must be called before launch finishes, so that a click that launches the app is delivered.
    func install() {
        UNUserNotificationCenter.current().delegate = self
    }

    func openSystemNotificationSettings() {
        let candidates = [
            "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(OSLogSink.subsystem)",
            "x-apple.systempreferences:com.apple.Notifications-Settings.extension",
            "x-apple.systempreferences:",
        ]
        for text in candidates {
            if let url = URL(string: text), NSWorkspace.shared.open(url) { return }
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        let request = response.notification.request
        let info = request.content.userInfo
        let destination = BannerDestination.from(
            identifier: request.identifier,
            board: info["board"] as? String,
            card: info["card"] as? String)
        await MainActor.run {
            self.onOpen?(destination)
        }
    }
}
