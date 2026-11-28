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
  LoginItem.swift            Open at Login through SMAppService.mainApp; how the app was launched (decision 12)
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

State: for every card held, `id`, `board`, `lane`, `revision`, and `title` when known; the boards' keys and names; a `baseline` flag; for each card in `needs-input` at the moment the connection was last lost, its revision then (`beforeOutage`); and the cards counted by an open summary banner.

- **Replacing on a full read** (spec `waiting-cards`, "Full read on connecting", amended after review). A full read is staged, not merged: the board list and each board's cards are collected, and while a board's cards are being read every event for that board is also recorded in the stage. When the last answer arrives, the held state is swapped for the stage in one step: exactly the boards and cards it listed, at the lanes and revisions listed, whatever was held before; boards and cards it did not list are gone. Before the swap, each recorded event is applied to the staged answer only if that answer does not list the card or lists it at a lower revision ("Events during a read"). This replaces the earlier "cards are never removed by a read" rule, which kept a removed board, a removed card, or a server whose data was replaced at lower revisions counted for ever; the case that rule protected, an event arriving while an older read is in flight, is now the explicit staging rule. A read of one board's cards (a new board, a title) is staged and swapped the same way for that board only. A failed full read leaves the held state untouched.
- **Merging events.** Between reads, an event replaces a held card only if its revision is higher; a repeated or older event changes nothing ("Revisions never go backwards between events").
- **Count.** The number of held cards whose lane is `approve`, `verify` or `needs-input`. A `count` entry is logged only when it changes.
- **Events.** An event for a known board updates the card (or creates it, without a title, and asks for a re-read of that board). An event for an unknown board asks for a re-read of the board list and that board.
- **Banner decisions** are returned as values: `post(card)`, `withdraw(card)`, `withdrawSummary`, `withdrawAll`, `skip(card, reason)`. An event whose `lane` is `needs-input` and whose `from` is not, accepted by the merge, yields `post`, also while the first full read is still in flight (spec `question-banners`, "Question during the first read"). An event or swap that moves a held card out of `needs-input`, or drops it, yields `withdraw` if a banner was posted for it; when that leaves no card of the open summary in `needs-input`, it also yields `withdrawSummary`. The first full read after launch or an address change yields nothing for the cards it lists in `needs-input`, except those a recorded event moved there during the read. A full read after a reconnect yields `post` for each card it lists in `needs-input` unless `beforeOutage` holds that card at the same or a higher revision; so a question answered and asked again during the outage, which has a higher revision, gets a new banner, and one that came and went is simply not there.
- **Titles.** A `post` for a card without a title waits for that board's re-read (at most the 10-second request deadline, then it is posted with the id alone), so the banner can carry the title; this is within the spec's 2 seconds whenever the server answers normally.
- **Batching.** `BannerBatcher` holds posts for one second from the first one; if more than three are held when it fires, or one re-read produced more than three, it emits one `postSummary(n)`. Withdrawals are never held.
- **Settings and permission** are applied last, in the app: with banners off a `post` becomes `skip(off)`, with permission missing `skip(not-allowed)`.

Rejected: keeping only waiting cards. A card's leaving would still be seen in events, but the outage comparison and the revision rules need the revision of every card. One small record per card is cheap. Rejected after review: merging reads into what is held (the defect above).

### 8. The event stream client

`EventStream` sends `GET /api/v1/events/stream` with `Accept: text/event-stream` and `Cache-Control: no-cache` as a `URLSessionDataTask` whose delegate receives the body block by block (corrected 2026-11-28; the plan said `URLSession.bytes(for:)`, which the build does not use), checks status 200 and the content type, and then feeds bytes to `SSEParser`, which implements the server-sent events framing: lines ended by CR, LF or CRLF; `event:`, `data:` (several joined by LF) and `id:` fields; comment lines starting with `:`; a blank line dispatching a message. The parser is written by hand because the async `lines` sequence's treatment of blank lines, which carry the dispatch, is not documented; byte-level parsing removes the doubt and is about 80 lines with its own unit tests.

Why a delegate, and the bounded buffer (second review, 2026-11-28; `README.md`, "Deviations from the design"): the delegate's `urlSession(_:dataTask:didReceive:)` hands each block to the parser as it arrives, so the byte that takes a line past the limit is seen at once even when no line end follows, and the task is cancelled then. `URLSession` keeps receiving whether or not anyone reads, so the buffer between the delegate and the parser is bounded: at most 8 MiB may wait to be read, counted in bytes whatever the size of the blocks (`StreamTaskDelegate.bufferLimit`, with the delegate adding each block's size and the reader subtracting what it takes; corrected after a review finding: an earlier count of 128 blocks of at most 64 KiB was filled by many small events after about 25 KB). When a block would take the waiting bytes past it, the task is cancelled and the stream fails, which the supervisor treats as a lost connection: it reconnects and reads every board again. The cost is that a reader more than 8 MiB behind reconnects instead of catching up. A stand-in cannot make the app fall behind, so no spec scenario covers this; unit tests and a loopback test (256 MiB sent with nobody reading closes the connection before 64 MiB have been sent) do.

