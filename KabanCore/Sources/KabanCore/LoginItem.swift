import Foundation

/// What macOS reports about the app as a login item (`SMAppService.Status`), as the log writes it.
public enum LoginItemStatus: String, Sendable, Equatable {
    case enabled
    case notRegistered = "not-registered"
    case requiresApproval = "requires-approval"
    case notFound = "not-found"
}

/// The system's login-item service for the main app; `SMAppService.mainApp` in the app, a fake in tests.
public protocol LoginItemService: AnyObject {
    var status: LoginItemStatus { get }
    func register() throws
    func unregister() throws
}

/// What the settings window shows for `Open at Login` (spec `app-settings`).
public struct LoginItemState: Equatable, Sendable {
    public var isOn: Bool
    public var isDisabled: Bool
    public var message: String?
    /// Whether to offer `Open Login Items Settings`.
    public var offersSettings: Bool

    public static let off = LoginItemState(isOn: false, isDisabled: false, message: nil, offersSettings: false)
}

/// `Open at Login` (design decision 12): shows the system's registration, read each time the settings window
/// appears, each time Kaban becomes active while that window is open, before every toggle and after it; only the
/// person's click registers or unregisters; no value equal to the current one is ever written.
public final class LoginItemController {
    public static let approvalText = "Kaban needs your approval in Login Items & Extensions."
    public static let refusedText = "macOS did not allow Kaban to open at login."
    public static let signatureText = "Open at Login needs a copy of Kaban signed for distribution."

    /// ServiceManagement error codes (`SMErrors.h`).
    public static let invalidSignature = 3
    public static let launchDeniedByUser = 11
    public static let alreadyRegistered = 12

    private let service: any LoginItemService
    private let log: any ActivityLogSink
    public private(set) var state: LoginItemState = .off
    private var lastStatus: LoginItemStatus?
    private var refusedForSignature = false

    public init(service: any LoginItemService, log: any ActivityLogSink) {
        self.service = service
        self.log = log
    }

    /// Reads the system's status; logs it when it differs from the last one read.
    public func refresh() {
        show(service.status, logAlways: false)
    }

    /// The person's click. Reads the real state first, since the person may have changed it in System Settings
    /// since the window last read it; then does nothing when the value equals that state.
    public func setOn(_ on: Bool) {
        refresh()
        guard on != state.isOn, !state.isDisabled else { return }
        do {
            if on { try service.register() } else { try service.unregister() }
        } catch {
            let code = (error as NSError).code
            switch code {
            case LoginItemController.alreadyRegistered:
                break  // registered already: show what the system says
            case _ where !on && service.status != .enabled:
                break  // already gone (removed in System Settings meanwhile): switching off has succeeded
            case LoginItemController.launchDeniedByUser:
                show(.requiresApproval, logAlways: true)
                return
            default:
                log.write(.loginItemRefused(code))
                if on && code == LoginItemController.invalidSignature { refusedForSignature = true }
                // A request made for a click is always followed by the status read then, refused or not (spec
                // `activity-log`, "When login-item entries are written").
                let status = service.status
                log.write(.loginItem(status))
                lastStatus = status
                state = refusedState(status)
                return
            }
        }
        show(service.status, logAlways: true)
    }

    private func refusedState(_ status: LoginItemStatus) -> LoginItemState {
        var next = stateFor(status)
        if !refusedForSignature { next.message = LoginItemController.refusedText }
        return next
    }

    private func show(_ status: LoginItemStatus, logAlways: Bool) {
        if logAlways || status != lastStatus { log.write(.loginItem(status)) }
        lastStatus = status
        state = stateFor(status)
    }

    private func stateFor(_ status: LoginItemStatus) -> LoginItemState {
        if refusedForSignature && status != .enabled {
            return LoginItemState(
                isOn: false, isDisabled: true, message: LoginItemController.signatureText, offersSettings: false)
        }
        switch status {
        case .enabled:
            return LoginItemState(isOn: true, isDisabled: false, message: nil, offersSettings: false)
        case .requiresApproval:
            return LoginItemState(
                isOn: false, isDisabled: false, message: LoginItemController.approvalText, offersSettings: true)
        case .notRegistered, .notFound:
            return .off
        }
    }
}

/// How the app was launched (spec `board-window`, "Opened at login").
public enum LaunchKind: Sendable, Equatable {
    case atLogin
    case byPerson

    /// From the open-application Apple event: `atLogin` only for a `kAEOpenApplication` event carrying
    /// `keyAELaunchedAsLogInItem`. No event, or no flag, counts as the person's launch.
    public static func from(eventClass: UInt32?, eventID: UInt32?, hasLoginFlag: Bool) -> LaunchKind {
        let coreEventClass: UInt32 = 0x6165_7674  // 'aevt'
        let openApplication: UInt32 = 0x6f61_7070  // 'oapp'
        guard eventClass == coreEventClass, eventID == openApplication, hasLoginFlag else { return .byPerson }
        return .atLogin
    }

    /// `keyAELaunchedAsLogInItem` ('lgit') from `AERegistry.h`.
    public static let loginItemKeyword: UInt32 = 0x6c67_6974
}
