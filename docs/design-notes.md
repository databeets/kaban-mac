# Design notes

Why the app is built the way it is. The app was planned and built in two steps, each written up as a design with numbered decisions:

- **Part 1, the first change** (`add-waiting-badge-and-board-window`, 2026-11-28): the app itself. It counted three lane names from the board list, every board's card list and `card.moved` events. Decisions 1 to 21.
- **Part 2, the second change** (`use-overview-for-waiting`, 2026-11-28): waiting comes from the server's overview, and the app no longer reads event data. Decisions 1 to 12. It replaced Part 1's reading code and kept everything else.

Both plans were kept in an `openspec/` folder, which has since been removed (see [Retired specs](#retired-specs)). This file keeps the reasons that lived only there. What the app does today, the platform facts observed while building it and where the build departs from the design are in [`README.md`](../README.md), in "Using the app", "Platform notes" and "Deviations from the design"; they are not repeated here.

## Which part a code comment means

Code comments cite "design decision N" without saying which part. The rule:

- Decisions **1, 3, 4, 5, 7 and 8** mean **Part 2**. `ConnectionSupervisor.swift` says so itself: "decisions 4 and 9 of the first change, 3, 4 and 7 of this one", where "this one" is Part 2.
- Decisions **9 to 21** mean **Part 1**, with one exception: `BurstTests.swift`, "design decision 10, task 4.4", is Part 2's decision 10 (the tests to write; task 4.4 is Part 2's burst test).
- Decision and task numbers in `README.md` and `docs/manual-steps.md` are Part 1's unless the text names the second change.

Every citation in `App/`, `KabanCore/Sources`, `KabanCore/Tests` and `scripts/`:

| Comment cites | Means | Where |
| --- | --- | --- |
| decision 1 | Part 2, 1 | `Overview.swift` (twice), `KabanClient.swift`, `Models.swift` |
| decision 3 | Part 2, 3 | `ReadScheduler.swift`, `ConnectionSupervisor.swift` |
| decision 4 | Part 2, 4 and Part 1, 4 | `ConnectionSupervisor.swift` (names both) |
| decision 5 | Part 2, 5 | `WaitingStore.swift` |
| decision 7 | Part 2, 7 | `EventStream.swift`, `SSEParser.swift`, `ConnectionSupervisor.swift` |
| decision 8 | Part 2, 8 | `Presentation.swift`, `OverviewSupervisorTests.swift` |
| decision 9 | Part 1, 9 | `SupervisorTests.swift` (`NoStuckConnectingTests`), `ConnectionSupervisor.swift` |
| decision 10 | Part 1, 10 | `App/DockTile.swift` |
| decision 10 | Part 2, 10 | `BurstTests.swift` |
| decision 11 | Part 1, 11 | `NotificationService.swift` |
| decision 12 | Part 1, 12 | `App/LoginItem.swift`, `KabanCore/.../LoginItem.swift` |
| decision 13 | Part 1, 13 | `App/WebViewHost.swift`, `App/BoardWindow.swift`, `scripts/test.sh` |
| decision 14 | Part 1, 14 | `App/OSLogSink.swift` |
| decision 18 | Part 1, 18 | `scripts/test.sh` |
| decision 20 | Part 1, 20 | `App/AppDelegate.swift` |
| decision 21 | Part 1, 21 | `App/AppSettings.swift`, `SettingsValues.swift` |

## Part 1: the first change

1. **What the app relies on from the server.** Superseded by Part 2, decision 1: the board list, card lists and `card.moved` data are no longer read. Two rules carried over: unknown keys are ignored, and a missing or mistyped required key makes an answer "not Kaban"; the app's own requests carry no `Origin` and no body, so the server's Origin and content-type checks never apply to them.
2. **SwiftUI for scenes and views, AppKit where SwiftUI has no say.** A `Settings` scene and a `MenuBarExtra(isInserted:)` scene, whose binding is exactly a menu bar item switched by a setting; AppKit through an `NSApplicationDelegateAdaptor` for the Dock badge, Dock icon clicks, staying alive with no window, waking from sleep, opening other sites and the web view. The board window became an AppKit window (README, "Deviations").
3. **Minimum macOS 26.** One release behind the build Mac, so the app could later be shared with someone a year behind, and the first release that renders Icon Composer icons natively. 27 gained nothing and excluded a year of machines; 14 or 15 meant more to test for nobody.
4. **Repo layout.** An Xcode project for the app target (`App/`, `Resources/`) and a local Swift package, `KabanCore`, that imports Foundation only: no SwiftUI, AppKit, WebKit or UserNotifications. The core makes the decisions and the app carries them out, which is what makes the counting, banner and reconnect rules testable without a window. Part 2, decision 9, lists the files as they are now.
5. **A hand-written project file.** `xcodebuild` cannot create a project. Since Xcode 16 a target can build a whole synchronized folder, so the project records the folder, not each file, and stays small; it was written once and is edited only for build settings. Rejected: XcodeGen or Tuist (a third-party tool to install and keep current for a file written once); creating the project in the Xcode window (needs a person; it was the fallback). A Swift package alone cannot make a signed `.app` with an `Info.plist`, entitlements and a compiled icon without hand-rolled bundling.
6. **Building and testing from the command line.** The commands in README, "Building". Settings: Swift 6 with complete concurrency checking, `MACOSX_DEPLOYMENT_TARGET = 26.0`, `PRODUCT_NAME = Kaban`, bundle identifier `xyz.databeets.kaban`, ad-hoc signing with no team (decision 16), hardened runtime and App Sandbox on. `scripts/install.sh` copies the app to `~/Applications/Kaban.app`, one stable place, so Launch Services, the Dock and Notification Centre always see the same app.
7. **The waiting set and banner decisions.** Superseded by Part 2, decisions 3, 5 and 6: per-card records, merging by revision, staging events during reads and the title wait are gone. Still true from it: banner decisions are values the app carries out; posts are held for one second from the first, and more than three become one summary (`BannerBatcher`); withdrawals are never held; with banners off a post becomes `skipped … off`, without permission `skipped … not-allowed`.
8. **The event stream client.** Still true: the stream is a `URLSessionDataTask` whose delegate hands each block to a hand-written `SSEParser`, because the async `lines` sequence does not document how it treats the blank lines that dispatch a message. At most 1,048,576 bytes per line (the server's own request-body limit) and at most 8 MiB waiting to be read; past either, the stream counts as lost and the app reconnects. The stream's idle timer is one day, with a 10-second deadline for its response headers; other requests have a 10-second deadline on the whole request. Both sessions are ephemeral (no cache, no cookies, no proxy). Redirects are refused and count as not Kaban; a 5xx counts as unreachable, so a server that restarts or fails for a moment does not flip the app to "not a Kaban server" and drop the badge. Superseded: decoding `card.moved` (Part 2, decision 7) and the five-minute re-read, now 60 seconds (Part 2, decision 3).
9. **The connection supervisor.** Still true: one actor; states `connecting`, `connected` and `notConnected(reason)`; retries after 1, 2, 4, 8 and then every 10 seconds, each delay counted from the end of the failed attempt, not its start, so a slow failure does not shorten the next wait. **No stuck `connecting`**: `connecting` is entered only at launch, on an address change and on a loss while connected, always with its 10-second timer running; an attempt made while not connected ends in `connected` or in `notConnected` with its own reason, never in `connecting` (`NoStuckConnectingTests` drives every failure point from each state). `Try again`, waking and an address change cancel the wait and any attempt in flight. App Nap is off while the app runs, so the half-second retry tolerance holds in the background (README, "Deviations"). Superseded by Part 2, decisions 3 and 4: the attempt's reads of the board list and every board's cards, the `Job` queue, and the five-minute re-read.
10. **The Dock badge and the Dock icon.** The badge is `NSDockTile.badgeLabel`, which the Dock draws only while Kaban's notification badge setting is on; the original design said it needed no permission, which was wrong (README, "Platform notes"). So the app asks for the badge option with alerts and sound, and settings say when the badge is off and suggest the menu bar item; the owner chose that hint over the app turning the menu bar item on by itself. `setBadgeCount(_:)` is not used: under the same setting it adds nothing. The connection is shown by `applicationIconImage`: the white tile while connected, the black tile once not connected for 10 seconds, set at launch and never reset to `nil`, since the bundle icon could be drawn in the person's icon style instead of as the white tile. Rejected: a custom `NSDockTile.contentView` (more code to draw what an image already is, and custom tile views are documented to lose the badge in some cases); a Dock tile plug-in (it would show the black tile while the app is not running, at the cost of a second bundle nobody asked for).
11. **Banners through `UNUserNotificationCenter`.** The delegate is set in `applicationWillFinishLaunching`, as needed for clicks that launch the app. Permission for alerts, sound and badge is asked after a successful connection, whether or not banners are on, when the system never asked or an earlier request left the badge out; no provisional authorization. `posted` is logged only once the system accepted the post, `post-failed …` otherwise. Identifiers are `needs-input.<board>.<card>`, so a repost replaces and a withdrawal removes exactly that card's banner; the summary is `needs-input.summary`. After the first answer at launch, leftover banners of an earlier run are swept (Part 2, decision 5). On an address change every banner goes, and nothing of the old server is posted afterwards, including a post the system accepts only after the change, which is withdrawn at once. Foreground banners show (`[.banner, .list, .sound]`). A click opens the card's page (see [Corrections](#corrections-to-the-retired-design-text)). `x-apple.systempreferences:com.apple.Notifications-Settings.extension`, used by `Open System Settings`, is not documented by Apple.
12. **Open at Login.** See [Signing, distribution and Open at Login](#signing-distribution-and-open-at-login).
13. **The board window: `WKWebView` behind a native check.** Before showing a page the app sends `GET /` and loads the web view only on 200 with `text/html`; otherwise a native explanation with the waiting cards. Once shown, a page stays, since the web app reports its own connection state. Which explanation comes from the latest page check, not from the connection state; `connecting` is only what the window shows from opening until the first check answers. The navigation rule allows only the server's origin (scheme, host in any letter case and port, a missing port counting as the default; WebKit writes port 80 without it). Another site is handed to the default browser only for a link the person clicked; script navigation and `window.open` to another site are blocked and logged, and there is never a second window. A `WKContentRuleList` built from the configured address blocks every load and then exempts the server's origin, so no image, script, style, font, frame or fetch reaches another origin even from a page without a content security policy. The data store is the default, persistent one. App Transport Security keeps only exception domains for `127.0.0.1` and `localhost`: plain `http` to loopback works without any key, and `NSAllowsLocalNetworking` would allow far more than loopback. The sandbox has only `com.apple.security.network.client`. Rejected: SwiftUI's `WebView` and `WebPage`, whose interface lacks, or makes less direct, new-window requests, the content process ending and attaching a content rule list, all three of which this window needs.
14. **The activity log.** `os.Logger` with the bundle identifier as subsystem and six categories, every field `privacy: .public` (the unified log would otherwise print `<private>` in a release build). Entries are built in `KabanCore` from enums, so formats are unit-tested and no entry type takes a title, board name or lane name. Every URL goes through one function: scheme and host in lower case; on the configured server the path is kept (it holds only board keys and card ids); another `http` or `https` site is written as scheme, host and port with no path, since an outside path can carry page text; any other scheme is written as the scheme alone; user, password, query and fragment never.
15. **How the scenarios are checked.** Acceptance checks are kept in a separate repo by a separate verifier, driving the installed app from outside: a scriptable stand-in server that records every request, Xcode UI tests launching the app by bundle identifier with one-launch overrides as launch arguments, and the unified log. Controls are found by accessible name first and by accessibility identifier second: `board.window`, `board.webView`, `board.explanation`, `board.explanation.case`, `board.waitingList`, `board.tryAgain`, `board.openSettings`, `settings.serverAddress`, `settings.serverAddress.error`, `settings.showMenuBarItem`, `settings.showBanners`, `settings.permission`, `settings.status`, `menubar.item`, `settings.openAtLogin`, `settings.openAtLogin.message`, `settings.openLoginItems`, `settings.badge`, `settings.badgeHint` and `settings.openSystemSettings`. The three settings toggles are checkboxes whose accessible name is their title.
16. **Signing: to run locally only.** See [Signing, distribution and Open at Login](#signing-distribution-and-open-at-login).
17. **The app icon: the white tile in every appearance.** The two tiles mean connected and not connected (decision 10), so the bundle icon must not switch between them by itself. Leaving out a Dark variant does not help: macOS generates its own. So the icon is one Icon Composer file with a white background for both Default and Dark; Clear and Tinted are left to the system. Icon Composer files are not documented, so the file is made in Icon Composer by a person, not by hand (`docs/manual-steps.md`, task 5.2). The menu bar mark is `mono.svg` as a template image.
18. **Quality gate.** `scripts/test.sh`: `swift format lint --strict`, the package built with warnings as errors, its tests, a Release app build with warnings as errors, and a check that the built app has only the two ATS exception domains and exactly the sandbox and network-client entitlements. Rejected: SwiftLint (third-party; strict concurrency, warnings as errors and `swift format` are enough).
19. **Every requirement has a scenario and says how it is checked.** Superseded: a rule for writing the OpenSpec specs, retired with them.
20. **One running instance.** In `applicationWillFinishLaunching`, before anything starts or any request is sent, the app looks for another running app with its bundle identifier; if there is one it activates it and quits. Launch Services already reuses a running app for an ordinary open; this covers `open -n`, a second copy elsewhere and starting the executable directly. Rejected: `LSMultipleInstancesProhibited`, which Apple describes in terms of user sessions.
21. **Settings never write a value equal to the current one.** The first build spun at full CPU when the menu bar item's binding wrote its value back round after round (README, "The settings update loop of the first build"). No setter writes an equal value, observers hear of a change only when there is one, and nothing observes `UserDefaults`: kept settings are read once at launch.

## Part 2: the second change

Why: since the server gained per-board workflows, a card waits on the owner while it is in a lane of kind `gate`, so three lane names were wrong for any board with its own workflow. The server's overview group `waiting-on-me` is exactly that set. It also fixed a defect: every event rebuilt and sorted the whole waiting set, so 2,000 events against 3,000 cards took about 18 seconds to settle. Working per read instead of per event bounds the work by the number of reads.

1. **The contract boundary.** See [The overview contract](#the-overview-contract).
2. **What went away.** The board-list and card-list reads, the move-event model, per-card records, merging by revision, staging events during reads, the `Job` queue, the title wait, the five-minute re-read and the three-lane waiting set (`Lane.needsInput` stays, for the ask rule). The title wait went because every entry carries its card's title, so a banner never waits for one.
3. **When to read: `ReadScheduler`.** A pure value with no clock or network, driven by the supervisor. An event calls for a read when it has its own id and that id sorts after the last applied answer's `last_event`, or `last_event` is `null`. At most one overview request is open and at most one waits. An event during an open request only records the newest id; when the answer arrives, one more read follows only if that id sorts after the answer's `last_event`. A read also follows every reconnect, and 60 seconds after the last answered read of any kind; a 60-second read that falls due while a request is open is dropped, because that request's answer restarts the timer. Rejected: keeping the `Job` queue with deduplication (deciding whether an event needs one more read takes the answer's `last_event`, which a queued entry made earlier does not have); debouncing events by time (it adds latency to every single move and still needs the one-at-a-time rule for slow answers).
4. **The supervisor's attempt.** Open the stream (headers within 10 seconds), read the overview alone, and be connected once it succeeded with the stream still open. Then a stream task (per message: note bytes, note pings, hand own ids to the scheduler), a reader task (one read at a time, woken by a one-element signal), a 60-second timer task and a silence task. The stream's end is handled before an answer that is ready at the same time. A snapshot is published after each applied answer and each state change, never per event: that and the scheduler are the burst fix.
5. **The waiting set: `WaitingStore`.** Holds the answer's `count`, its entries in order (at most 500), whether the answer is complete, and the asks held, keyed by card with their `lane_revision`. The waiting cards are computed once per answer: those that ask first, then the rest, each in the answer's order. An entry asks when its lane is `needs-input` or it has an open question. The first answer after a launch or an address change sets the asks and posts nothing; after a launch, the leftover-banner sweep runs on it, withdrawing every leftover summary and every leftover card banner whose card the answer lists without asking or, when complete, does not list; any other leftover is held as an ask, matching any `lane_revision` once. Later answers post for an ask not held (withdrawing first if the card was held under a lower `lane_revision`), withdraw an ask that ended, and withdraw for an unlisted card only when the answer is complete. After an outage the same comparison runs against the asks held at the loss. Posts from one answer reach the batcher together, so more than three make one summary. See also [Why asks are keyed by `lane_revision`](#why-asks-are-keyed-by-lane_revision).
6. **Board names come from the entry.** Each entry's `board_name` names its board, so the app keeps no board list and a full read is the overview request alone. Rejected: keeping the board list for names, which was the only request outside the overview.
7. **The stream reader.** `SSEParser` reports whether a message had its own non-empty `id` line (`hasOwnID`); the standard's last-event-id buffer is still kept, unused, so the framing stays standard. `EventStream` hands on only `{ownID, isPing}` per message and calls back for every chunk. Silence: once a stream has carried a `stream.ping`, 15 seconds without any byte is a lost connection, checked once a second, so the loss is seen 15 to 16 seconds after the last byte. Any byte counts. Rejected: judging silence before the first ping (it would reconnect every 15 seconds against a server that sends none); a 15-second timer reset on every chunk (a timer per chunk in a burst).
8. **What the app target changed.** A menu entry is one line, `<id>  <title> — <board name> · <lane name>`, because a menu item's second line is not read by assistive software; the window's list shows `<board name> · <lane name>` as a second text inside one accessibility element. `and N more` is counted from the answer's `count`, so a cut answer reads right. A server too old for the overview gets its own reason, and the board window treats it like unreachable, following its own page check.
9. **Where things sit.** `Overview.swift` (decoding, event id order), `ReadScheduler.swift`, `WaitingStore.swift`, `ConnectionSupervisor.swift`, `KabanClient.swift`, `SSEParser.swift`, `EventStream.swift`; `KabanCore` still imports Foundation only, and there is no third-party dependency.
10. **Tests.** Swift Testing over a fake transport and a fake clock: overview decoding, the scheduler as call sequences, the store's post and withdraw decisions, the supervisor, a burst test (2,000 events against a fake server holding 3,000 cards, 500 listed, answering in 0.2 s: at most 10 overview requests, never two open, under 2 seconds of wall time) and a loopback integration test that serves the overview and pings.
11. **Quality gates.** Unchanged from Part 1, decision 18.
12. **Deliberately simple.** See [Non-goals and rejected alternatives](#non-goals-and-rejected-alternatives).

## The overview contract

The app's own requests are three, all `GET`, with no `Origin`, no `Authorization` and no body:

| Request | When | What the app reads |
| --- | --- | --- |
| `/api/v1/events/stream` | first, on every attempt | status 200 and `text/event-stream`; per message only whether it has its own non-empty `id` line, that id, and whether its type is `stream.ping`; that bytes arrive |
| `/api/v1/overview?group=waiting-on-me&limit=500` | after the stream's headers, then as decision 3 says | `last_event` (string or `null`); the one group `waiting-on-me`: its `count`, and per entry `card.id`, `card.board`, `card.title`, `card.lane`, `card.lane_revision`, `card.open_questions` (optional), `board_name`, `lane_name` |
| `/` | the board window's page check | status 200 and `text/html` |

The query string is fixed, in that order. Everything else is ignored, including `at`, the other groups, `reasons`, `lane_entered`, other card keys and any key added later. `open_questions` absent or `null` means none, because only banners depend on it and a server without comments should still count; every other key is required, and a missing one, a mistyped one, a negative or non-integer `count`, or a second `waiting-on-me` group makes the answer "not a Kaban server". `count` is not checked against the number of entries: above it is a cut answer, below it is still believed as the count.

A 404 to the overview, after the stream opened as Kaban's, means a server too old for the app: not connected with reason `too-old`, at once, and retries continue so an updated server is picked up. There is no fallback to card lists. Other statuses keep their meaning: 5xx unreachable, 421 and 403 refused, 3xx and other 4xx not Kaban.

**The app does not read event data.** Of a stream message it reads only whether it has its own `id` (an `id` line left over from an earlier message does not count, so a ping never does) and whether its type is `stream.ping`. The type and data of every other message are never read, because the overview's rule is "any event after `last_event`", and reading data per kind would bring back per-event work. Event ids are compared by their Unicode scalars (`unicodeScalars.lexicographicallyPrecedes`), not with `String.<`, whose grapheme ordering is not specified as code point order; for the server's ids (digits and a hyphen) both agree, and the explicit form says what is meant.

## Why asks are keyed by `lane_revision`

An ask is a card plus the `lane_revision` it asks at. `lane_revision` changes with every lane change, so a card that leaves its asking state and comes back between two reads is a new ask: its old banner is withdrawn and a new one posted. Rejected:

- **`lane_entered`**: whole seconds, so a card moved out and back within one second would look unchanged.
- **The card's `revision`**: any edit raises it, so a title change would post a second banner.
- **The id of the newest open question**: a card in Needs input that gains its first question would get a second banner for the same wait.

Leftover banners of an earlier run are matched by card alone, since they do not carry a `lane_revision`, and posting again for the same card would repeat what the owner already sees.

## Known limits

Left as they are on purpose:

- **More than 500 cards waiting.** The server lists at most 500 entries, those waiting longest. The count stays exact and no banner is withdrawn because of a cut answer, but a new ask beyond the 500 gets no banner, and the menu and window show the oldest. A card already asking at launch but beyond a cut first answer gets a banner when a later answer lists it, since the app cannot tell it from a new question. 500 waiting is far beyond what the app is for.
- **A workflow whose question lane is not named `needs-input`.** Its cards get banners only through open questions, because the overview entry does not say which lane a workflow sends a question to, and reading workflows is out of scope.

## Non-goals and rejected alternatives

Not built, on purpose: native board views, card editing or moving (the web app does that); per-kind handling of events, parsing event data, or skipping a read for an event kind that "cannot change" the group; reading workflows, lane kinds, lane order, card lists, runs, comments or the overview's other groups; paging past 500 entries; any board-list read; a debounce timer, an adaptive interval, or backoff on reads beyond the connection's retry schedule; a separate board-window explanation for a too-old server; settings for the interval, the limit or the silence time; a cache of the overview between launches; anything beyond the loopback server; third-party dependencies.

| Rejected | Reason |
| --- | --- |
| Pure AppKit (`NSStatusItem`, window controllers, a hand-built settings window) | More code for the same result (Part 1, 2) |
| SwiftUI `WebView` and `WebPage` | No direct way to handle new-window requests, the content process ending or a content rule list (Part 1, 13) |
| XcodeGen or Tuist | A third-party tool to keep current for a project file written once (Part 1, 5) |
| SwiftLint | Third-party; the compiler's checks and `swift format` are enough (Part 1, 18) |
| `EventSource` in a hidden web view | A second web stack to supervise (Part 1, 8) |
| Polling instead of the stream | More load, and up to a polling interval of delay (Part 1, 8) |
| A Dock tile plug-in | A second bundle, only to show the black tile while the app is not running (Part 1, 10) |
| A custom `NSDockTile.contentView` | More code to draw what an image already is (Part 1, 10) |
| Debouncing events | Latency on every move, and the one-read-at-a-time rule is still needed (Part 2, 3) |
| `NSAppSleepDisabled` in `Info.plist`, or a tolerance wide enough for App Nap | Undocumented key; the retry tolerance would grow to seconds (Part 1, 9) |
| `LSMultipleInstancesProhibited` | Described for user sessions, not a second launch (Part 1, 20) |

## Signing, distribution and Open at Login

**Signing.** Bundle identifier `xyz.databeets.kaban`. With no signing identity, the project signs ad hoc (`CODE_SIGN_IDENTITY = -`, "Sign to Run Locally", no team), with the hardened runtime on from the start. Ad-hoc signatures are not accepted for distribution, so the app runs only on the Mac that built it, and the signature changes with every build.

**Sharing the app later** needs (Part 1, decision 16): an Apple Developer Program membership and a Developer ID Application certificate; the hardened runtime (already on); a secure timestamp; no `get-task-allow` entitlement in the release build; notarization with `notarytool` and stapling with `stapler`; a bundle identifier on a domain the owner controls; and a decision on updates.

**Open at Login** uses `SMAppService.mainApp` (`register()`, `unregister()`, `status`) and Apple's own label. It is off on a fresh install; only the person's click registers the app, and only when the status read just before the click differs from what is asked for. The status is read each time the settings window appears, each time Kaban becomes active with it open (with the window left open, removing Kaban in System Settings had left the checkbox on), before a click and after each call. Turning it off when it is already unregistered counts as done. The app never installs a launch agent of its own: no property list in `~/Library/LaunchAgents`, no deprecated `SMLoginItemSetEnabled`, no scripting of login items. If macOS refuses registration for the signature (`kSMErrorInvalidSignature`), the checkbox is disabled with `Open at Login needs a copy of Kaban signed for distribution.`; there is no workaround. On the build Mac an ad-hoc build was accepted (README, "Platform notes").

A login launch is told apart by `keyAELaunchedAsLogInItem` in the open-application event (read from a handler, README, "Deviations"). A login launch connects and shows the Dock icon and count but opens no window. A launch whose kind cannot be told counts as the person's. Rejected: guessing from the time since login or the parent process (undocumented and fragile).

## Decisions confirmed at review

From the first change's review, as they hold for the built app:

1. A normal Dock app, not menu-bar-only; closing the board window keeps it running, ⌘Q quits.
2. The board window opens at launch (not at a login launch).
3. The menu bar item is off by default.
4. Banners are on by default, use the default sound, and also show while Kaban is in front.
5. A card already asking at launch, or after an address change, gets no banner; one that began asking while the app was disconnected gets one after the reconnect.
6. More than three new asks at once make one summary banner.
7. A card's banner is removed when it stops asking, and a new one is posted if it asks again.
8. `Open at Login` exists, off by default, worded as macOS words it.
9. Minimum macOS 26; bundle identifier `xyz.databeets.kaban`.
10. The Dock icon shows the connection: white tile with the badge while connected, black tile without it once not connected for more than 10 seconds.
11. Only links the person clicks open in the default browser; script navigation and new windows to another site are blocked and logged.
12. Logged web addresses have no query or fragment, and keep their path only on the configured server.
13. Something that answers but not as Kaban is reported as "not a Kaban server"; a 5xx answer counts as unreachable instead.
14. While not connected, the menu and the window's list keep the last known cards under `Last known: N waiting (not connected)`; the Dock badge stays removed.
15. Without the Dock badge, settings suggest the menu bar item; the app does not turn it on by itself.
16. The three settings toggles are checkboxes whose accessible name is their title.
17. The board window shows the cannot-reach explanation as soon as a page check fails; `connecting` is only the moment before the first check answers.

The second change was reviewed by the owner once, at the end. Its settled points include, besides the decisions above: a periodic read never waits behind an open one; a server replaced by an older one is a loss like any other; the leftover-banner sweep runs on the first answer after a launch; and the stream's end is handled before an answer ready at the same time.

## Behaviour not covered by automated tests

These come from the retired specs and are checked only by hand (`docs/manual-steps.md`) or by the separate verifier:

- **Dock icon click with the window open.** It brings the window forward without reloading and sends no new page request (`BoardWindowModel.bringForwardOrOpen`); with the window closed it opens at `/`.
- **Page storage.** The web app's local storage persists across launches for the server's origin (the default `WKWebsiteDataStore`).
- **Banners switched back on.** Turning banners on posts nothing for asks that arrived while they were off: the store holds every ask whatever the setting, and the setting only turns posts into `skipped … off`.
- **Login launch of unknown kind.** A launch whose type cannot be told is treated as the person's: the window opens and `launched by-person` is logged.
- **No banner for an ask the first read lists,** with the cut-first-read exception under [Known limits](#known-limits).
- **Foreground banners.** Banners show while Kaban is the frontmost app.

## Corrections to the retired design text

Where the code has moved on from the text it was written from:

- **Default port 4180, not 4100.** `ServerAddress.standard` is `http://127.0.0.1:4180`. The old text's content-rule example `^http://127\.0\.0\.1:4100/` is built from whatever address is configured.
- **A banner click opens the card's page,** `/boards/<key>/cards/<id>`, not the board page. The summary opens `/`; a missing or invalid card id falls back to the board page, a missing board to `/`.
- **A `localhost` address and `127.0.0.1`.** With a `localhost` address, the board window also accepts `http://127.0.0.1` on the same port as the server's own origin (so the web app's token link stays in the window), and once a page has loaded from `127.0.0.1` the window keeps loading from there until the address changes. The content rules exempt both hosts, and the activity log keeps paths for both.
- **`board.window` does exist.** It is set on the board window in `App/BoardWindow.swift`, as identifier and accessibility identifier. The window also has `board.reload` and `board.rulesFailed`, which Part 1, decision 15, does not list.
- **The keep-alive question is settled.** Part 1 asked whether a server keep-alive should become contract; the server's `stream.ping` and the silence rule (Part 2, decision 7) answer it.

## Retired specs

The behaviour was specified in eight specs: `activity-log`, `app-settings`, `board-window`, `dock-badge`, `menu-bar-item`, `question-banners`, `server-connection` and `waiting-cards`. Code comments that cite "spec `x`", usually with a requirement or scenario name in quotes, mean these. The `openspec/` folder was removed after commit `9cdc6b5`, so `git show 9cdc6b5:openspec/specs/<name>/spec.md` shows one. The two changes' designs, proposals and task lists are under `openspec/changes/archive/` in the same commit.
