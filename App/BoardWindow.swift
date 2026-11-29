import AppKit
import KabanCore
import Observation
import SwiftUI
import WebKit

/// The one board window: a native explanation, or the server's web app in a web view (design decision 13).
@MainActor @Observable final class BoardWindowModel: NSObject, NSWindowDelegate {
    enum Content: Equatable {
        case explanation(ExplanationCase)
        case page
        case rulesFailed
    }

    private(set) var content: Content = .explanation(.connecting)
    private(set) var address: ServerAddress
    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored let log: any ActivityLogSink
    @ObservationIgnored private let transport: any HTTPTransport
    @ObservationIgnored private let clock: any KabanClock
    @ObservationIgnored private var window: NSWindow?
    @ObservationIgnored private(set) var host: WebViewHost?
    @ObservationIgnored private var checkTask: Task<Void, Never>?
    @ObservationIgnored private var wanted: URL?

    init(address: ServerAddress, log: any ActivityLogSink, transport: any HTTPTransport, clock: any KabanClock) {
        self.address = address
        self.log = log
        self.transport = transport
        self.clock = clock
        super.init()
    }

    var isOpen: Bool { window?.isVisible ?? false }
    private var webAddress: ServerAddress { host?.activeAddress ?? address }

    private func makeWindow() -> NSWindow {
        if let window { return window }
        let host = WebViewHost(address: address, log: log)
        host.onStopped = { [weak self] in self?.showExplanation(.stopped) }
        host.onRulesFailed = { [weak self] in self?.showRulesFailed() }
        self.host = host
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Kaban"
        window.identifier = NSUserInterfaceItemIdentifier("board.window")
        window.setAccessibilityIdentifier("board.window")
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.contentMinSize = NSSize(width: 480, height: 360)
        window.delegate = self
        let controller = NSHostingController(rootView: BoardWindowView(board: self))
        controller.sizingOptions = []
        window.contentViewController = controller
        window.setContentSize(NSSize(width: 1100, height: 720))
        window.setFrameAutosaveName("BoardWindow")
        if !window.setFrameUsingName("BoardWindow") { window.center() }
        self.window = window
        return window
    }

    /// Shows the window at `/boards/<key>/cards/<id>`, `/boards/<key>`, or `/`. A page already shown is pointed at
    /// the address in place.
    func show(boardKey: String?, cardID: String? = nil) {
        let window = makeWindow()
        let opening = !window.isVisible
        let url = webAddress.targetURL(boardKey: boardKey, cardID: cardID)
        if window.isVisible, content == .page, let host {
            host.load(url)
        } else {
            check(then: url)
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        // A window that opens shows the connecting explanation until the page check answers (it is the content
        // at launch and after each close); it is logged like every other explanation shown.
        if opening, content == .explanation(.connecting) { log.write(.explain(.connecting)) }
    }

    /// Clicking the Dock icon: an open window comes forward unchanged; a closed one opens at `/`.
    func bringForwardOrOpen() {
        if let window, window.isVisible {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
        } else {
            show(boardKey: nil)
        }
    }

    /// `Try again` and `Reload`: check for the web app again at once.
    func recheck() {
        model?.tryAgain()
        check(
            then: host?.currentURL.flatMap { address.isWebOrigin($0) ? $0 : nil } ?? wanted ?? webAddress.rootURL)
    }

    func connectionChanged() {
        guard isOpen, case .explanation(let shown) = content, shown != .stopped else { return }
        check(then: wanted ?? webAddress.rootURL)
    }

    func addressChanged(_ newAddress: ServerAddress) {
        address = newAddress
        host?.setAddress(newAddress)
        wanted = nil
        if isOpen { check(then: newAddress.rootURL) } else { content = .explanation(.connecting) }
    }

    func teardown() {
        checkTask?.cancel()
        host?.teardown()
    }

    private func check(then url: URL) {
        wanted = url
        checkTask?.cancel()
        let client = KabanClient(address: address, transport: transport, clock: clock)
        checkTask = Task { [weak self] in
            let result = await client.checkWebApp()
            guard let self, !Task.isCancelled else { return }
            let phase = self.model?.snapshot.phase ?? .connecting
            if let explanation = ExplanationChooser.choose(check: result, phase: phase) {
                self.showExplanation(explanation)
            } else {
                self.content = .page
                self.host?.load(url)
            }
        }
    }

    private func showExplanation(_ explanation: ExplanationCase) {
        if content != .explanation(explanation) || explanation == .stopped {
            log.write(.explain(explanation))
        }
        content = .explanation(explanation)
        if explanation != .stopped { host?.clear() }
    }

    private func showRulesFailed() {
        content = .rulesFailed
        host?.clear()
    }

    func windowWillClose(_ notification: Notification) {
        checkTask?.cancel()
        host?.clear()
        content = .explanation(.connecting)
    }
}

/// The window's content: the web view, or the explanation with the waiting cards and two buttons.
struct BoardWindowView: View {
    @Bindable var board: BoardWindowModel

    var body: some View {
        Group {
            switch board.content {
            case .page:
                if let host = board.host {
                    WebViewRepresentable(host: host)
                        .accessibilityIdentifier("board.webView")
                }
            case .explanation(let explanation):
                ExplanationView(board: board, explanation: explanation)
            case .rulesFailed:
                RulesFailedView(board: board)
            }
        }
        .frame(minWidth: 480, minHeight: 360)
    }
}

struct RulesFailedView: View {
    let board: BoardWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Couldn't open the board.")
                .font(.title3)
                .accessibilityIdentifier("board.rulesFailed")
            Text("The board window couldn't load its origin safety rules.")
                .foregroundStyle(.secondary)
            HStack {
                Button("Try again") { board.recheck() }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("board.tryAgain")
                Button("Open Settings") { board.model?.openSettings() }
                    .accessibilityIdentifier("board.openSettings")
            }
            WaitingListView(snapshot: board.model?.snapshot)
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("board.explanation")
    }
}

struct ExplanationView: View {
    let board: BoardWindowModel
    let explanation: ExplanationCase

    private var snapshot: ConnectionSnapshot? { board.model?.snapshot }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(Texts.explanation(explanation, address: board.address))
                .font(.title3)
                .accessibilityIdentifier("board.explanation.case")
            if explanation == .noWebApp {
                Text("The board appears here once the server serves its web app.")
                    .foregroundStyle(.secondary)
            }
            HStack {
                if explanation == .stopped {
                    Button("Reload") { board.recheck() }
                        .accessibilityIdentifier("board.reload")
                } else {
                    Button("Try again") { board.recheck() }
                        .keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("board.tryAgain")
                }
                Button("Open Settings") { board.model?.openSettings() }
                    .accessibilityIdentifier("board.openSettings")
            }
            WaitingListView(snapshot: snapshot)
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("board.explanation")
    }
}

struct WaitingListView: View {
    let snapshot: ConnectionSnapshot?

    var body: some View {
        if let snapshot, let heading = snapshot.explanationListHeading {
            let waiting = snapshot.listedCards
            VStack(alignment: .leading, spacing: 6) {
                Text(heading)
                    .font(.headline)
                ForEach(waiting.prefix(ConnectionSnapshot.listedAtMost), id: \.ref) { card in
                    // One accessibility element whose text holds the id, the title, the board and the lane.
                    HStack(alignment: .firstTextBaseline) {
                        Text(Texts.cardLine(card))
                        Text(Texts.cardPlace(card)).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
                if let more = snapshot.moreCount {
                    Text("and \(more) more").foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("board.waitingList")
        }
    }
}
