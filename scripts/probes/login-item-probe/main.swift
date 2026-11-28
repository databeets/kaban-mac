// Platform probe for task 8.1, not part of the app: a sandboxed, ad-hoc signed app under its own bundle
// identifier that registers itself with `SMAppService.mainApp`, reports `status`, and records how it was launched.
//
//   open ~/Applications/KabanLoginProbe.app --args --register     register as a login item, report, quit
//   open ~/Applications/KabanLoginProbe.app --args --status       report, quit
//   open ~/Applications/KabanLoginProbe.app --args --unregister   remove the registration, report, quit
//   (no arguments, as at login)                                   record the launch event and status, quit
//
// Results go to the unified log:  log show --last 15m --predicate 'subsystem == "xyz.databeets.kaban.loginprobe"'

import AppKit
import ServiceManagement
import os

let log = Logger(subsystem: "xyz.databeets.kaban.loginprobe", category: "probe")

func report(_ text: String) {
    log.log("\(text, privacy: .public)")
    print(text)
}

func describe(_ status: SMAppService.Status) -> String {
    switch status {
    case .notRegistered: "notRegistered"
    case .enabled: "enabled"
    case .requiresApproval: "requiresApproval"
    case .notFound: "notFound"
    @unknown default: "unknown(\(status.rawValue))"
    }
}

/// Describes an Apple event: its ID and whether it carries keyAELaunchedAsLogInItem ('lgit', AERegistry.h).
func describe(_ event: NSAppleEventDescriptor?) -> String {
    guard let event else { return "none" }
    let loginFlag = event.paramDescriptor(forKeyword: 0x6c67_6974) != nil
    return "\(String(format: "%08x", event.eventID)) lgit=\(loginFlag)"
}

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        report("willFinish currentAppleEvent=\(describe(NSAppleEventManager.shared().currentAppleEvent)) args=\(CommandLine.arguments.dropFirst().joined(separator: " "))")
        // kCoreEventClass 'aevt', kAEOpenApplication 'oapp'.
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(openApplication(_:reply:)), forEventClass: 0x6165_7674, andEventID: 0x6f61_7070)
    }

    @objc func openApplication(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        report("oapp handler event=\(describe(event))")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        report("didFinish currentAppleEvent=\(describe(NSAppleEventManager.shared().currentAppleEvent))")
        let service = SMAppService.mainApp
        report("status before=\(describe(service.status))")
        let arguments = CommandLine.arguments
        do {
            if arguments.contains("--register") {
                try service.register()
                report("register succeeded")
            } else if arguments.contains("--unregister") {
                try service.unregister()
                report("unregister succeeded")
            }
        } catch {
            let ns = error as NSError
            report("call failed domain=\(ns.domain) code=\(ns.code) \(ns.localizedDescription)")
        }
        report("status after=\(describe(service.status))")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { NSApp.terminate(nil) }
    }
}

let app = NSApplication.shared
let delegate = Delegate()
app.delegate = delegate
app.run()