Timeouts: `URLSessionConfiguration.timeoutIntervalForRequest` is an idle timer reset by each arrival of data (Apple's documentation of that property). The stream's session sets it to one day, so an idle stream is never cut by the app once it is open; until its response headers arrive, though, the stream request has the same 10-second deadline as every other request, enforced with a task timeout (added 2026-11-28, after the verifier's stand-in that accepts and never answers showed the attempt would otherwise wait for ever): the server's keep-alive comments are not contract, and the five-minute re-read (spec `waiting-cards`) covers a stream that dies silently. List requests and the page check use a separate ephemeral session and a 10-second deadline on the whole request, enforced with a task timeout rather than the idle timer, as the spec counts complete answers. Both sessions are ephemeral, with no cache, no cookies and an empty proxy dictionary, so nothing is stored and no system proxy is consulted for loopback.

Redirects (spec `server-connection`, "No redirects"): both sessions have a task delegate whose `urlSession(_:task:willPerformHTTPRedirection:newRequest:completionHandler:)` calls the handler with `nil`, which Apple's page says refuses the redirect "and return[s] the body of the redirect response"; the page also says this callback is called only for default and ephemeral sessions, which these are. The 3xx answer is then classified as not Kaban. Every request URL is built from the configured address only, never from anything the server sent.

Answers that are not Kaban (spec `server-connection`, amended after review): the stream answering with a status other than 200, 421, 403 or 5xx, or without `text/event-stream`, is classified as `notKaban`, like a wrong list, not as a failure to connect. A 5xx answer to any of the app's requests (stream, lists, page check) is classified as `serverError` and handled exactly as `unreachable` (spec `server-connection`, "Server errors count as unreachable"; proposal, confirmed item 20): a real Kaban server that restarts or fails for a moment must not flip the app to "not a Kaban server" and drop the badge at once. So a connection that cannot be made, a timeout, a stream that ends and a 5xx answer count as `unreachable`; 3xx stays `notKaban` (no redirects).

Line limit: `SSEParser` keeps at most 1,048,576 bytes of the current line (the server's own request-body limit, so no event it emits can need more). One more byte without a line end makes it report `lineTooLong`; the stream is cancelled, `stream-line-too-long <address>` is logged, and the supervisor treats it as a lost connection.

Rejected: polling the lists instead of the stream (more load and up to a polling interval of delay); `EventSource` inside a hidden web view (a second web stack to supervise).

### 9. Connection supervisor

One actor owns the connection. Its states are `connecting`, `connected` and `notConnected(reason)`, logged on each change (spec `activity-log`).

- An attempt opens the stream, waits for its headers, sets `beforeOutage` if this is a reconnect, logs `reread connect`, reads the board list and every board's cards (sequentially, so a server with tens of boards takes tens of small requests), merges events that arrived meanwhile, and is then `connected`.
- Any failure from decision 8, or the stream ending, closes everything and schedules the next attempt after 1, 2, 4, 8, then 10 seconds, without end. The state is `connecting` only during the 10 seconds after a launch, an address change or a loss while connected, then becomes `notConnected(unreachable)`; a wrong answer (decision 8) or a 421 or 403 becomes `notConnected(notKaban)` or `notConnected(refused)` at once. The badge rule and the Dock icon (spec `dock-badge`) follow these states: `notConnected` means the black icon and no badge.
- **No stuck `connecting`** (spec "No stuck connecting", from the review). The first build moved to `connecting` whenever a stream opened, and stayed there when the read after it failed while already not connected, with no timer pending to leave it. The rule now: an attempt made while `notConnected` never changes the state by itself; it ends in `connected` on a complete full read, or in `notConnected(reason)` with the reason of its own failure, logged only when the reason changes. `connecting` is entered only from `connected` (a loss), at launch and on an address change, and always with its 10-second timer running. A unit test drives every failure point of an attempt from each state and checks that no path ends in `connecting` without that timer.
- **Retry timing** (spec `server-connection`, "Retry timing", 2026-11-28): each delay is a timer started when the failed attempt ends (its last answer received, its connection refused or closed, or its deadline passed), never when it started, so a slow failure does not shorten the next wait. The spec allows the next stream request to arrive 0.1 seconds early to 0.5 seconds late; the first real run measured 10.39 and 10.57 seconds start to start for attempts whose failure came about 0.4 to 0.6 seconds after they began, which this rule accounts for.
- `Try again`, a wake from sleep and an address change cancel the wait, and any attempt still waiting for an answer, and attempt at once; an address change also clears the `WaitingStore` and its baseline and withdraws every banner (`withdrawAll`) before the first request to the new address.
- While connected, a full re-read runs 5 minutes after the last one (`reread periodic`), and one re-read is queued at most while another runs.

All timing goes through `Clock`, so unit tests run the schedule, the 10-second rule and the five-minute re-read in milliseconds.

**App Nap is off while the app runs** (second review, 2026-11-28; spec `server-connection`, "Timers hold in the background"). The retry tolerance (0.1 s early to 0.5 s late) and the 10 to 12 seconds before the not-connected icon must hold while Kaban is behind other windows or has none, as after a login launch, and App Nap may delay a background app's timers by more than that; the first real run measured retries 0.39 s and 0.57 s late with Kaban in the background. At launch the app calls `ProcessInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason:)` and holds the activity until it quits. Cost: macOS no longer throttles or coalesces Kaban's timers and network callbacks in the background, so it wakes the processor a little more often than a napping app would (while connected it mostly waits on the stream, with a full read every five minutes; while not connected it makes an attempt every 10 seconds); the activity also turns off sudden and automatic termination, so macOS asks Kaban to quit at log-out instead of ending it. It does not keep the Mac awake: "allowing idle system sleep" takes no idle-sleep assertion. WebKit's own processes are not affected. Rejected: a tolerance wide enough for App Nap (the spec's half second would have to become seconds), and `NSAppSleepDisabled` in `Info.plist` (undocumented as a supported key).

### 10. The Dock badge and the Dock icon

**Badge through `NSDockTile`, shown by the Dock only with the notification badge setting (corrected 2026-11-28).** The app sets `NSApp.dockTile.badgeLabel` to the count, or `nil` for none, and logs each change. Apple's page documents it only as "the string to be displayed in the tile's badging area" and mentions no notification authorization, so this design first said the badge needs no notification permission. That was wrong on this system. Evidence from real use on 2026-11-28, macOS 27.2.1, at the Verify stage:

- The first build asked for alerts and sound only, and the owner allowed that. The app then set the badge label on every change (`badge 1` to `badge 3`), and the Dock's own log shows it received each label within a millisecond, yet the Dock drew no badge. The menu bar item showed the count.
- The fixed build logged at launch `permission authorization=authorized alert=enabled sound=enabled badge=not-supported`, asked again for alerts, sound and badge, logged `permission-request alert+sound+badge granted` 70 milliseconds later with no prompt shown (notifications were already allowed), then `permission … badge=enabled`, and the red badge appeared. The owner confirmed it by eye.

So the Dock draws an app's badge label only while that app's notification badge setting ("Badge application icon" in System Settings › Notifications) is on, and that setting exists only once the app has asked for the badge option. Apple's pages for `badgeLabel`, `setBadgeCount(_:)` and "Asking permission to use notifications" do not say this; it is an observed fact of macOS 27.2.1, recorded here and in "Platform notes". Consequences: the app asks for `.badge` together with alerts and sound (decision 11); with notifications refused or the badge setting off there is no Dock badge, and nothing the app can do brings it back; the white or black Dock icon still shows the connection (it is `applicationIconImage`, not a badge); the count stays in the status line and, if switched on, the menu bar item, and settings say why the Dock badge is missing and point to `Show in menu bar` (spec `app-settings`, "Count without the Dock badge"; the owner chose this hint on 2026-11-28, over the app turning the menu bar item on by itself). `setBadgeCount(_:)` is still not used: it would add nothing to `badgeLabel` under the same setting.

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
- Permission (corrected 2026-11-28, see decision 10): `requestAuthorization(options: [.alert, .sound, .badge])` after each successful connection when `shouldRequest` holds: the authorization status is `.notDetermined`, or it is `.authorized` (or `.ephemeral`) while `badgeSetting` is `.notSupported`, which is what an earlier request without the badge leaves behind. It is asked whether or not banners are switched on in the app, because the Dock badge needs it; the app's own switch still decides alone whether banners are posted, and the system's alert setting decides whether they can be. Apple's "Asking permission to use notifications" says only the first request prompts; a later request that adds an option was granted on this Mac without a prompt, 70 ms after it was made. Provisional authorization is not used. The permission state (`notificationSettings()`) is read at launch, after each request, when the app becomes active and when the settings window is shown, and logged when it changes (spec `activity-log`, "Permission entries"). Each request's result, or its error domain and code, is logged.
- Posting is logged `posted …` only in the completion of `add(_:)` without an error; with an error it is logged `post-failed <board>/<card> <domain> <code>` (or `post-failed-summary`) and the card counts as having no banner. The first build logged `posted` before the system answered, so the log could not show a failed post (2026-11-28; both banners in question had in fact been delivered while a Focus mode was on).
- Posting: identifier `needs-input.<board>.<card>`, so a repost replaces and a withdrawal (`removeDeliveredNotifications(withIdentifiers:)`) removes exactly that card's banner; `threadIdentifier` is the board key; `userInfo` holds the board key; default sound. The summary uses identifier `needs-input.summary`, with the counted cards' identifiers in its `userInfo`.
- Withdrawing (spec `question-banners`, added after review): at launch, after the first complete full read, the app lists its delivered notifications (`getDeliveredNotifications`) and removes every card banner whose card that read does not list in `needs-input`, and every summary, since the cards a summary from an earlier run counted are not known to this run. A summary of this run is removed once none of its cards is in `needs-input`. On an address change, `removeAllDeliveredNotifications` runs before connecting. Nothing of the old server is posted after it (spec `question-banners`, "Banners cleared on an address change", amended at the second review; remaining assumption 31): the app drops every queued list of banner actions whose server is no longer the configured address; the notifier counts address changes and stops carrying out a list of banner actions as soon as the count moves; a post the system accepts only after the change (its `add` was already in flight) is taken down again at once, so the log shows `posted <board>/<card>` followed by `withdrawn <board>/<card>` (a summary likewise, with each of its cards); and the supervisor, on the change, empties the one-second batch, forgets the posts waiting for a title and stops its batch timer, while its generation number discards every later result of the old address's attempts and reads; so a post that was waiting for a card's title or for the batch is dropped, never posted.
- In the foreground, `userNotificationCenter(_:willPresent:)` returns `[.banner, .list, .sound]` (proposal, confirmed item 4).
- Clicking: `didReceive` reads the board key and opens the board window at `/boards/<key>`, or `/` for the summary.
- "Open System Settings" opens the notification settings with the `x-apple.systempreferences:com.apple.Notifications-Settings.extension` URL. That URL is not documented by Apple; if it stops working the button opens System Settings at its top level.

Not verified against Apple's documentation: whether notifications work for an ad-hoc signed app. Task 1.4 checks it before any banner work.

### 12. Open at Login

The owner asked for it after the plan had deferred it, so it is in this change (spec `app-settings`, "Open at Login setting", "… shows the system's state", "… needs approval", "… switched against a stale state", "… refused"; spec `board-window`, "Opened at login").

**Wording.** Apple's own label is "Open at Login": Apple Support's "Change Login Items & Extensions settings on Mac" names the list in System Settings › General › Login Items & Extensions "Open at Login" ("Choose login items that open automatically when you log in"). The checkbox uses exactly that label. No current Human Interface Guidelines page on login items was found; the rule that an app must not make itself a login item without the person choosing it is stated in App Review Guideline 2.4.5 (iii), which says Mac App Store apps "may not auto-launch or have other code run automatically at startup or login without consent". Kaban is not distributed through the Mac App Store, but follows the same rule: the checkbox is off on a fresh install, and only the person's click registers the app.

**Mechanism.** `SMAppService.mainApp` (ServiceManagement), with `register()` and `unregister()`. The SDK header says, for the main application, that "the application will be launched on subsequent logins"; `status` is one of `notRegistered`, `enabled`, `requiresApproval` ("the user needs to take action in System Settings … returned if the user revokes consent") and `notFound`; `openSystemSettingsLoginItems()` "opens System Settings to the Login Items panel". All are `API_AVAILABLE(macos(13.0))`, below the app's minimum of macOS 26. `LoginItem` reads `status` each time the settings window appears, each time the app becomes active while the settings window is open (`applicationDidBecomeActive`; proposal, confirmed item 23: with the window left open, removing Kaban in System Settings had left the checkbox on), before acting on a click, and after every `register()` or `unregister()`; the checkbox is on only for `enabled`; `requiresApproval` shows the approval text and the button; `notRegistered` and `notFound` show off. The toggle calls `register()` or `unregister()` only on the person's click, only when the read just before it shows a state other than the one asked for, and never writes a value equal to the current one (decision 21). Turning it off when that read already finds Kaban unregistered, or when `unregister()` throws and the status read after it is anything but `enabled` (the code looks at that status, not at the error's code), counts as done: the checkbox ends off with no refusal text and no `login-item refused` entry (spec "Open at Login switched against a stale state"; proposal, remaining assumption 29).

**When a `login-item` entry is written** (spec `activity-log`, "When login-item entries are written"). The controller remembers the last status it logged since launch. A `register()` or `unregister()` made for a click is always followed by one `login-item <status>` entry with the status read after it, even if unchanged, so each click that reaches macOS is visible in the log; every other read (window shown, app active, the read before a click) logs only when its status differs from the remembered one, and the first read after launch always logs. So a click that the read before it shows to be already satisfied writes at most the one entry of that read, and coming back to Kaban with nothing changed writes nothing.

**Errors.** The header lists `kSMErrorAlreadyRegistered` (treated as success), `kSMErrorLaunchDeniedByUser` (shown as approval needed) and `kSMErrorInvalidSignature` "if the app bundle is not properly code signed". That last one is the open question this design already carried: whether an ad-hoc signature ("Sign to Run Locally", decision 16) counts as properly signed is not documented. Task 8.1 answers it on this Mac first. If registration is refused for the signature, the fallback is the spec's: the checkbox is disabled with "Open at Login needs a copy of Kaban signed for distribution." There is no workaround: the app never writes a property list to `~/Library/LaunchAgents`, never uses the deprecated `SMLoginItemSetEnabled`, and never edits login items through scripting.

**Observed on the owner's Mac (2026-11-27, 23:47).** The installed, ad-hoc signed build logged `login-item not-found` and two seconds later `login-item enabled`: macOS accepted a copy signed only to run locally as a login item. So the "refused for the signature" path (spec `app-settings`, "Open at Login refused") cannot be produced on this machine with this build; its scenarios stay for other copies and are manual. Not yet known: whether macOS opens the app at the next login and with the login flag set (task 8.1), and whether the registration survives a reinstall, since the app has been reinstalled twice since with a new ad-hoc signature each time (task 10.4). For a never-registered app, `status` reads `notFound`, not `notRegistered` (the builder's probe); the checkbox shows both as off and the log names whichever it reads.

**Sandbox.** Apple's `SMAppService` and ServiceManagement pages say nothing about the App Sandbox or about entitlements, and the header lists no entitlement for `mainApp`. So it could not be confirmed from Apple's documentation that the call is allowed in a sandboxed app, only that no entitlement is documented as needed. Task 8.1 runs it from the sandboxed, ad-hoc signed build, which settles both points for this app. A developer forum thread reports that items registered this way can appear under "Allow in the Background" rather than "Open at Login"; task 8.1 records where Kaban appears, and the approval text names only the pane, not the list.

**Telling a login launch apart.** The SDK's `AERegistry.h` documents `keyAELaunchedAsLogInItem` ('lgit'): "If present in a kAEOpenApplication event, application was launched as a login item and probably shouldn't open up untitled documents, etc." The app reads it from `NSAppleEventManager.shared().currentAppleEvent` in `applicationWillFinishLaunching`. Whether macOS sets it when it opens a `mainApp` login item registered through `SMAppService` is not documented, so task 8.1 checks it with a real log-out and log-in. If it is not set, the app cannot tell the two apart with documented API, and the spec's fallback applies: every launch counts as the person's and opens the window. Rejected: guessing from time since login or from the parent process (undocumented, fragile).

**At login.** Nothing else changes: the single-instance check (decision 20) runs first, so the person opening Kaban while the login copy runs brings that copy forward and opens its window through the reopen path; the supervisor starts as on any launch, so a server that starts later at login, on any configured port, is picked up by the retry schedule within about 10 seconds of answering, with the black icon until then (decision 10). `launched at-login` or `launched by-person` and every `login-item <status>` are logged in category `login`.

### 13. The board window: `WKWebView` behind a native check

`BoardWindow` shows either the native explanation (spec `board-window`) or `WebViewHost`. Before showing a page it asks `KabanClient` for `GET /` and loads the web view only on 200 with `text/html`. Once a page is shown it stays, because the web app reports its own connection state; `Reload` re-runs the check.

Which explanation (proposal, confirmed item 24; spec `board-window`, "Explanation follows the page check" and "Connecting explanation"). The case comes from the latest page check's result (`ExplanationChooser`): a check that cannot connect, times out after 10 seconds or gets a 5xx gives `unreachable` whether the supervisor is connecting, connected or not connected as unreachable; only while it is not connected as `notKaban` or `refused` does such a check, or a 404, show that case. The connection state never produces `connecting`. `connecting` is the window's content from the moment it opens until the first check since then answers: it is the initial content, and it is set again when the window closes and when the address changes while the window is closed, so it is what an opening shows. A re-check while the window is open (`Try again`, `Reload`, a connection change) keeps the current content, explanation or page, until its answer. An address change while it is open keeps an explanation, but `WebViewHost.setAddress` clears a page at once (an empty document), so the old server's page never stays under the new address; the window stays so, without `explain connecting`, until the new address's check answers (spec `board-window`, "Address change while open"; remaining assumption 35). Each explanation the window comes to show writes one `explain <case>` entry, `connecting` once per opening (so a page check that never answers shows in the log as `explain connecting` with nothing after it for 10 seconds), and an unchanged result writes none, except `stopped`. The explanation's list of waiting cards, like the menu bar item's, comes from `AppModel`'s last known waiting cards, which are kept, not cleared, on entering `notConnected` and cleared only at launch and on an address change; while `notConnected` both are headed `Last known: N waiting (not connected)` (spec `board-window`, "Waiting list in the explanation", and spec `menu-bar-item`). The Dock badge is still removed then (decision 10).

`WebViewHost` wraps `WKWebView` (from `WebKit`) and is its navigation and UI delegate:

- `webView(_:decidePolicyFor:decisionHandler:)` allows only URLs whose scheme, host (in any letter case) and port equal the server's, a port left out counting as the scheme's default: WebKit writes an address on port 80 without the port, and before the second review every load at `http://localhost:80` was therefore blocked and the window stayed blank (spec `board-window`, "Address on port 80"; proposal, remaining assumption 27). The content rule list has the matching extra exemption, the origin without `:80`. For such an address `URLSession` sends `Host: localhost`, without the port, which spec `server-connection`, "One server address", allows. Anything else is cancelled; it is handed to `NSWorkspace.shared.open(_:)` (logged `external`) only when the action's `navigationType` is `.linkActivated` (a person clicked a link) and the scheme is `http`, `https` or `mailto`. Everything else, including script-driven navigation and a server redirect to another origin, is logged `blocked` (spec "Other sites open in the default browser", amended after review: the first build handed script navigations to the browser).
- `webView(_:createWebViewWith:for:windowFeatures:)` returns `nil`; a same-origin URL is loaded in the existing view; another site's URL is handed on only when the action's `navigationType` is `.linkActivated`, and is otherwise logged `blocked`, so a page's `window.open` cannot open the browser and there is never a second window.
- `webViewWebContentProcessDidTerminate(_:)` shows "The board stopped."
- A `WKContentRuleList` compiled for the current address blocks every load and then exempts the server's origin (`url-filter` `.*` with `block`, then `^http://127\.0\.0\.1:4100/` with `ignore-previous-rules`), so no image, script, style, font, frame or fetch reaches another origin even from a page without a content security policy (spec "Nothing loaded from elsewhere"). It is recompiled when the address changes. Content rule lists are available since macOS 10.13; Apple's page describes them as rules "for modifying how a webpage loads content" in Safari's content blocker format, and task 4.4's check is what proves they stop each kind of load.
- The web view uses the default, persistent `WKWebsiteDataStore`, so the web app's local storage survives relaunches (spec "Page storage kept"). Web Inspector (`isInspectable`) is on in Debug builds only.

Rejected: SwiftUI's `WebView` with `WebPage` (macOS 26, in the SDK's WebKit interface). Its `NavigationDeciding` protocol covers link decisions, but new-window requests, the content process ending, and attaching a content rule list are each either absent from its interface or less direct than with `WKWebView`; this window needs all three.

App Transport Security: Apple's `NSAllowsLocalNetworking` page says that from macOS 14 "ATS no longer allows connections to IP addresses by default" and that individual addresses go in `NSExceptionDomains`; it does not mention loopback. Task 1.3's probe found that plain `http` to `127.0.0.1` and `localhost` works from `URLSession` and from the web view with no App Transport Security keys at all, and fails only when `NSAllowsLocalNetworking` is set to `NO` with no exception. Since `NSAllowsLocalNetworking = YES` covers far more than loopback (unqualified names, `.local` names and every IP address), it is dropped after review. The `Info.plist` keeps only `NSExceptionDomains` entries for `127.0.0.1` and `localhost` with `NSExceptionAllowsInsecureHTTPLoads`, so the exceptions are no wider than loopback and still state the intent if the default ever tightens.

App Sandbox is on, with only `com.apple.security.network.client`, which Apple's entitlement page says a sandboxed app needs "to connect to a server process running on … the same machine". The app reads and writes no files of its own.

### 14. The activity log

`os.Logger` with subsystem = the bundle identifier and the six categories of spec `activity-log`, every interpolation marked `privacy: .public` (unified logging redacts dynamic strings by default, which would print `<private>` in a release build). Messages are built by `ActivityLog` in `KabanCore` from enums, so the formats are unit-tested and titles cannot slip in: no entry type takes a title or board name. Every URL passes through one function, given the configured address (corrected at the second review, 2026-11-28; it used to keep scheme, host, port and path for every URL). It writes the scheme and host in lower case (the path of a URL on the configured server as it is; remaining assumption 33). For `http` and `https` it drops the user name, password, query string and fragment, where card text or secrets could travel; it keeps the path only when the URL is on the configured server (same scheme, host in any letter case and port, a missing port counting as the default, the same test as the navigation rule of decision 13), where paths hold only board keys and card ids; for any other site it writes `<scheme>://<host>` and the port if the URL names one, with an empty path, so not even `/`, since an outside link's path can carry page text such as a title (proposal, confirmed item 21). For any other scheme it writes only the scheme and a colon (`data:`, `mailto:`, `ftp:`), since the rest of such an address is content, not a place (remaining assumption 26). Spec `activity-log`, "Addresses on the server keep their path", "Other sites' addresses without their path" and "Other schemes as the scheme only". `badge` entries are written by `DockTile` at each count change while not `notConnected`, and on entering and leaving `notConnected`, so `dock-badge` and `activity-log` say the same thing. A recording sink replaces it in unit tests.

### 15. How the scenarios are checked

The verifier keeps the checks in a separate repo, as for the server. They drive the built app from outside:

- **A stand-in server**, written by the verifier, that answers the three endpoints and `/` like Kaban, can be told to delay, hold, refuse, close the stream, send arbitrary SSE text, change cards without events and serve test pages, and records every request with its time and headers. A real Kaban server serves the scenarios that need no fault.
- **Xcode UI tests in the checks repo's own Xcode project**, which launch the installed app by its bundle identifier: `XCUIApplication(bundleIdentifier:)` (Xcode 16.3 and later) launches "the default app build … as determined by Launch Services" when the app is not built by the test scheme. Launch arguments carry the one-launch overrides (spec `app-settings`), which `UserDefaults`' argument domain reads ahead of the app's saved settings ("temporary overrides … discarded after the app quits", Apple's `UserDefaults` page).
- **The unified log**, read with `log stream` or `log show` filtered on the subsystem.
- **Accessible names** come first: every control the specs name has its label as its accessible name, whichever attribute carries it (for the menu bar item the title, with an empty description, is announced correctly, 2026-11-28). `Show in menu bar`, `Show banners for questions` and `Open at Login` are checkboxes (SwiftUI `Toggle` with the checkbox style) whose accessible name is their title (proposal, confirmed item 22, reverting an unapproved "checkbox or switch" wording).
- **Accessibility identifiers** the app sets so checks do not depend on wording: `board.window`, `board.webView`, `board.explanation`, `board.explanation.case`, `board.waitingList`, `board.tryAgain`, `board.openSettings`, `settings.serverAddress`, `settings.serverAddress.error`, `settings.showMenuBarItem`, `settings.showBanners`, `settings.permission`, `settings.status`, `menubar.item`. Added after the verifier's questions (2026-11-28): `settings.openAtLogin` (the checkbox), `settings.openAtLogin.message` (the approval or refusal text under it), `settings.openLoginItems` (`Open Login Items Settings`), `settings.badge` (the Dock badge line), `settings.badgeHint` (`Turn on Show in menu bar …`) and `settings.openSystemSettings` (`Open System Settings`); `settings.permission` stays the banner line.

