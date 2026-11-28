# Design

## Context

See `proposal.md` for why and what, and the eight specs for behaviour. This repo holds no code yet. The app is a client of the Kaban server, a separate project whose first slice (`add-card-store-and-move-events`) is implemented and about to be accepted; this change is built only after that. The board window also needs the web app (`add-web-board`) and the server serving it from `/` (`add-web-app-serving`), both planned and not built.

What the server gives, from its specs: `GET /api/v1/boards` (`{"boards": [{key, name, created}]}`), `GET /api/v1/boards/<key>/cards` (`{"cards": [...]}`, every card with `id`, `board`, `title`, `lane`, `revision` and more, oldest first), and `GET /api/v1/events/stream`, server-sent events of type `card.moved` whose data holds `board`, `card`, `lane`, `from`, `revision` and other keys, for every board, with no replay. Lanes are the slugs `inbox`, `propose`, `approve`, `implement`, `verify`, `needs-input`, `archive`. Creating a board emits no event; creating a card emits one entering `inbox` with `from: null`. The server listens on `127.0.0.1` only, refuses any `Host` but `127.0.0.1` or `localhost` with 421, refuses a POST with a non-loopback `Origin` with 403, and closes a stream subscriber that falls 1000 events behind. Until `add-web-app-serving` lands it answers every path outside `/api/` with a JSON 404. Its current implementation sends a keep-alive comment every 15 seconds on an idle stream, but that is not in its contract.

The Mac: macOS 27.2.1, Xcode 27.2 (build 27B52), Swift 6.4.2, the macOS 27.2 SDK, and no code-signing identity (`security find-identity -v -p codesigning` lists none). API availability below was checked on 2026-11-27 in that SDK's headers and Swift interfaces, which carry Apple's availability annotations, and behaviour against Apple's online documentation (the pages are named where used). Where neither settles a point, the decision says so and a task in group 1 checks it on this Mac before anything depends on it.

## Goals / Non-Goals

**Goals:**

- Meet every scenario with a small, plain Swift app that an agent can build, run and test from the command line, without the Xcode window.
- Keep the logic that decides the count, the banners and the connection state free of any UI framework, so it is unit-tested against a fake server and a fake clock.
- No third-party dependencies.
- Give a separate verifier stable ways to observe the app from outside: the requests a stand-in server sees, the accessibility tree, the unified log.
- Load nothing from anywhere but the loopback server, and never write to it from native code.

**Non-Goals:**

- Distribution to anyone else: Developer ID signing, notarization, updates (decision 16 says what it would take).
- Native board views, card editing or moving: the web app does that.
- Launch at login (decision 12).
- Integration with the owner's separate notification centre for agents.

## Decisions

### 1. What the app relies on from the server

Only the black-box contract above: three `GET` endpoints, the `card.moved` event's `board`, `card`, `lane`, `from` and `revision` keys, the board list's `key` and `name`, the cards' `id`, `board`, `lane`, `revision` and `title`, and `/` answering an HTML page once the web app is served. Unknown keys are ignored; a missing required key makes the answer "not Kaban" (lists) or makes the message ignored (events). Card ids are treated as opaque strings and ordered by the number after the hyphen, compared as an integer, as the server and the web app do. The app's own requests carry no `Origin` and no body, so the server's Origin and content-type checks never apply to them; `Host` comes from the URL, which always names `127.0.0.1` or `localhost` (decision 6). The web app in the window is same-origin with the server, so its own POSTs carry a loopback `Origin` and pass.

### 2. SwiftUI for scenes and views, AppKit where SwiftUI has no say

