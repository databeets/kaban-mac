import AppKit
import KabanCore

/// The Dock badge and the Dock icon for the connection state (design decision 10): the badge through
/// `NSDockTile.badgeLabel`, which the Dock draws only while Kaban's notification badge setting is on (so the app
/// asks for the badge permission; see the README's platform notes), and the white or black app tile through
/// `applicationIconImage`. Logs `badge` and `icon` entries, one per change.
@MainActor final class DockTile {
    private var presenter = DockPresenter()
    private let log: any ActivityLogSink
    private let connectedImage: NSImage?
    private let notConnectedImage: NSImage?

    init(log: any ActivityLogSink) {
        self.log = log
        connectedImage = Bundle.main.image(forResource: "DockIcon-connected")
        notConnectedImage = Bundle.main.image(forResource: "DockIcon-not-connected")
    }

    func show(_ state: DockState) {
        for entry in presenter.update(to: state) {
            switch entry {
            case .icon(let connected):
                // Log an icon change only when it was made: a missing image would be a broken bundle.
                guard let image = connected ? connectedImage : notConnectedImage else {
                    assertionFailure("Dock icon image missing from the bundle")
                    continue
                }
                NSApp.applicationIconImage = image
            case .badge(let count):
                NSApp.dockTile.badgeLabel = count.map(String.init)
            default:
                break
            }
            log.write(entry)
        }
    }
}
