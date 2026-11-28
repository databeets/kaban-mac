import AppKit
import KabanCore
import SwiftUI
import WebKit

/// Owns the board window's `WKWebView` and is its navigation and UI delegate: only the server's origin is
/// loaded, other sites go to the default app, new-window requests never open a window, and a content rule list
/// blocks every load from another origin (design decision 13).
@MainActor final class WebViewHost: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    /// How recent the person's own mouse or key input must be for a `.linkActivated` action to count as their click:
    /// WebKit reports a script's `element.click()` as `.linkActivated` too.
    static let clickWindow: TimeInterval = 2
    static let openMessage = "kabanWindowOpen"

    /// Wraps `window.open` before any page script runs. WebKit drops a script's `window.open` to another site
    /// without asking the app, so the wrapper reports it (to be logged `blocked`) and returns `null`; a same-origin
    /// call goes through to `createWebViewWith` as before.
    static let windowOpenScript = """
        (() => {
          const original = window.open;
          window.open = function (url, ...rest) {
            let target;
            try { target = new URL(url === undefined ? "about:blank" : String(url), location.href); }
            catch (e) { return null; }
            if (target.origin === location.origin || target.href === "about:blank") {
              return original.call(window, url, ...rest);
            }
            window.webkit.messageHandlers.\(openMessage).postMessage(target.href);
            return null;
          };
        })();
        """

    let webView: WKWebView
    private(set) var address: ServerAddress
    private let log: any ActivityLogSink
    private var ruleList: WKContentRuleList?
    private var ruleTask: Task<Void, Never>?
    private var pending: URL?
    var onStopped: (() -> Void)?
    private var inputMonitor: Any?
    private var lastInput: Date?

    /// Whether WebKit's action was a link the person clicked: `.linkActivated` and their own input just before.
    private func personClicked(_ action: WKNavigationAction) -> Bool {
        guard action.navigationType == .linkActivated, let lastInput else { return false }
        return Date().timeIntervalSince(lastInput) < WebViewHost.clickWindow
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == WebViewHost.openMessage, let text = message.body as? String, let url = URL(string: text)
        else { return }
        carryOut(NavigationRules.verdict(for: url, mainFrame: true, userClicked: false, address: address))
    }

    init(address: ServerAddress, log: any ActivityLogSink) {
        self.address = address
        self.log = log
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        // Lets a script's request for a new window reach `createWebViewWith`, which never opens a window: it loads a
        // same-origin address in this window and blocks and logs any other, since only a clicked link goes to the
        // default app.
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        configuration.userContentController.addUserScript(
            WKUserScript(source: WebViewHost.windowOpenScript, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        )
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        configuration.userContentController.add(WeakMessageHandler(self), name: WebViewHost.openMessage)
        inputMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp, .otherMouseUp, .keyDown]) {
            [weak self] event in
            MainActor.assumeIsolated {
                if let self, event.window != nil, event.window === self.webView.window { self.lastInput = Date() }
            }
            return event
        }
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        #if DEBUG
            webView.isInspectable = true
        #endif
        webView.setAccessibilityIdentifier("board.webView")
        compileRules()
    }

    var currentURL: URL? { webView.url }

    func setAddress(_ newAddress: ServerAddress) {
        guard newAddress != address else { return }
        address = newAddress
        clear()
        compileRules()
    }

    private func compileRules() {
        let address = address
        let source = NavigationRules.contentRules(for: address)
        let controller = webView.configuration.userContentController
        controller.removeAllContentRuleLists()
        ruleList = nil
        ruleTask?.cancel()
        ruleTask = Task { [weak self] in
            let list: WKContentRuleList?
            do {
                list = try await WKContentRuleListStore.default().compileContentRuleList(
                    forIdentifier: "kaban-loopback-only", encodedContentRuleList: source)
            } catch {
                // Without the rules nothing is loaded: the window keeps refusing other origins by staying empty.
                assertionFailure("content rules did not compile: \(error)")
                list = nil
            }
            guard let self, self.address == address, let list else { return }
            controller.add(list)
            self.ruleList = list
            if let pending = self.pending {
                self.pending = nil
                self.load(pending)
            }
        }
    }

    /// Loads a server page; waits for the content rules if they are not ready yet.
    func load(_ url: URL) {
        guard address.isSameOrigin(url) else { return }
        guard ruleList != nil else {
            pending = url
            return
        }
        webView.load(URLRequest(url: url))
    }

    func clear() {
        pending = nil
        webView.stopLoading()
        webView.loadHTMLString("", baseURL: nil)
    }

    // MARK: Navigation rules

    private func carryOut(_ verdict: NavigationVerdict) {
        switch verdict {
        case .external(let url):
            log.write(.external(url, server: address))
            NSWorkspace.shared.open(url)
        case .blocked(let url):
            log.write(.blocked(url, server: address))
        case .allow, .ignore:
            break
        }
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        let url = navigationAction.request.url
        let mainFrame = navigationAction.targetFrame?.isMainFrame ?? true
        if url?.scheme == "about" && url?.absoluteString == "about:blank" && mainFrame {
            decisionHandler(.allow)
            return
        }
        let verdict = NavigationRules.verdict(
            for: url, mainFrame: mainFrame, userClicked: personClicked(navigationAction),
            address: address)
        if case .allow = verdict {
            // A request for a new window (no target frame) is loaded, and logged, by `createWebViewWith`.
            if navigationAction.targetFrame?.isMainFrame == true, let url { log.write(.load(url, server: address)) }
            decisionHandler(.allow)
        } else {
            carryOut(verdict)
            decisionHandler(.cancel)
        }
    }

    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        let verdict = NavigationRules.verdict(
            for: navigationAction.request.url, mainFrame: true,
            userClicked: personClicked(navigationAction), address: address)
        if case .allow = verdict, let url = navigationAction.request.url {
            webView.load(URLRequest(url: url))
        } else {
            carryOut(verdict)
        }
        return nil
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        onStopped?()
    }
}

/// Puts the host's web view in SwiftUI.
struct WebViewRepresentable: NSViewRepresentable {
    let host: WebViewHost

    func makeNSView(context: Context) -> WKWebView {
        host.webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

/// Keeps the user content controller from retaining the host.
private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: (any WKScriptMessageHandler)?

    init(_ target: any WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