Of the 175 scenarios before the second review, 105 are automated entirely; 42 are automated in part (through the activity log or the settings window, or only where the owner's standing answer allows it) while the rest needs a person or a screenshot (the Dock tile's badge and icon version, a banner's text, Notification Centre, the default browser opening, Kaban's entry in Login Items & Extensions); 26 need a person (permission prompts and refusals, the badge setting in System Settings, clicking a banner or the Dock icon, sleep and wake, ending the web content process, the Dock icon after quitting, removing or revoking the login item, logging out and in, and the failures a check cannot cause). The badge setting itself is observable automatically through the app's own `permission … badge=…` entries; whether the Dock draws the badge is not, unless task 1.5 shows that the Dock's accessibility tree exposes it. The second review added 19 scenarios, 194 in all: 16 automated entirely (server errors, port 80, timers in the background, logged addresses, login-item entries), 1 in part ("Question pending at the switch", whose Notification Centre part is manual) and 2 that need a person (removing Kaban in System Settings with the settings window open, and switching it off after that). Its follow-up on the connecting explanation and letter case added 5 more, all automated, 199 in all.

The verifier counts scenario by scenario instead (`mac_checks/COVERAGE.md` in the checks repo): a scenario is automated when its own THEN names nothing a check cannot read, and a scenario under a manual requirement whose GIVEN is the owner's standing answer runs in every normal run. That count is the reference for what the checks actually do; this one, by requirement, is a coarser bound on the work left to a person. They differ by design, not by error (2026-11-28, item M4.7 of the verifier's questions).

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

