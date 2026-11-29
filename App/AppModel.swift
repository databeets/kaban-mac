import AppKit
import KabanCore
import Observation

/// Owns the core engine and publishes its state to the views, on the main actor.
@MainActor @Observable final class AppModel {
    static let shared = AppModel()

    let settings: AppSettings
    private(set) var snapshot: ConnectionSnapshot
    private(set) var permission: NotificationPermissions = .notAsked
    private(set) var loginItemState: LoginItemState = .off
    /// How this launch happened; set by the open-application event handler before launch finishes.
    @ObservationIgnored var launchKind: LaunchKind = .byPerson
    @ObservationIgnored private lazy var loginItem = LoginItemController(service: MainAppLoginService(), log: log)
    let board: BoardWindowModel

    @ObservationIgnored let log: any ActivityLogSink = OSLogSink()
    @ObservationIgnored private let supervisor: ConnectionSupervisor
    @ObservationIgnored private let dockTile: DockTile
    @ObservationIgnored let notifier: Notifier
    @ObservationIgnored let notifications: NotificationService
    @ObservationIgnored private var snapshotTask: Task<Void, Never>?
    @ObservationIgnored private var bannerTask: Task<Void, Never>?
    @ObservationIgnored private var started = false
    /// Held for as long as the app runs; see `start()`.
    @ObservationIgnored private var timerActivity: (any NSObjectProtocol)?
    /// A destination asked for before launch finished (a banner click that launched the app): `nil` for none.
    @ObservationIgnored private var destinationBeforeStart: BannerDestination?

    private init() {
        let settings = AppSettings()
        self.settings = settings
        let log = log
        snapshot = .initial(address: settings.serverAddress)
        dockTile = DockTile(log: log)
        notifier = Notifier()
        notifications = NotificationService(client: UserNotificationsClient(), log: log)
        let clock = SystemClock()
        let transport = URLSessionTransport()
        let (snapshots, snapshotSink) = AsyncStream<ConnectionSnapshot>.makeStream()
        let (banners, bannerSink) = AsyncStream<(ServerAddress, [BannerAction])>.makeStream()
        supervisor = ConnectionSupervisor(
            address: settings.serverAddress, clock: clock, log: log,
            makeClient: { KabanClient(address: $0, transport: transport, clock: clock) },
            onSnapshot: { snapshotSink.yield($0) }, onBanners: { bannerSink.yield(($0, $1)) })
        board = BoardWindowModel(address: settings.serverAddress, log: log, transport: transport, clock: clock)
        board.model = self
        snapshotTask = Task { [weak self] in
            for await snapshot in snapshots { self?.apply(snapshot) }
        }
        bannerTask = Task { [weak self] in
            for await (server, actions) in banners {
                guard let self else { return }
                // Actions still queued for the server before an address change are dropped: its banners were all
                // withdrawn when the address changed, and nothing would withdraw these.
                guard server == self.settings.serverAddress else { continue }
                await self.notifications.perform(actions, bannersOn: self.settings.showBanners)
            }
        }
        notifications.onPermissionChange = { [weak self] permission in self?.permission = permission }
        notifier.onOpen = { [weak self] destination in self?.open(destination) }
    }

    /// Before launch finishes: the notification delegate, and the white icon before anything is shown.
    func prepare() {
        notifier.install()
        dockTile.show(snapshot.dock)
    }

