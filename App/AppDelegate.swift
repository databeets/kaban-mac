import AppKit
import KabanCore

/// What SwiftUI has no say over: Dock reopen, the last-window rule, waking from sleep.
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    private var wakeObserver: (any NSObjectProtocol)?
    private var isSecondCopy = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        // One running instance (design decision 20): before anything starts or any request is sent.
        let me = ProcessInfo.processInfo.processIdentifier
        let identifier = Bundle.main.bundleIdentifier ?? OSLogSink.subsystem
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
            .first(where: { $0.processIdentifier != me })
        {
            isSecondCopy = true
            NSApp.yieldActivation(to: running)
            running.activate()
            NSApp.terminate(nil)
            return
        }
        // How this launch happened: the open-application event, delivered to this handler before launch finishes,
        // carries keyAELaunchedAsLogInItem when macOS opened the app at login (task 8.1: the event is not visible
        // as `currentAppleEvent` in the delegate methods).
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(openApplication(_:reply:)), forEventClass: 0x6165_7674,
            andEventID: 0x6f61_7070)
        AppModel.shared.prepare()
    }

    @objc private func openApplication(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        AppModel.shared.launchKind = LaunchKind.from(
            eventClass: event.eventClass, eventID: event.eventID,
            hasLoginFlag: event.paramDescriptor(forKeyword: LaunchKind.loginItemKeyword) != nil)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !isSecondCopy else { return }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { AppModel.shared.wake() }
        }
        AppModel.shared.start()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !isSecondCopy else { return false }
        AppModel.shared.reopen()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        guard !isSecondCopy else { return }
        AppModel.shared.becameActive()
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard !isSecondCopy else { return }
        AppModel.shared.stop()
    }
}
