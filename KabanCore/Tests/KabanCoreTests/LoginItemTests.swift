import Foundation
import Testing

@testable import KabanCore

final class FakeLoginService: LoginItemService {
    var status: LoginItemStatus
    var registerError: Int?
    var unregisterError: Int?
    /// Runs inside `unregister`, before its error is thrown: the system changing meanwhile.
    var onUnregister: (() -> Void)?
    private(set) var calls: [String] = []

    init(status: LoginItemStatus = .notFound) {
        self.status = status
    }

    func register() throws {
        calls.append("register")
        if let code = registerError { throw NSError(domain: "SMAppServiceErrorDomain", code: code) }
        status = .enabled
    }

    func unregister() throws {
        calls.append("unregister")
        onUnregister?()
        if let code = unregisterError { throw NSError(domain: "SMAppServiceErrorDomain", code: code) }
        status = .notRegistered
    }
}

@Suite struct LoginItemTests {
    private func controller(_ service: FakeLoginService) -> (LoginItemController, RecordingLogSink) {
        let log = RecordingLogSink()
        return (LoginItemController(service: service, log: log), log)
    }

    @Test(arguments: [
        (LoginItemStatus.enabled, true, nil as String?, false),
        (.notRegistered, false, nil, false),
        (.notFound, false, nil, false),
        (.requiresApproval, false, LoginItemController.approvalText, true),
    ])
    func eachStatusIsShown(status: LoginItemStatus, on: Bool, message: String?, offersSettings: Bool) {
        let service = FakeLoginService(status: status)
        let (item, log) = controller(service)
        item.refresh()
        #expect(item.state.isOn == on)
        #expect(item.state.message == message)
        #expect(item.state.offersSettings == offersSettings)
        #expect(!item.state.isDisabled)
        #expect(log.messages == ["login-item \(status.rawValue)"])
        #expect(service.calls.isEmpty)
    }

    @Test func freshInstallIsOffAndNeverRegisters() {
        let service = FakeLoginService(status: .notFound)
        let (item, log) = controller(service)
        for _ in 0..<3 { item.refresh() }
        #expect(!item.state.isOn)
        #expect(service.calls.isEmpty)
        #expect(log.messages == ["login-item not-found"])
    }

    @Test func turningOnAndOff() {
        let service = FakeLoginService()
        let (item, log) = controller(service)
        item.refresh()
        item.setOn(true)
        #expect(item.state.isOn)
        item.setOn(false)
        #expect(!item.state.isOn)
        #expect(service.calls == ["register", "unregister"])
        #expect(log.messages == ["login-item not-found", "login-item enabled", "login-item not-registered"])
    }

    @Test func noValueEqualToTheCurrentOneIsWritten() {
        let service = FakeLoginService(status: .enabled)
        let (item, _) = controller(service)
        item.refresh()
        item.setOn(true)
        item.setOn(true)
        #expect(service.calls.isEmpty)
        service.status = .notRegistered
        item.refresh()
        item.setOn(false)
        #expect(service.calls.isEmpty)
    }

    @Test func removedInSystemSettings() {
        let service = FakeLoginService(status: .enabled)
        let (item, log) = controller(service)
        item.refresh()
        service.status = .notRegistered
        item.refresh()
        #expect(!item.state.isOn)
        #expect(log.messages.last == "login-item not-registered")
    }

    @Test func alreadyRegisteredCountsAsSuccess() {
        let service = FakeLoginService(status: .notRegistered)
        service.registerError = LoginItemController.alreadyRegistered
        let (item, log) = controller(service)
        item.refresh()
        service.status = .notRegistered
        item.setOn(true)
        service.status = .enabled
        item.refresh()
        #expect(item.state.isOn)
        #expect(!log.messages.contains { $0.hasPrefix("login-item refused") })
    }

    @Test func deniedByUserNeedsApproval() {
        let service = FakeLoginService(status: .notRegistered)
        service.registerError = LoginItemController.launchDeniedByUser
        let (item, log) = controller(service)
        item.refresh()
        item.setOn(true)
        #expect(!item.state.isOn)
        #expect(item.state.message == LoginItemController.approvalText)
        #expect(item.state.offersSettings)
        #expect(log.messages.last == "login-item requires-approval")
    }

