import Foundation

/// One of the system's per-app notification settings (`UNNotificationSetting`).
public enum PermissionSetting: String, Sendable, Equatable {
    case enabled
    case disabled
    case notSupported = "not-supported"
}

/// The system's answer about the app's notifications (`UNAuthorizationStatus`).
public enum AuthorizationState: String, Sendable, Equatable {
    case notDetermined = "not-asked"
    case denied
    case authorized
    case provisional
    case ephemeral
}

/// What the system reports about Kaban's notifications, including the badge setting. The Dock draws an app's
/// `NSDockTile.badgeLabel` only while the app's notification badge setting is on (confirmed on 2026-11-28: no badge
/// while Kaban was allowed for alerts and sound only; the badge appeared once the request included it).
public struct NotificationPermissions: Sendable, Equatable {
    public var authorization: AuthorizationState
    public var alert: PermissionSetting
    public var sound: PermissionSetting
    public var badge: PermissionSetting

    public init(
        authorization: AuthorizationState, alert: PermissionSetting, sound: PermissionSetting, badge: PermissionSetting
    ) {
        self.authorization = authorization
        self.alert = alert
        self.sound = sound
        self.badge = badge
    }

    public static let notAsked = NotificationPermissions(
        authorization: .notDetermined, alert: .notSupported, sound: .notSupported, badge: .notSupported)

    /// The options the app asks for: alerts, sound and the Dock badge.
    public static let requestedOptions = ["alert", "sound", "badge"]

    private var isAuthorized: Bool { authorization == .authorized || authorization == .ephemeral }

    public var bannersAllowed: Bool { isAuthorized && alert != .disabled }

    public var badgesAllowed: Bool {
        (isAuthorized || authorization == .provisional) && badge == .enabled
    }

    /// Ask when the system has never asked, or when an earlier request did not include the badge (the first build
    /// asked for alerts and sound only, so the system offers no badge setting for it).
    public var shouldRequest: Bool {
        authorization == .notDetermined || (isAuthorized && badge == .notSupported)
    }

    /// The settings window's banner line (spec `app-settings`).
    public var bannerLine: String {
        switch authorization {
        case .notDetermined: "Kaban has not asked to show banners yet"
        case _ where bannersAllowed: "Banners are allowed"
        default: "Banners are not allowed in System Settings"
        }
    }

    /// The settings window's badge line, or `nil` while Dock badges are on.
    public var badgeLine: String? {
        if badgesAllowed { return nil }
        if authorization == .notDetermined { return "Kaban has not asked to show its Dock badge yet" }
        return "Dock badges are turned off for Kaban in System Settings"
    }

    /// The hint under the Dock badge line while the badge cannot show and the menu bar item is off (spec
    /// `app-settings`, "Count without the Dock badge").
    public static let menuBarHint = "Turn on Show in menu bar to see the count without the Dock badge."

    public func menuBarHint(showMenuBarItem: Bool) -> String? {
        badgesAllowed || showMenuBarItem ? nil : NotificationPermissions.menuBarHint
    }

    /// Whether to offer `Open System Settings` (Notifications).
    public var offersSystemSettings: Bool {
        authorization != .notDetermined && (!bannersAllowed || !badgesAllowed)
    }
}
