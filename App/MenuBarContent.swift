import AppKit
import KabanCore
import SwiftUI

/// The menu of the optional menu bar item (spec `menu-bar-item`).
struct MenuBarContent: View {
    let model: AppModel

    var body: some View {
        let snapshot = model.snapshot
        Text(snapshot.menuHeading)
        ForEach(snapshot.listedCards.prefix(10), id: \.ref) { card in
            // One plain title, which becomes the menu item's own title and so its accessible text.
            Button(Texts.menuEntry(card)) {
                model.showBoard(card.ref.board)
            }
        }
        if snapshot.listedCards.count > 10 {
            Button("and \(snapshot.listedCards.count - 10) more") { model.showBoard(nil) }
        }
        Divider()
        Text(snapshot.menuConnectionLine)
        if !snapshot.isConnected {
            Button("Try again") { model.tryAgain() }
        }
        Divider()
        Button("Open Board") { model.showBoard(nil) }
        SettingsLink {
            Text("Settings…")
        }
        Divider()
        Button("Quit Kaban") { NSApp.terminate(nil) }
    }
}

/// The item itself: the Kaban mark, with the count when connected and above zero.
struct MenuBarLabel: View {
    let model: AppModel

    private static let mark: NSImage = {
        let image = NSImage(named: "MenuBarMark") ?? NSImage()
        image.size = NSSize(width: 16, height: 16)
        image.isTemplate = true
        return image
    }()

    var body: some View {
        let snapshot = model.snapshot
        HStack(spacing: 3) {
            Image(nsImage: MenuBarLabel.mark)
            if let count = snapshot.menuBarCount {
                Text("\(count)")
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(snapshot.menuBarAccessibilityLabel)
        .accessibilityIdentifier("menubar.item")
    }
}