    @Test func invalidSignatureDisablesTheCheckbox() {
        let service = FakeLoginService(status: .notFound)
        service.registerError = LoginItemController.invalidSignature
        let (item, log) = controller(service)
        item.refresh()
        item.setOn(true)
        #expect(
            item.state
                == LoginItemState(
                    isOn: false, isDisabled: true, message: LoginItemController.signatureText, offersSettings: false))
        #expect(log.messages.suffix(2) == ["login-item refused 3", "login-item not-found"])
        item.setOn(true)
        #expect(service.calls == ["register"])
        item.refresh()
        #expect(item.state.isDisabled)
    }

    @Test func otherRefusalStaysOffWithText() {
        let service = FakeLoginService(status: .notFound)
        service.registerError = 4
        let (item, log) = controller(service)
        item.setOn(true)
        #expect(!item.state.isOn && !item.state.isDisabled)
        #expect(item.state.message == LoginItemController.refusedText)
        // The click reads the real state first, then the refusal follows.
        #expect(log.messages == ["login-item not-found", "login-item refused 4", "login-item not-found"])
    }

    /// Shown on, then removed in System Settings while the window was open: switching off finds it gone, which
    /// counts as success.
    @Test(arguments: [LoginItemStatus.notRegistered, .notFound])
    func switchingOffWhenAlreadyGone(gone: LoginItemStatus) {
        let service = FakeLoginService(status: .enabled)
        let (item, log) = controller(service)
        item.refresh()
        #expect(item.state.isOn)
        service.status = gone
        item.setOn(false)
        #expect(service.calls.isEmpty)
        #expect(item.state == .off)
        #expect(log.messages == ["login-item enabled", "login-item \(gone.rawValue)"])
    }

    /// The system still reported it, but it went by the time of the click: the unregister error is not a refusal.
    @Test func unregisterFailingBecauseItIsGoneIsSuccess() {
        let service = FakeLoginService(status: .enabled)
        let (item, log) = controller(service)
        item.refresh()
        service.unregisterError = 6
        service.onUnregister = { service.status = .notFound }
        item.setOn(false)
        #expect(service.calls == ["unregister"])
        #expect(item.state == .off)
        #expect(!log.messages.contains { $0.hasPrefix("login-item refused") })
        #expect(log.messages.last == "login-item not-found")
    }

    /// An unregister that fails while the item is still there is a refusal, as before.
    @Test func unregisterRefusedWhileStillRegistered() {
        let service = FakeLoginService(status: .enabled)
        let (item, log) = controller(service)
        item.refresh()
        service.unregisterError = 1
        item.setOn(false)
        #expect(item.state.isOn)
        #expect(item.state.message == LoginItemController.refusedText)
        #expect(log.messages.suffix(2) == ["login-item refused 1", "login-item enabled"])
    }

    /// Turned on in System Settings meanwhile (or approved there): a click on finds it on and writes nothing.
    @Test func switchingOnWhenAlreadyOn() {
        let service = FakeLoginService(status: .notRegistered)
        let (item, log) = controller(service)
        item.refresh()
        service.status = .enabled
        item.setOn(true)
        #expect(service.calls.isEmpty)
        #expect(item.state.isOn)
        #expect(log.messages == ["login-item not-registered", "login-item enabled"])
    }

    /// Re-reads that find the same state write nothing.
    @Test func reReadingTheSameStateWritesNothing() {
        let service = FakeLoginService(status: .enabled)
        let (item, log) = controller(service)
        for _ in 0..<4 { item.refresh() }
        #expect(log.messages == ["login-item enabled"])
    }

    @Test func launchKinds() {
        let aevt: UInt32 = 0x6165_7674
        let oapp: UInt32 = 0x6f61_7070
        #expect(LaunchKind.from(eventClass: aevt, eventID: oapp, hasLoginFlag: true) == .atLogin)
        #expect(LaunchKind.from(eventClass: aevt, eventID: oapp, hasLoginFlag: false) == .byPerson)
        #expect(LaunchKind.from(eventClass: nil, eventID: nil, hasLoginFlag: false) == .byPerson)
        #expect(LaunchKind.from(eventClass: aevt, eventID: 0x6f64_6f63, hasLoginFlag: true) == .byPerson)
        #expect(ActivityEntry.launched(.atLogin).message == "launched at-login")
        #expect(ActivityEntry.launched(.byPerson).message == "launched by-person")
        #expect(ActivityEntry.loginItem(.requiresApproval).message == "login-item requires-approval")
        #expect(ActivityEntry.loginItemRefused(3).message == "login-item refused 3")
        #expect(ActivityEntry.launched(.byPerson).category == .login)
    }

    @Test func statusReadsAreLoggedWhenTheyDiffer() {
        let service = FakeLoginService(status: .enabled)
        let (item, log) = controller(service)
        item.refresh()
        service.status = .requiresApproval
        item.refresh()
        item.refresh()
        service.status = .notFound
        item.refresh()
        item.refresh()
        #expect(log.messages == ["login-item enabled", "login-item requires-approval", "login-item not-found"])
    }

    @Test func approvalNeededAfterThePersonTurnedItOff() {
        let service = FakeLoginService(status: .notRegistered)
        let (item, log) = controller(service)
        item.refresh()
        item.setOn(true)
        service.status = .requiresApproval
        item.refresh()
        #expect(!item.state.isOn)
        #expect(!item.state.isDisabled)
        #expect(item.state.message == "Kaban needs your approval in Login Items & Extensions.")
        #expect(item.state.offersSettings)
        #expect(log.messages.last == "login-item requires-approval")
    }

    @Test func neverRegisteredReadsOff() {
        let (item, log) = controller(FakeLoginService(status: .notFound))
        item.refresh()
        #expect(!item.state.isOn)
        #expect(log.messages.first == "login-item not-found")
    }

    @Test(arguments: [1, 2, 4, 6, 7, 9])
    func refusedForAnotherReasonStaysEnabled(code: Int) {
        let service = FakeLoginService(status: .notRegistered)
        service.registerError = code
        let (item, log) = controller(service)
        item.refresh()
        item.setOn(true)
        #expect(
            item.state
                == LoginItemState(
                    isOn: false, isDisabled: false, message: "macOS did not allow Kaban to open at login.",
                    offersSettings: false))
        // The refusal, then the status read after the request, even though it is unchanged.
        #expect(log.messages.suffix(2) == ["login-item refused \(code)", "login-item not-registered"])
        // Still enabled: a later click tries again.
        service.registerError = nil
        item.setOn(true)
        #expect(item.state.isOn)
        #expect(service.calls == ["register", "register"])
    }

    @Test func offUntilTurnedOn() {
        let service = FakeLoginService(status: .notRegistered)
        let (item, log) = controller(service)
        for _ in 0..<5 { item.refresh() }
        #expect(service.calls.isEmpty)
        #expect(!log.messages.contains("login-item enabled"))
    }
}
