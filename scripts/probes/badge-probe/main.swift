// Platform probe, not part of the app: does the Dock show `NSDockTile.badgeLabel` for an app whose notification
// badge setting is off? Each case is its own app with its own bundle identifier, so each starts from "never asked".
// The badge text is the case number, so one look at the Dock answers it. The app stays open until quit (⌘Q or
// `osascript -e 'quit app "Badge Probe N"'`).
//
//   case 1  never touches notifications                         badge "1"   no prompt
//   case 2  asks for alerts and sound, like Kaban's first build  badge "2"   system prompt: Allow
//   case 3  asks for alerts, sound and badge                      badge "3"   system prompt: Allow
//   case 4  as case 3 (same app, already asked), plus a custom Dock icon image like Kaban's    badge "4"
//
// What each case found is in the log:
//   log show --last 15m --predicate 'subsystem BEGINSWITH "xyz.databeets.kaban.badgeprobe"' --style compact

import AppKit
import UserNotifications
import os

let probeCase = Bundle.main.object(forInfoDictionaryKey: "ProbeCase") as? String ?? "1"
let iconCase = CommandLine.arguments.contains("--custom-icon")
let label = iconCase ? "4" : probeCase
let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "probe", category: "probe")

func report(_ text: String) {
    log.log("\(text, privacy: .public)")
}

func describe(_ s: UNNotificationSettings) -> String {
    "authorization=\(s.authorizationStatus.rawValue) alert=\(s.alertSetting.rawValue) badge=\(s.badgeSetting.rawValue) (0 not supported, 1 disabled, 2 enabled)"
}

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if iconCase, let path = CommandLine.arguments.drop(while: { $0 != "--custom-icon" }).dropFirst().first,
            let image = NSImage(contentsOfFile: path)
        {
            NSApp.applicationIconImage = image
            report("custom icon set from \(path)")
        }
        Task { @MainActor in
            let center = UNUserNotificationCenter.current()
            switch probeCase {
            case "2":
                let granted = try? await center.requestAuthorization(options: [.alert, .sound])
                report("requested alert+sound granted=\(String(describing: granted))")
            case "3":
                let granted = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
                report("requested alert+sound+badge granted=\(String(describing: granted))")
            default:
                break
            }
            if probeCase != "1" { report("settings " + describe(await center.notificationSettings())) }
            NSApp.dockTile.badgeLabel = label
            report("case \(label): badgeLabel set to \(label); look at the Dock")
        }
    }
}

let app = NSApplication.shared
let delegate = Delegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