### 20. One running instance

`NSRunningApplication.runningApplications(withBundleIdentifier:)` returns the running applications with a bundle identifier (Apple's page). In `applicationWillFinishLaunching`, before the supervisor starts or any request is sent, the app looks for another entry with its own bundle identifier and a different process identifier; if there is one, it activates that one and terminates itself (spec `server-connection`, "One running instance"). Launch Services already reuses a running app for an ordinary `open` or Dock click; this covers `open -n`, a second copy at another path, and starting the executable directly. Observed on the owner's Mac in the first real run of the checks (2026-11-28): starting a second copy with `open -n` behaves as specified, since the second copy brings the first to the front and quits. Xcode's UI test runner then tracks the newest process of the bundle identifier and loses the first; that is the checks' concern (they end every copy before each check), not the app's. Rejected: `LSMultipleInstancesProhibited`, which Apple describes in terms of multiple user sessions, not a second launch in the same one.

### 21. Settings never write a value equal to the current one

The first build spun at full CPU for about 90 seconds when settings changed: a setter wrote its value to `UserDefaults`, the defaults change notification updated the observable settings, and the view wrote the same value back, round after round. The rule, for every setting and every observable property derived from one: no setter writes a value equal to the current one, and observers of the observable settings are told of a change only when the value changed. There is no defaults observer (corrected at the second review, 2026-11-28: this decision used to name one): the app reads its kept settings once at launch, and nothing observes `UserDefaults` afterwards, so a write can only come from a setter. A unit test sets each setting to its current value and checks that no write and no change notification follows, and task 7.10 checks the app's CPU use while toggling settings.

## Risks / Trade-offs

- [The stream dies without closing and the app shows a stale count] → rare on loopback (a dead server process closes its sockets); the five-minute re-read and the wake rule bound it.
- [Every full read transfers every card on every board, including all of Archive] → acceptable for one owner's boards (hundreds of cards, tens of kilobytes per board); it happens on connect, after new boards, and every five minutes. A server-side lane filter per board could cut it to the three waiting lanes, at the cost of losing revisions for leaving cards; revisit if boards grow large.
- [Notifications, or the badge, behave differently for an ad-hoc signed app] → task 1.4 checks both before anything depends on them.
- [The owner refuses notifications or turns off the badge, and loses the Dock count] → there is no way round it on this system (decision 10); the Dock icon still shows the connection, the status line and the optional menu bar item show the count, and settings say so.
- [ATS refuses plain `http` to `127.0.0.1`] → explicit exceptions in `Info.plist`, checked by task 1.3.
- [The hand-written project file is rejected by Xcode] → task 1.2 proves it first; fallback is creating the project once in Xcode (a person), or XcodeGen.
- [UI tests cannot reach the Dock, the menu bar item or Notification Centre] → the activity log and the in-app status line observe the same facts; only the on-screen confirmation is left to a person, as already marked.
- [Banners repeat when a card bounces in and out of Needs input] → each entry is a new question by the owner's rule; the one-second batch and the summary cap a burst.
- [A banner's title waits for a board re-read] → a title read is one small request; the banner is posted without a title after 10 seconds at worst.
- [The running app's swapped icon looks different from the system-rendered icon (size, corner shape, glass effect), or the system applies the owner's icon style to it] → task 1.7 proves it first; if it does, the images are adjusted to the system's icon grid, or the fallback asset catalog is used for both.
- [When the app is not running the Dock shows the white icon although nothing is connected] → stated as a remaining assumption; a Dock tile plug-in could change it later.
- [A full read that swaps the whole state drops a card the server briefly failed to list] → a swap happens only after every request of the read succeeded; a failed read changes nothing.
- [macOS refuses `Open at Login` for an ad-hoc signed copy, or does not mark a login launch] → task 8.1 finds out first; the setting is then disabled with an explanation, or every launch opens the window. No hand-written launch agent.
- [The owner's separate notification centre for agents also notifies about the same question] → not designed around (proposal, remaining assumption 13); banners can be switched off here.
- [The server's port is taken by something that is not Kaban] → reported as "not a Kaban server", and nothing is loaded in the window.

## Migration Plan

None: the repo is new and the app keeps no data besides its settings and the web view's storage. Removing it means deleting `~/Applications/Kaban.app` and its preferences (`defaults delete xyz.databeets.kaban`). The server is not touched.

## Open Questions

- Whether a server-side keep-alive interval should become part of the server's contract, so the app could detect a silent stream sooner than the five-minute re-read. Deferrable: it would only shorten a timer.