The app uses the SwiftUI app life cycle: a `Window` scene for the single board window, a `Settings` scene, and a `MenuBarExtra` scene. All three are available from macOS 13 (checked in the SDK's `SwiftUI.swiftinterface`: `Window`, `MenuBarExtra` and `OpenWindowAction` are `@available(macOS 13.0, *)`), and `MenuBarExtra(isInserted:)` takes a binding, which is exactly the "switched by a setting" item (spec `menu-bar-item`). AppKit fills the gaps through an `NSApplicationDelegateAdaptor`:

- the Dock badge, `NSApp.dockTile.badgeLabel` (decision 10);
- clicking the Dock icon, `applicationShouldHandleReopen(_:hasVisibleWindows:)`;
- keeping the app alive with no window, `applicationShouldTerminateAfterLastWindowClosed` returning `false`;
- waking from sleep, `NSWorkspace.didWakeNotification`;
- opening other sites, `NSWorkspace.shared.open(_:)`;
- the web view, `WKWebView` in an `NSViewRepresentable` (decision 13).

Rejected: pure AppKit (an `NSStatusItem`, `NSWindowController`s and a hand-built settings window are more code for the same result); SwiftUI's own `WebView` and `WebPage` (decision 13).

### 3. Minimum macOS 26

The owner's Mac runs 27.2.1. Everything the app uses is available from macOS 13 or 14 except SwiftUI's newer conveniences, so the floor is a choice, not a constraint. macOS 26 is one release back: it keeps the door open for sharing the app later with someone a year behind, and it is the first release where the system renders Icon Composer icons natively (for older systems Xcode generates fallback images, per Apple's Icon Composer article). Rejected: 27 (no gain, excludes a year of machines); 14 or 15 (more to test against, nobody to serve).

### 4. Repo layout

```
KabanMac.xcodeproj/          project file, written by hand once (decision 5), and its shared scheme
App/                         the app target: a folder Xcode builds as a whole (synchronized folder)
  KabanApp.swift             scenes; app delegate adaptor
  AppDelegate.swift          Dock reopen, notification delegate, wake, last-window rule
  AppModel.swift             @MainActor @Observable: owns the core engine, publishes state to views
  DockTile.swift             the Dock badge and the Dock icon for the connection state (decision 10)
  Notifier.swift             UNUserNotificationCenter: permission, post, withdraw, click
  MenuBarContent.swift       the menu
  BoardWindow.swift          window content: explanation or web view
  WebViewHost.swift          WKWebView wrapper: navigation and new-window rules, content rules, process end
  SettingsView.swift         settings form, status line, permission line
  AppSettings.swift          UserDefaults keys, defaults, overrides
  OSLogSink.swift            the activity log (decision 14)
  Info.plist, Kaban.entitlements
Resources/
  AppIcon.icon               Icon Composer file: the white-background version in every appearance (decision 17)
  DockIcon-connected.png     1024 px, the white-background app tile, for the running app (decision 10)
  DockIcon-not-connected.png 1024 px, the black-background app tile, for the running app (decision 10)
  Assets.xcassets            the menu bar mark as a template image
KabanCore/                   local Swift package, Foundation only, no UI imports
  Package.swift
  Sources/KabanCore/
    ServerAddress.swift      parse and check the address (spec app-settings)
    Lanes.swift              the seven slugs; the waiting set; the display order
    Models.swift             Board, CardSummary, MoveEvent, decoding with the checks of decision 1
    KabanClient.swift        the three GETs and the page check, with deadlines
    SSEParser.swift          server-sent events framing, byte by byte (decision 8)
    EventStream.swift        opens the stream, yields MoveEvents
    WaitingStore.swift       the waiting set, revisions, banner decisions (decision 7)
    BannerBatcher.swift      one-second batching and the summary rule
    ConnectionSupervisor.swift  states, retry schedule, re-reads (decision 9)
    Clock.swift              injectable clock and sleep
    ActivityLog.swift        the log protocol and the entry formats
  Tests/KabanCoreTests/      Swift Testing unit tests, with a fake transport and a fake clock
Design/logo/                 the approved logo's Icon Composer layers, both app tiles and the mono mark, copied unchanged
scripts/
  build.sh                   xcodebuild with the settings of decision 6
  test.sh                    the quality gate (decision 18)
  install.sh                 copies the built app to ~/Applications
```

`KabanCore` has no `import SwiftUI`, `AppKit`, `WebKit` or `UserNotifications`; it makes decisions and the app carries them out. That is what makes the counting, banner and reconnect rules testable without a window, as asked.

### 5. Creating the Xcode project without the Xcode window

`xcodebuild` builds and tests projects but cannot create one, and Xcode has no documented command to make a new project. Three ways were weighed:

- **A hand-written project file (chosen).** Since Xcode 16 a target can build a whole folder as a "synchronized folder" (`PBXFileSystemSynchronizedRootGroup` in the project file): the project records only the folder, not each file, so files are added and removed on disk without touching the project, and the project file stays small (about 300 lines for one app target, one package reference and one scheme). Task 1.2 writes it once, with a shared scheme `KabanMac`, and checks that `xcodebuild -list` and a build succeed. After that agents never edit it except to change build settings. This rests on Apple's description of folders recording "only the folder path into the project file" and on Xcode 27.2 reading such a project; the exact file format is not documented by Apple, so task 1.2 proves it on this Mac.
- **XcodeGen or Tuist.** They generate the project from a short YAML or Swift file and are widely used, but each is a third-party tool to install and keep current, for a project file that is written once. Rejected; reconsidered only if task 1.2 fails.
- **Creating the project once in the Xcode window.** Works, but needs a person. It is the fallback for task 1.2, marked as such.

A Swift package alone cannot produce a signed `.app` with an `Info.plist`, entitlements and a compiled icon without hand-rolled bundling scripts, so the app target lives in the Xcode project and only the core lives in the package.

### 6. Building and testing from the command line

```
xcodebuild -project KabanMac.xcodeproj -scheme KabanMac -configuration Release \
  -derivedDataPath build/DerivedData build
swift test --package-path KabanCore
xcodebuild -project KabanMac.xcodeproj -scheme KabanMac -derivedDataPath build/DerivedData test
```

The product is `build/DerivedData/Build/Products/Release/Kaban.app`; `scripts/install.sh` copies it to `~/Applications/Kaban.app`, a stable place, so Launch Services, the Dock and Notification Centre always see the same app. The scheme's test action runs the `KabanCore` tests, so either command runs them. UI tests are not in this repo (decision 15).

Settings in the project: Swift 6 language mode with complete concurrency checking; `MACOSX_DEPLOYMENT_TARGET = 26.0`; `PRODUCT_NAME = Kaban`; `PRODUCT_BUNDLE_IDENTIFIER = xyz.databeets.kaban` (proposal, confirmed item 10); `CODE_SIGN_IDENTITY = -` with `CODE_SIGN_STYLE = Manual` and no `DEVELOPMENT_TEAM` (decision 16); `ENABLE_HARDENED_RUNTIME = YES`; `ENABLE_APP_SANDBOX = YES`; `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon`; `INFOPLIST_FILE = App/Info.plist`.

One local observation: `xcrun ictool --help` on this Mac answers "A required plugin failed to load … try running 'xcodebuild -runFirstLaunch'". Asset and icon compilation may need that one-time step, which installs system components and may ask for an administrator password, so task 1.1 has the owner run it if the first build fails on it.

### 7. The waiting set and banner decisions

`WaitingStore` is a value type with pure functions; the supervisor feeds it and acts on what it returns.

State: for every card seen, `id`, `board`, `lane`, `revision`, and `title` when known; the boards' keys and names; a `baseline` flag; the set of card ids in `needs-input` at the moment the connection was last lost (`beforeOutage`).

- **Merging.** A card is replaced only by data with a higher revision, or an equal revision that adds a title (spec `waiting-cards`, "Revisions never go backwards"). Cards are never removed by a read, since the API cannot delete cards; a read that no longer lists a card leaves it as it was.
- **Count.** The number of held cards whose lane is `approve`, `verify` or `needs-input`. A `count` entry is logged only when it changes.
- **Events.** An event for a known board updates the card (or creates it, without a title, and asks for a re-read of that board). An event for an unknown board asks for a re-read of the board list and that board.
- **Banner decisions** are returned as values: `post(card)`, `withdraw(card)`, `skip(card, reason)`. An event whose `lane` is `needs-input` and whose `from` is not, accepted by the merge, yields `post`. An event or read that moves a held card out of `needs-input` yields `withdraw` if a banner was posted for it. The first full read after launch or an address change only sets the baseline and yields nothing. A full read after a reconnect yields `post` for each card it finds in `needs-input` that is not in `beforeOutage` at the same or a higher revision; a card that came and went during the outage is simply not there.
- **Titles.** A `post` for a card without a title waits for that board's re-read (at most the 10-second request deadline, then it is posted with the id alone), so the banner can carry the title; this is within the spec's 2 seconds whenever the server answers normally.
- **Batching.** `BannerBatcher` holds posts for one second from the first one; if more than three are held when it fires, or one re-read produced more than three, it emits one `postSummary(n)`. Withdrawals are never held.
- **Settings and permission** are applied last, in the app: with banners off a `post` becomes `skip(off)`, with permission missing `skip(not-allowed)`.

Rejected: keeping only waiting cards. A card's leaving would still be seen in events, but the outage comparison and the never-go-backwards rule need the revision of every card. One small record per card is cheap.

### 8. The event stream client

`EventStream` sends `GET /api/v1/events/stream` with `Accept: text/event-stream` and `Cache-Control: no-cache` through `URLSession.bytes(for:)` (in the SDK's Foundation interface, `URLSession.AsyncBytes`), checks status 200 and the content type, and then feeds bytes to `SSEParser`, which implements the server-sent events framing: lines ended by CR, LF or CRLF; `event:`, `data:` (several joined by LF) and `id:` fields; comment lines starting with `:`; a blank line dispatching a message. The parser is written by hand because the async `lines` sequence's treatment of blank lines, which carry the dispatch, is not documented; byte-level parsing removes the doubt and is about 80 lines with its own unit tests.

Timeouts: `URLSessionConfiguration.timeoutIntervalForRequest` is an idle timer reset by each arrival of data (Apple's documentation of that property). The stream's session sets it to one day, so an idle stream is never cut by the app: the server's keep-alive comments are not contract, and the five-minute re-read (spec `waiting-cards`) covers a stream that dies silently. List requests and the page check use a separate ephemeral session and a 10-second deadline on the whole request, enforced with a task timeout rather than the idle timer, as the spec counts complete answers. Both sessions are ephemeral, with no cache, no cookies and an empty proxy dictionary, so nothing is stored and no system proxy is consulted for loopback.

Rejected: polling the lists instead of the stream (more load and up to a polling interval of delay); `EventSource` inside a hidden web view (a second web stack to supervise).

### 9. Connection supervisor

One actor owns the connection. Its states are `connecting`, `connected` and `notConnected(reason)`, logged on each change (spec `activity-log`).

- An attempt opens the stream, waits for its headers, sets `beforeOutage` if this is a reconnect, logs `reread connect`, reads the board list and every board's cards (sequentially, so a server with tens of boards takes tens of small requests), merges events that arrived meanwhile, and is then `connected`.
- Any failure from decision 8, or the stream ending, closes everything and schedules the next attempt after 1, 2, 4, 8, then 10 seconds, without end. The state stays `connecting` for 10 seconds after launch, an address change or a loss without a successful connection, then becomes `notConnected(unreachable)`; a wrong answer (decision 1) or a 421 or 403 becomes `notConnected(notKaban)` or `notConnected(refused)` at once. The badge rule and the Dock icon (spec `dock-badge`) follow these states: `notConnected` means the black icon and no badge.
- `Try again`, a wake from sleep and an address change cancel the wait and attempt at once; an address change also clears the `WaitingStore` and its baseline.
- While connected, a full re-read runs 5 minutes after the last one (`reread periodic`), and one re-read is queued at most while another runs.

All timing goes through `Clock`, so unit tests run the schedule, the 10-second rule and the five-minute re-read in milliseconds.

### 10. The Dock badge and the Dock icon

**Badge through `NSDockTile`, not the notification badge.** `NSApp.dockTile.badgeLabel` takes any string and is documented only as "the string to be displayed in the tile's badging area"; its documentation mentions no notification authorization. `UNUserNotificationCenter.setBadgeCount(_:)` (macOS 13) also sets the app icon's badge, but its page is silent on permission and the conventional reading is that it needs the badge authorization; tying the badge to a permission the owner might refuse would break spec `dock-badge`, "Badge does not need notification permission". So the app sets `badgeLabel` to the count, or `nil` for none, and logs each change. Task 1.4 confirms on this Mac that the badge shows with notifications refused.

**Icon for the connection state through `applicationIconImage`.** The owner chose the two versions of the logo as the connection signal: white background while connected, black background while not connected (spec `dock-badge`). Apple's page for `NSApplication.applicationIconImage` says to assign an image "when you want to temporarily change the app icon in the dock app tile", that the image "is scaled as needed so that it fits in the tile", and that setting `nil` restores the original icon; the `NSDockTile` page says the application tile "defaults to display the application's `applicationIconImage`" and that it "may be badged with a short custom string" whether it uses the default or a custom view, so the badge and the swapped icon combine. `DockTile` therefore:

- at launch, before anything else is shown, sets `applicationIconImage` to `DockIcon-connected.png` (the white tile), so the running app never shows a system-generated appearance variant of the bundle icon;
- on entering `notConnected`, sets it to `DockIcon-not-connected.png` (the black tile) and clears the badge, logging `icon not-connected` and `badge none`;
- on the first successful full read after that, sets it back to the white tile and restores the badge, logging `icon connected` and `badge <n>`;
- never sets `nil`, since the bundle icon could be rendered in the owner's chosen icon style rather than as the white tile.

Both images are the approved app tiles (`app-icon-light` and `app-icon-dark`) rendered at 1024 px, the size of the existing `icon_512x512@2x.png` renderings, and added to the bundle as resources, not to the app icon. Rejected: a custom `NSDockTile.contentView` (more code to draw what an image already is, and the page notes that window tiles with a custom view lose the application badge, a hint that custom views need more care); a Dock tile plug-in (`NSDockTilePlugIn`, "allow an app's Dock tile to be customized while the app is not running"), which would let the Dock show the black icon while the app is not running, but adds a second bundle and is not needed for the owner's request.

When the app is not running, the Dock shows the bundle's icon (decision 17), the white tile without a badge. The temporary override is not described as persisting after the app quits; the page does not say so either way, so task 1.7 checks it.

Not verified against Apple's documentation, so task 1.7 proves each on this Mac before group 4 relies on it: that a runtime `applicationIconImage` is shown as given, without the system applying the owner's Dark, Clear or Tinted icon style to it; that it has the same size and rounded shape as the system-rendered bundle icon next to other Dock icons (the tile art includes its own rounded corners, while bundle icons from Icon Composer are masked by the system); and that the Dock restores the bundle icon after the app quits.

### 11. Banners through `UNUserNotificationCenter`

- The delegate is set in `applicationWillFinishLaunching`, since the SDK header requires it before launch finishes for clicks that launch the app.
- Permission: `requestAuthorization(options: [.alert, .sound])` after the first successful connection when banners are on and `notificationSettings().authorizationStatus` is `.notDetermined` (spec `question-banners`). Apple's "Asking permission to use notifications" says only the first request prompts and that the status should be checked before posting; the app checks before every post. Provisional authorization is not used: it delivers quietly to Notification Centre only, which defeats a banner for a question. The badge option is not requested (decision 10).
- Posting: identifier `needs-input.<board>.<card>`, so a repost replaces and a withdrawal (`removeDeliveredNotifications(withIdentifiers:)`) removes exactly that card's banner; `threadIdentifier` is the board key; `userInfo` holds the board key; default sound. The summary uses identifier `needs-input.summary`.
- In the foreground, `userNotificationCenter(_:willPresent:)` returns `[.banner, .list, .sound]` (proposal, confirmed item 4).
- Clicking: `didReceive` reads the board key and opens the board window at `/boards/<key>`, or `/` for the summary.
- "Open System Settings" opens the notification settings with the `x-apple.systempreferences:com.apple.Notifications-Settings.extension` URL. That URL is not documented by Apple; if it stops working the button opens System Settings at its top level.

Not verified against Apple's documentation: whether notifications work for an ad-hoc signed app. Task 1.4 checks it before any banner work.

### 12. Launch at login: not in this slice

`SMAppService.mainApp.register()` (macOS 13, ServiceManagement) is the supported way, and it would be one toggle. It is left out because: the app is only useful when the server runs, and the server cannot start at login until its own `add-macos-background-service` change; the SDK header says registration fails with `kSMErrorInvalidSignature` when the bundle is "not properly code signed", and whether an ad-hoc signature counts is not documented; and the owner did not ask for it. It is a small follow-up once both are settled.

### 13. The board window: `WKWebView` behind a native check

`BoardWindow` shows either the native explanation (spec `board-window`) or `WebViewHost`. Before showing a page it asks `KabanClient` for `GET /` and loads the web view only on 200 with `text/html`. Once a page is shown it stays, because the web app reports its own connection state; `Reload` re-runs the check.

`WebViewHost` wraps `WKWebView` (from `WebKit`) and is its navigation and UI delegate:

- `webView(_:decidePolicyFor:decisionHandler:)` allows only URLs whose scheme, host and port equal the server's; anything else is cancelled and, for `http`, `https` and `mailto`, handed to `NSWorkspace.shared.open(_:)` (logged `external`), otherwise logged `blocked`.
- `webView(_:createWebViewWith:for:windowFeatures:)` returns `nil` and loads a same-origin URL in the existing view, or hands it on as above, so there is never a second window.
- `webViewWebContentProcessDidTerminate(_:)` shows "The board stopped."
- A `WKContentRuleList` compiled for the current address blocks every load and then exempts the server's origin (`url-filter` `.*` with `block`, then `^http://127\.0\.0\.1:4100/` with `ignore-previous-rules`), so no image, script, style, font, frame or fetch reaches another origin even from a page without a content security policy (spec "Nothing loaded from elsewhere"). It is recompiled when the address changes. Content rule lists are available since macOS 10.13; Apple's page describes them as rules "for modifying how a webpage loads content" in Safari's content blocker format, and task 4.4's check is what proves they stop each kind of load.
- The web view uses the default, persistent `WKWebsiteDataStore`, so the web app's local storage survives relaunches (spec "Page storage kept"). Web Inspector (`isInspectable`) is on in Debug builds only.

Rejected: SwiftUI's `WebView` with `WebPage` (macOS 26, in the SDK's WebKit interface). Its `NavigationDeciding` protocol covers link decisions, but new-window requests, the content process ending, and attaching a content rule list are each either absent from its interface or less direct than with `WKWebView`; this window needs all three.

App Transport Security: Apple's `NSAllowsLocalNetworking` page says that from macOS 14 "ATS no longer allows connections to IP addresses by default" and that individual addresses go in `NSExceptionDomains`; it does not mention loopback. The `Info.plist` therefore sets `NSAllowsLocalNetworking` to `YES`, as the page recommends as a statement of intent, and lists `127.0.0.1` and `localhost` under `NSExceptionDomains` with `NSExceptionAllowsInsecureHTTPLoads`. Task 1.3 checks that plain `http` to both works from `URLSession` and from the web view.

App Sandbox is on, with only `com.apple.security.network.client`, which Apple's entitlement page says a sandboxed app needs "to connect to a server process running on … the same machine". The app reads and writes no files of its own.

### 14. The activity log

`os.Logger` with subsystem = the bundle identifier and the five categories of spec `activity-log`, every interpolation marked `privacy: .public` (unified logging redacts dynamic strings by default, which would print `<private>` in a release build). Messages are built by `ActivityLog` in `KabanCore` from enums, so the formats are unit-tested and titles cannot slip in: no entry type takes a title or board name. A recording sink replaces it in unit tests.

### 15. How the scenarios are checked

The verifier keeps the checks in a separate repo, as for the server. They drive the built app from outside:

- **A stand-in server**, written by the verifier, that answers the three endpoints and `/` like Kaban, can be told to delay, hold, refuse, close the stream, send arbitrary SSE text, change cards without events and serve test pages, and records every request with its time and headers. A real Kaban server serves the scenarios that need no fault.
- **Xcode UI tests in the checks repo's own Xcode project**, which launch the installed app by its bundle identifier: `XCUIApplication(bundleIdentifier:)` (Xcode 16.3 and later) launches "the default app build … as determined by Launch Services" when the app is not built by the test scheme. Launch arguments carry the one-launch overrides (spec `app-settings`), which `UserDefaults`' argument domain reads ahead of the app's saved settings ("temporary overrides … discarded after the app quits", Apple's `UserDefaults` page).
- **The unified log**, read with `log stream` or `log show` filtered on the subsystem.
- **Accessibility identifiers** the app sets so checks do not depend on wording: `board.window`, `board.webView`, `board.explanation`, `board.explanation.case`, `board.waitingList`, `board.tryAgain`, `board.openSettings`, `settings.serverAddress`, `settings.serverAddress.error`, `settings.showMenuBarItem`, `settings.showBanners`, `settings.permission`, `settings.status`, `menubar.item`.

Of the 114 scenarios, 76 are automated entirely; 26 are automated through the activity log while what they show on screen (the Dock tile's badge and icon version, a banner's text, Notification Centre, the default browser opening) needs a person or a screenshot; 12 need a person (permission prompts and refusals, clicking a banner or the Dock icon, sleep and wake, ending the web content process, the Dock icon after quitting). Each requirement's "Check:" line says which.

Not verified against Apple's documentation, so task 1.5 tries each on this Mac and the checks fall back to a person where one fails: whether UI tests can read the badge and click the app's item through the Dock's accessibility tree (`XCUIApplication(bundleIdentifier: "com.apple.dock")`); whether `MenuBarExtra` items appear to UI tests as status items of the app; whether banners can be read through Notification Centre's process; and which privacy permissions (Accessibility, Automation) the test runner needs, which a person grants once.

### 16. Signing: to run locally only

With no identity installed, the project signs ad hoc (`CODE_SIGN_IDENTITY = -`, Xcode's "Sign to Run Locally"), with no team. Apple's notarization page lists ad hoc signatures among those not accepted for distribution, so the app runs only on Macs that built it. Known effects: the signature changes with every build, so any permission the system ties to the signature rather than the bundle identifier may be asked again after a rebuild (not documented either way; task 1.4 notes what happens to notification permission); and the hardened runtime is on from the start, so it is not a surprise later.

Sharing the app later needs: an Apple Developer Program membership and a "Developer ID Application" certificate; the hardened runtime (already on); a secure timestamp; no `get-task-allow` entitlement in the release build; notarization with `notarytool` and stapling with `stapler` (Apple, "Notarizing macOS software before distribution"); a real bundle identifier on a domain the owner controls; and a decision on updates. None of it changes the specs.

### 17. The app icon: the white version in every appearance

Before the review the plan used the two versions of the logo as the app icon's light and dark appearances. They now mean connected and not connected (decision 10), so the bundle icon must not switch between them by itself. Apple's Human Interface Guidelines (app icons) say that on macOS "people can choose whether their … app icons are default, dark, clear, or tinted" and that "the system automatically generates variants you don't provide"; for a plain bitmap icon "the system attempts to segment your icon … to create an icon with two layers" for the dark and tinted variants. So leaving the Dark appearance out would not keep the icon white: the system would make its own dark variant.

The bundle icon is therefore one Icon Composer file, `Resources/AppIcon.icon`, built from the approved logo's foreground layers (`icon-composer/1-note.svg`, `2-fold.svg`, `3-k.svg`, back to front, square, unmasked, no background), with the background set to `#FFFFFF` for both the Default and the Dark appearance, so the Dark variant is supplied, and is the white tile. Clear and tinted variants are left to the system: they are the owner's own choice of icon style, they do not use the black tile, and the running app covers them anyway with its explicit image (decision 10). The file goes in the project and its name matches the target's App Icon setting (`ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon`), replacing an `AppIcon` asset catalog, per Apple's Icon Composer article. Icon Composer is bundled with Xcode 27.2 (`Xcode.app/Contents/Applications/Icon Composer.app`, version 27.2). Making the `.icon` file needs that app's window, so task 5.2 is marked as needing a person or an agent that can drive the screen; its format is a folder with the layers and a JSON description, but Apple does not document it, so it is not written by hand.

Not verified: that Icon Composer accepts the same background for Default and Dark and that the system then uses it as the dark variant rather than generating one; task 1.7 checks it with a throwaway icon. Fallback: an `AppIcon` set in `Assets.xcassets` with the white tile's PNGs for the "Any" appearance and again for the "Dark" appearance.

Inputs, copied unchanged into `Design/logo/` (task 5.1): the three layers, `app-icon-light.svg`, `app-icon-dark.svg`, their 1024 px renderings and `mono.svg`, from the approved logo files.

The menu bar mark is `mono.svg` as a template image in `Assets.xcassets`, so the system tints it for light and dark menu bars.

### 18. Quality gate

From the repo root, `scripts/test.sh` runs, each exiting 0:

- `swift format lint --strict --recursive App KabanCore` (the formatter ships with the Swift 6.4 toolchain as `swift format`, version 6.4.4 here; configuration in `.swift-format`);
- `swift build --package-path KabanCore -Xswiftc -warnings-as-errors`;
- `swift test --package-path KabanCore`;
- `xcodebuild … -configuration Release build` with `SWIFT_TREAT_WARNINGS_AS_ERRORS = YES`;
- a script check that the built app's `Info.plist` has the ATS keys of decision 13 and that `codesign -d --entitlements -` shows exactly the sandbox and network-client entitlements.

Rejected: SwiftLint (third-party; the compiler's strict concurrency and warnings-as-errors plus `swift format` are enough here).

### 19. Every SHALL has a scenario, and says how it is checked

Each requirement holds one behaviour with at least one scenario, and ends with a "Check:" line, so the verifier can tell automated scenarios from those needing a person (decision 15). Wording the app shows is fixed in the specs where a check reads it; everything else about appearance follows the system.

## Risks / Trade-offs

- [The stream dies without closing and the app shows a stale count] → rare on loopback (a dead server process closes its sockets); the five-minute re-read and the wake rule bound it.
- [Every full read transfers every card on every board, including all of Archive] → acceptable for one owner's boards (hundreds of cards, tens of kilobytes per board); it happens on connect, after new boards, and every five minutes. A server-side lane filter per board could cut it to the three waiting lanes, at the cost of losing revisions for leaving cards; revisit if boards grow large.
- [Notifications, or the badge, behave differently for an ad-hoc signed app] → task 1.4 checks both before anything depends on them.
- [ATS refuses plain `http` to `127.0.0.1`] → explicit exceptions in `Info.plist`, checked by task 1.3.
- [The hand-written project file is rejected by Xcode] → task 1.2 proves it first; fallback is creating the project once in Xcode (a person), or XcodeGen.
- [UI tests cannot reach the Dock, the menu bar item or Notification Centre] → the activity log and the in-app status line observe the same facts; only the on-screen confirmation is left to a person, as already marked.
- [Banners repeat when a card bounces in and out of Needs input] → each entry is a new question by the owner's rule; the one-second batch and the summary cap a burst.
- [A banner's title waits for a board re-read] → a title read is one small request; the banner is posted without a title after 10 seconds at worst.
- [The running app's swapped icon looks different from the system-rendered icon (size, corner shape, glass effect), or the system applies the owner's icon style to it] → task 1.7 proves it first; if it does, the images are adjusted to the system's icon grid, or the fallback asset catalog is used for both.
- [When the app is not running the Dock shows the white icon although nothing is connected] → stated as a remaining assumption; a Dock tile plug-in could change it later.
- [The owner's separate notification centre for agents also notifies about the same question] → not designed around (proposal, remaining assumption 14); banners can be switched off here.
- [The server's port is taken by something that is not Kaban] → reported as "not a Kaban server", and nothing is loaded in the window.

## Migration Plan

None: the repo is new and the app keeps no data besides its settings and the web view's storage. Removing it means deleting `~/Applications/Kaban.app` and its preferences (`defaults delete xyz.databeets.kaban`). The server is not touched.

## Open Questions

- Whether a server-side keep-alive interval should become part of the server's contract, so the app could detect a silent stream sooner than the five-minute re-read. Deferrable: it would only shorten a timer.
