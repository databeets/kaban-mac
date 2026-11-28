// Platform probe for task 1.5, not an acceptance check: shows what the accessibility tree exposes about Kaban's
// Dock item (title, badge, press), its menu bar item, and a delivered banner in Notification Centre.
//
// Run from the repository root while Kaban runs:  swift scripts/probes/ax-probe.swift [--press-dock]
// The process running it (Terminal, for example) needs Accessibility permission, which a person grants in
// System Settings > Privacy & Security > Accessibility. Without it the probe says so and exits with status 2.

import AppKit
import ApplicationServices

let bundleID = "xyz.databeets.kaban"

func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
    var value: AnyObject?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}

func text(_ element: AXUIElement, _ name: String) -> String? {
    attribute(element, name) as? String
}

func children(_ element: AXUIElement) -> [AXUIElement] {
    (attribute(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
}

func describe(_ element: AXUIElement) -> String {
    let keys = [kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, "AXIdentifier",
                "AXStatusLabel"]
    return keys.compactMap { key in
        guard let value = attribute(element, key) else { return nil }
        return "\(key)=\(value)"
    }.joined(separator: " ")
}

func walk(_ element: AXUIElement, depth: Int = 0, limit: Int = 12, visit: (AXUIElement, Int) -> Void) {
    visit(element, depth)
    guard depth < limit else { return }
    for child in children(element) { walk(child, depth: depth + 1, limit: limit, visit: visit) }
}

func app(_ identifier: String) -> NSRunningApplication? {
    NSRunningApplication.runningApplications(withBundleIdentifier: identifier).first
}

guard AXIsProcessTrusted() else {
    print("Not trusted for accessibility. Grant Accessibility to the app running this script in System Settings >")
    print("Privacy & Security > Accessibility, then run it again.")
    exit(2)
}

// 1. The Dock item: title and badge (AXStatusLabel), and pressing it.
if let dock = app("com.apple.dock") {
    var found = false
    walk(AXUIElementCreateApplication(dock.processIdentifier)) { element, _ in
        guard text(element, kAXTitleAttribute) == "Kaban", text(element, kAXRoleAttribute) == "AXDockItem" else { return }
        found = true
        print("DOCK item:", describe(element))
        var actions: CFArray?
        AXUIElementCopyActionNames(element, &actions)
        print("DOCK actions:", (actions as? [String]) ?? [])
        if CommandLine.arguments.contains("--press-dock") {
            print("DOCK press:", AXUIElementPerformAction(element, kAXPressAction as CFString) == .success)
        }
    }
    if !found { print("DOCK: no item titled Kaban") }
}

// 2. The menu bar item, as a status item of Kaban's own process.
if let kaban = app(bundleID) {
    let element = AXUIElementCreateApplication(kaban.processIdentifier)
    if let extras = attribute(element, "AXExtrasMenuBar") {
        let bar = extras as! AXUIElement
        let items = children(bar)
        print("MENUBAR items:", items.count)
        for item in items { print("MENUBAR item:", describe(item)) }
    } else {
        print("MENUBAR: Kaban has no extras menu bar (item off, or not exposed)")
    }
    print("WINDOWS:", ((attribute(element, kAXWindowsAttribute) as? [AXUIElement]) ?? []).map(describe))
} else {
    print("KABAN: not running")
}

// 3. A delivered banner, through Notification Centre's process.
if let centre = app("com.apple.notificationcenterui") {
    var texts: [String] = []
    walk(AXUIElementCreateApplication(centre.processIdentifier)) { element, _ in
        for key in [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute] {
            if let value = text(element, key), !value.isEmpty { texts.append(value) }
        }
    }
    let banners = texts.filter { $0.contains("Needs your answer") || $0.contains("need your answer") }
    print("BANNERS visible to accessibility:", banners.isEmpty ? "none" : banners.joined(separator: " | "))
}
