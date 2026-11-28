import Testing

@testable import KabanCore

@Suite struct NotificationPermissionsTests {
    private func p(_ a: AuthorizationState, alert: PermissionSetting = .enabled, badge: PermissionSetting)
        -> NotificationPermissions
    {
        NotificationPermissions(authorization: a, alert: alert, sound: .enabled, badge: badge)
    }

    @Test func firstBuildsRegistrationHasNoBadge() {
        // What the system holds for the first build: alerts and sound allowed, the badge never requested.
        let held = p(.authorized, badge: .notSupported)
        #expect(held.bannersAllowed)
        #expect(!held.badgesAllowed)
        #expect(held.shouldRequest)
        #expect(held.badgeLine == "Dock badges are turned off for Kaban in System Settings")
        #expect(held.offersSystemSettings)
    }

    @Test func badgeOffInSystemSettings() {
        let held = p(.authorized, badge: .disabled)
        #expect(!held.badgesAllowed)
        #expect(!held.shouldRequest)
        #expect(held.badgeLine == "Dock badges are turned off for Kaban in System Settings")
        #expect(held.offersSystemSettings)
    }

    @Test func everythingOn() {
        let held = p(.authorized, badge: .enabled)
        #expect(held.bannersAllowed && held.badgesAllowed)
        #expect(!held.shouldRequest)
        #expect(held.badgeLine == nil)
        #expect(!held.offersSystemSettings)
        #expect(held.bannerLine == "Banners are allowed")
    }

    @Test func neverAsked() {
        let held = NotificationPermissions.notAsked
        #expect(held.shouldRequest)
        #expect(held.bannerLine == "Kaban has not asked to show banners yet")
        #expect(held.badgeLine == "Kaban has not asked to show its Dock badge yet")
        #expect(!held.offersSystemSettings)
    }

    @Test func refused() {
        let held = p(.denied, alert: .disabled, badge: .disabled)
        #expect(!held.bannersAllowed && !held.badgesAllowed)
        #expect(!held.shouldRequest)
        #expect(held.bannerLine == "Banners are not allowed in System Settings")
        #expect(held.offersSystemSettings)
    }

    @Test func bannersOffButBadgeOn() {
        let held = p(.authorized, alert: .disabled, badge: .enabled)
        #expect(!held.bannersAllowed && held.badgesAllowed)
        #expect(held.badgeLine == nil)
    }

    @Test func logEntries() {
        #expect(
            ActivityEntry.permission(p(.authorized, badge: .notSupported)).message
                == "permission authorization=authorized alert=enabled sound=enabled badge=not-supported")
        #expect(
            ActivityEntry.permissionRequest(granted: true).message == "permission-request alert+sound+badge granted")
        #expect(
            ActivityEntry.permissionRequestFailed("UNErrorDomain", 1).message
                == "permission-request failed UNErrorDomain 1")
        #expect(
            ActivityEntry.postFailed(CardRef(board: "factory", card: "task-0004"), "UNErrorDomain", 1401).message
                == "post-failed factory/task-0004 UNErrorDomain 1401")
        #expect(ActivityEntry.postFailedSummary("UNErrorDomain", 1).message == "post-failed-summary UNErrorDomain 1")
        #expect(ActivityEntry.permission(.notAsked).category == .banner)
    }
}