    /// When launch has finished: log ignored overrides, connect, open the board window.
    func start() {
        guard !started else { return }
        started = true
        // The retry schedule and the 10 seconds before the not-connected icon must hold while Kaban is behind other
        // windows or has none (a login launch). App Nap may delay a background app's timers by more than the half
        // second the retry timing allows, so the app opts out of it for its whole run. "Allowing idle system sleep":
        // this keeps no power assertion, so the Mac still sleeps when idle (README, "Deviations from the design").
        timerActivity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep,
            reason: "Keeps the connection's retry and not-connected timers on time")
        log.write(.launched(launchKind))
        for name in settings.ignoredOverrides { log.write(.overrideIgnored(name)) }
        Task {
            await notifications.refresh()
            // The banners an earlier run left are read before connecting, so that the first answer decides on them
            // before any later answer is applied (spec `question-banners`, "Leftover banners at launch").
            let address = settings.serverAddress
            let leftovers = await notifications.loadLeftovers()
            await supervisor.setLeftovers(leftovers, of: address)
            await supervisor.start()
        }
        // A login launch opens no window, unless a banner click asked for one (spec `board-window`).
        if let wanted = destinationBeforeStart {
            destinationBeforeStart = nil
            open(wanted)
        } else if launchKind == .byPerson {
            board.show(boardKey: nil)
        }
    }

    private func apply(_ next: ConnectionSnapshot) {
        let phaseChanged = next.phase != snapshot.phase
        snapshot = next
        dockTile.show(next.dock)
        if phaseChanged { board.connectionChanged() }
        // After each successful connection, whether or not banners are on, since the Dock badge needs the
        // permission (spec `question-banners`, "Asking for permission"). Once answered, nothing is asked again.
        if phaseChanged && next.isConnected {
            Task { await notifications.requestIfNeeded() }
        }
    }

    // MARK: Actions

    func tryAgain() {
        Task { await supervisor.tryAgain() }
    }

    func wake() {
        Task { await supervisor.wake() }
    }

    func open(_ destination: BannerDestination) {
        guard started else {
            destinationBeforeStart = destination
            return
        }
        switch destination {
        case .root: board.show(boardKey: nil)
        case .board(let key): board.show(boardKey: key)
        case .card(let ref): board.show(boardKey: ref.board, cardID: ref.card)
        }
    }

    func showBoard(_ key: String?) {
        open(key.map { .board(key: $0) } ?? .root)
    }

    /// Clicking the Dock icon: bring the window forward without reloading, or open it at `/`.
    func reopen() {
        board.bringForwardOrOpen()
    }

    @discardableResult
    func setServerAddress(_ text: String) -> Bool {
        let previous = settings.serverAddress
        guard settings.setServerAddress(text) else { return false }
        let address = settings.serverAddress
        if address != previous {
            // Every banner of the old server goes before the first request to the new one.
            notifications.withdrawAll()
            Task { await supervisor.changeAddress(address) }
            board.addressChanged(address)
        }
        return true
    }

    func setShowBanners(_ on: Bool) {
        guard on != settings.showBanners else { return }
        settings.showBanners = on
    }

    func setShowMenuBarItem(_ on: Bool) {
        guard on != settings.showMenuBarItem else { return }
        settings.showMenuBarItem = on
    }

    /// Whether the settings window is shown; set by the settings view as it appears and disappears.
    @ObservationIgnored var settingsWindowOpen = false

    /// Kaban became the active app: the notification permission is read again, and, while the settings window is
    /// open, `Open at Login` too, since the person may have just changed it in System Settings.
    func becameActive() {
        refreshPermission()
        if settingsWindowOpen { refreshLoginItem() }
    }

    /// Reads the system's login-item state; called each time the settings window appears.
    func refreshLoginItem() {
        loginItem.refresh()
        loginItemState = loginItem.state
    }

    /// The person's click on `Open at Login`: the only path to registering.
    func setOpenAtLogin(_ on: Bool) {
        // Reads the real state first and decides on it (`LoginItemController.setOn`).
        loginItem.setOn(on)
        loginItemState = loginItem.state
    }

    func openLoginItemsSettings() {
        MainAppLoginService.openLoginItemsSettings()
    }

    func refreshPermission() {
        Task { await notifications.refresh() }
    }

    func openSystemNotificationSettings() {
        notifier.openSystemNotificationSettings()
    }

    /// Opens the settings window through the app menu's own `Settings…` item.
    func openSettings() {
        NSApp.activate()
        if let appMenu = NSApp.mainMenu?.items.first?.submenu,
            let index = appMenu.items.firstIndex(where: { $0.keyEquivalent == "," && $0.action != nil })
        {
            appMenu.performActionForItem(at: index)
        }
    }

    func stop() {
        board.teardown()
        Task { await supervisor.stop() }
    }
}
