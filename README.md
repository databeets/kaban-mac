# Kaban for Mac

A macOS app for Kaban, the kanban board that is the system of record for a personal "AI factory". Cards move through seven lanes (Inbox, Propose, Approve, Implement, Verify, Needs input, Archive). The owner must act in three of them: Approve and Verify are his gates, and Needs input means an agent is waiting for his answer.

The app:

- shows, as one number on its Dock icon, how many cards across all boards are waiting for the owner (in Approve, Verify or Needs input);
- posts a notification banner when a card newly enters Needs input;
- optionally shows a small menu bar item with the count, the waiting cards and the connection state;
- opens the board itself, the Kaban web app, in a window.

Status: first change built (2026-11-27), apart from the steps that need a person (`docs/manual-steps.md`); see `openspec/changes/`.

## What it needs from the Kaban server

The Kaban server is a separate project. This app is only a client of its HTTP API, on the same machine:

- `GET /api/v1/boards`, `GET /api/v1/boards/<board>/cards` and the event stream `GET /api/v1/events/stream` (`card.moved` events), from the server's first slice. The badge, the banners and the menu bar item need nothing more.
- The web app served from `/` on the same address, from two later server changes. Until then the board window explains that the board is not served yet.

The server listens on `127.0.0.1`, port 4100 by default, and accepts only a `Host` of `127.0.0.1` or `localhost`. The app reads; it never writes to the server itself (the web app in its window does).

## Building

Needs Xcode 27.2 (its command-line tools are enough; the Xcode window is never needed). No signing identity is needed: the app is signed ad hoc, to run on the Mac that built it. From the repository root:

```
scripts/build.sh     # Release build: build/DerivedData/Build/Products/Release/Kaban.app
scripts/install.sh   # copies it to ~/Applications/Kaban.app (quit Kaban first)
scripts/test.sh      # the quality gate: format lint, package build and tests, app build, bundle checks
```

The core logic is a Swift package with its own tests, which also run on their own:

```
swift test --package-path KabanCore
xcodebuild -project KabanMac.xcodeproj -scheme KabanMac -derivedDataPath build/DerivedData -destination 'platform=macOS,arch=arm64' test
```

## Using the app

1. Start the Kaban server, as its own README describes. From the server repository's root, for example:

   ```
   KABAN_DATA_DIR=/absolute/path/to/data uv run --project server kaban
   ```

   It listens on `http://127.0.0.1:4100` unless `KABAN_PORT` says otherwise.
2. Build and install: `scripts/build.sh && scripts/install.sh`. Then open `~/Applications/Kaban.app` (from Finder, or `open ~/Applications/Kaban.app`). Keep it in the Dock if you like; the app is a normal Dock app.
3. The board window opens at launch. Closing it leaves the app running with its badge; click the Dock icon, or choose Window › Open Board, to show it again. Quit with ⌘Q.

What you see:

- **The badge** on the Dock icon is the number of cards, across every board, in Approve, Verify or Needs input. No badge means none, that the app has not read the server yet, or that Dock badges are off for Kaban: macOS draws the badge only while Kaban's notification badge setting (System Settings › Notifications › Kaban › Badge application icon) is on. Settings then say so, and, while the menu bar item is off, suggest turning it on to see the count. It follows moves within about two seconds. After every reconnect, and every five minutes while connected, the app reads every board again and then holds exactly what the server listed: a card or board the server no longer lists stops counting, and a server restarted on other data is believed even at lower revisions. Only a move received while that read was in flight is kept on top of it.
- **The Dock icon** is the white-tile logo while the app is connected. When the app has not been connected for more than ten seconds (the server is stopped or answers with a server error such as 503, or the address is not a Kaban server), it switches to the black-tile logo and the badge goes away; both come back when the connection returns. A server restart shorter than ten seconds changes neither. When the app is not running, the Dock shows the app's own icon, without a badge.
- **Banners**: a banner "Needs your answer" appears when a card newly enters Needs input while the app runs (or entered it while the app was disconnected), with the board's name and the card's id and title. Cards already there when the app starts get none, nor do Approve and Verify. More than three at once make one summary banner. A card's banner is removed when it leaves Needs input. Clicking a banner opens the board window at that card's board. After each successful connection the app asks once for alerts, sound and the Dock badge together, whether banners are switched on or off, because the Dock badge needs the permission; the banner switch only decides whether banners are posted. If you refuse, the menu bar item and the status line keep the count, but the Dock shows no badge.
- **The menu bar item** (off by default; Settings › Show in menu bar) shows the Kaban mark and the count, and a menu with up to ten waiting cards (Needs input first, then Approve, then Verify), the connection state with Try again while not connected, Open Board, Settings… and Quit Kaban.
- **The board window** shows the Kaban web app served by the server at `/`, or `/boards/<key>` when opened from a banner or a menu entry. Until the server serves the web app (its first slice answers 404 at `/`), the window says "The Kaban server at <address> doesn't serve the board yet.", lists the waiting cards and offers Try again and Open Settings. While the app is not connected, that list and the menu bar item's menu keep the last known cards under `Last known: N waiting (not connected)`; before the first successful read they show none. Once a page is shown it stays, even if the server stops; View › Reload (⌘R) checks again. Links to other sites that you click open in the default browser; a page's script cannot send anything there (such attempts are blocked and logged). The window loads nothing from anywhere but the server.
- **Open at Login** (Settings › Open at Login, off until you turn it on): Kaban opens when you log in to this Mac account. A launch at login connects and shows the Dock icon and the count, but opens no window; open Kaban from Applications or the Dock to see the board. The checkbox always shows what macOS reports, read again when the settings window opens, when you come back to Kaban with it open, and before acting on a click: if you remove Kaban in System Settings › General › Login Items & Extensions it reads off (and turning it off then simply succeeds), and if macOS needs your approval it says `Kaban needs your approval in Login Items & Extensions.` with an `Open Login Items Settings` button. If macOS refuses this build because it is signed only for local use, the checkbox is disabled with `Open at Login needs a copy of Kaban signed for distribution.`; there is no other way of starting at login.
- **Settings** (⌘,): the server address (`http://127.0.0.1:<port>` or `http://localhost:<port>`), Show in menu bar, Show banners for questions, whether banners are allowed (with a button to open the system's notification settings when they are not), and a status line such as `Connected to http://127.0.0.1:4100 · 3 waiting`.

One-launch overrides, which change nothing that is kept:

```
open ~/Applications/Kaban.app --args -serverAddress http://127.0.0.1:4999 -showMenuBarItem YES -showBanners NO
```

An override that is not a valid value is ignored and logged (`override-ignored <name>`).

The activity log, in the unified log, records the connection, the count, the badge and icon, banners and the board window's loads, with card ids and board keys but never titles or board names. A web address keeps its path only on the Kaban server itself; another site's is written as scheme, host and port, and an address that is not `http` or `https` as its scheme alone:

```
log stream --predicate 'subsystem == "xyz.databeets.kaban"'
```

To remove the app: quit it, delete `~/Applications/Kaban.app`, and delete its settings with `defaults delete ~/Library/Containers/xyz.databeets.kaban/Data/Library/Preferences/xyz.databeets.kaban.plist`.

## How work is done here

- Requirements live as OpenSpec changes in `openspec/`. A change is approved before any code is written.
- Acceptance checks are written from the scenarios, kept apart from the implementation, before it is built.

## Setup

- Install the OpenSpec CLI, for example with Homebrew: `brew install openspec`.
- Turn off its usage telemetry before first use: `openspec config set telemetry.enabled false`, or set `OPENSPEC_TELEMETRY=0` (and `DO_NOT_TRACK=1`) when running it.

## Platform notes

Observed on this project's build Mac (macOS 27.2.1, Xcode 27.2) while proving the design's assumptions. Steps that need a person are listed in `docs/manual-steps.md`.

- **Hand-written Xcode project (task 1.2).** Xcode 27.2 reads `KabanMac.xcodeproj` as written by hand, with the `App/` and `Resources/` folders as synchronized folders and `KabanCore` as a local package. `xcodebuild -list` shows the schemes `KabanMac` and `KabanCore`; a Release build succeeds and is signed ad hoc (`Signature=adhoc`, `flags=adhoc,runtime`, no team). The package is referenced as a folder in the project (a `PBXFileReference` of type `wrapper`), not as an `XCLocalSwiftPackageReference`: with the latter, `xcodebuild test` reports "There are no test bundles available to test" for the scheme's package tests; with the former, the shared scheme runs them. A Release build injects `com.apple.security.get-task-allow` unless `CODE_SIGN_INJECT_BASE_ENTITLEMENTS = NO`, which the project sets for Release.
- **App Transport Security (task 1.3).** From the sandboxed, ad-hoc signed app, a `URLSession` GET and a `WKWebView` load of `http://127.0.0.1:<port>/` and `http://localhost:<port>/` (a server bound to `127.0.0.1` only) both succeed with the `Info.plist` keys of design decision 13. They also succeed with no `NSAppTransportSecurity` dictionary at all, with only `NSAllowsLocalNetworking = YES`, and with only `NSAllowsArbitraryLoads = NO`: loopback over plain `http` is allowed by default. They all fail ("App Transport Security policy requires the use of a secure connection") when `NSAllowsLocalNetworking` is set to `NO` and no exception domain is given. After the review the app keeps only the two exception domains, `127.0.0.1` and `localhost`, and no `NSAllowsLocalNetworking` (task 7.11); the gate checks that nothing wider is set.
- **The Dock badge needs the notification badge setting (confirmed 2026-11-28, from real use).** The owner saw no Dock badge although the app logged `badge 1` to `badge 3` and the Dock's own log shows `SetProcessLabel` for Kaban within a millisecond of each, so the label reached the Dock. Kaban was registered with the notification system for alerts and sound only: the first build asked with options 6, which `usernoted` logged as `authorizations: [sound, alert]`, and the owner allowed that, so the badge option had never been requested. With the fixed build installed, the log showed `permission authorization=authorized alert=enabled sound=enabled badge=not-supported` at launch, then `permission-request alert+sound+badge granted` 70 milliseconds later with no prompt shown, then `badge=enabled`; the owner saw the red badge with the right count (3). So on macOS 27.2.1 the Dock draws `NSDockTile.badgeLabel` only while the app's notification badge setting is on, which corrects design decision 10's earlier "needs no notification permission". The app now asks for alerts, sound and badge after each successful connection when needed; logs the system's answer (`permission-request …`), each change of the settings including the badge (`permission authorization=… badge=…`), and every post the system refuses (`post-failed …`); and Settings say when Dock badges are off for Kaban, with `Open System Settings` once the system has asked. `scripts/probes/badge-probe/` (three small apps, one badge text per case) was prepared to prove this and was not needed; it is kept, unbuilt, for re-proving on a future macOS.
- **Notifications and permission (task 1.4).** Still to be observed by a person: answering the permission prompt on a fresh install, and refusing notifications in System Settings (`docs/manual-steps.md`). Banners go through `UNUserNotificationCenter`; without permission every banner is logged as `skipped <board>/<card> not-allowed`, the count stays in the menu bar item and the status line, and the Dock shows no badge (see the entry above).
- **UI tests through the Dock, the menu bar and Notification Centre (task 1.5).** Not yet observed: the terminal that builds the app has no Accessibility permission (`AXIsProcessTrusted()` is false), which a person grants. Until then, everything the Dock tile, the menu bar item and banners show is also in the activity log and the settings status line.
- **Dock icon switching and the app icon (task 1.7).** Not yet observed on screen; needs a person. The running app sets `applicationIconImage` to the white tile at launch and switches it to the black tile and back as the connection changes; the activity log shows `icon connected` and `icon not-connected` at the right moments (checked against a real server). An `AppIcon` set in an asset catalog cannot carry a Dark appearance for a macOS app icon: `actool` reports the Dark entries as "unassigned children" and drops them. So until `Resources/AppIcon.icon` is made in Icon Composer (task 5.2), the bundle icon is the white tile for the Default appearance and the system generates its own Dark variant.
- **Open at Login is accepted for the ad-hoc build (task 8.1, observed 2026-11-27).** The installed ad-hoc, sandboxed build of 2026-11-27 (installed at 23:42) logged `login-item not-found` at 23:47:43 and `login-item enabled` at 23:47:45, when the owner turned `Open at Login` on: macOS registered it, with no signature refusal (`kSMErrorInvalidSignature`).
  - **To fill in after the next `scripts/install.sh` (task 10.4, a person):** open Kaban's settings window and note whether `Open at Login` still reads on after the reinstall: **yes, it reads on** (seen by the owner on 2026-11-28; the log has `login-item enabled` when settings opened, and the notification permission, including the badge setting, also survived without a new request), the build date: 2026-11-28 01:32 local time, the third install since the item was registered, and where Kaban is listed in System Settings › General › Login Items & Extensions: _(not yet recorded)_.
- **Open at Login (task 8.1, in part).** A sandboxed, ad-hoc signed probe app (`scripts/probes/login-item-probe/`, bundle identifier `xyz.databeets.kaban.loginprobe`) reads `SMAppService.mainApp.status` without error. For a never-registered app it reports `notFound`, not `notRegistered`; the checkbox shows both as off. Registering was not tried: the agent's permission system refused a command that registers a login item, so registration, Login Items & Extensions and the log-out and log-in are steps for the owner (`docs/manual-steps.md`). The open-application event is not visible as `NSAppleEventManager.currentAppleEvent` in either `applicationWillFinishLaunching` or `applicationDidFinishLaunching`. It reaches a handler registered for `kAEOpenApplication` in `applicationWillFinishLaunching`, before launch finishes, and is what the app reads `keyAELaunchedAsLogInItem` ('lgit') from. Launched by `open` it carries no 'lgit'; whether it does at a real login is still to be seen. If it never does, the app treats every launch as the person's, as the spec's fallback says, with no code change.
- **Content rules (task 4.4).** WebKit compiles the content rule list only without alternation in its patterns (`^(data|blob):` fails with "Disjunctions are not supported yet"), so each exemption is its own rule. With the rules installed, a page loading an image, a script, a style sheet, a frame, a `fetch` and an `EventSource` from another port causes no request there.
- **New windows (task 4.4).** With `javaScriptCanOpenWindowsAutomatically` off, WebKit drops a script's `window.open` and a script-triggered click on a `target="_blank"` link before the app sees them. The app turns it on, so such requests reach its new-window rule: a same-origin address loads in the board window and the app still has one window. Since the review, another site's address is handed to the default browser only for a link the person clicked; a script's navigation or `window.open` to another site is blocked and logged. Observed with a throwaway build that printed every delegate call (task 7.7):
  - A script's `location.href = <other site>` reaches `decidePolicyFor` as `.other`, so it is blocked and logged.
  - A script's `element.click()` on a link reaches `decidePolicyFor` as `.linkActivated`, button 0, exactly like a person's click. So the app also requires the person's own mouse-up or key-down in the board window within the last 2 seconds (a local event monitor); without it the link is blocked.
  - A script's `window.open(<other site>)` reaches neither `decidePolicyFor` nor `createWebViewWith`: WebKit drops it and returns `null`, even with `javaScriptCanOpenWindowsAutomatically` on. A user script installed at document start therefore wraps `window.open`: same-origin calls go through, and any other site is reported to the app, which logs `blocked`, and the call returns `null`.
  - With the installed build, all three to another port gave `blocked` entries without the query string, and that port received no request.
- **Loss detection with the real server.** When the Kaban server is stopped with SIGTERM, it holds open event streams until its graceful-shutdown timeout (about 3 seconds) before closing them, so the app sees the loss about 3 seconds after the stop. A stream closed by the server, or a test server, is seen at once (within 2 seconds, checked in the integration test).
- **`Host` header.** `URLSession` sends `Host: <host>:<port>`, for example `Host: localhost:4999` (checked in the integration test). For port 80 it would send the host alone, as browsers do.

## Deviations from the design

Each is the smallest change that worked on this Mac; the decisions are those of the change's `design.md`.

- **The board window is an AppKit window, not a SwiftUI `Window` scene (decisions 2 and 4).** Clicking the Dock icon, a banner and a menu entry must open the one window at a board from AppKit code (the app delegate and the notification delegate), where SwiftUI's `openWindow` is not available. `BoardWindowModel` owns one `NSWindow`, titled `Kaban`, with SwiftUI content in an `NSHostingController`, and reuses it. The settings window and the menu bar item stay SwiftUI scenes. Observed: one window at launch, reused after closing, no second window from new-window requests.
- **Opening Settings from the board window (decision 2).** There is no supported way to open the SwiftUI settings window from outside a SwiftUI scene, so `Open Settings` performs the app menu's own `Settings…` item. Observed with a throwaway build: the settings window opens. The menu bar item's menu uses SwiftUI's `SettingsLink`.
- **The package is a folder reference in the project (decision 5).** See the platform notes: with `XCLocalSwiftPackageReference`, `xcodebuild test` finds no test bundles.
- **`CODE_SIGN_INJECT_BASE_ENTITLEMENTS = NO` in Release (decisions 16 and 18).** Without it the ad-hoc Release build also carries `get-task-allow`, and the gate's check for exactly the sandbox and network-client entitlements fails.
- **Clicks and `window.open` (decision 13, after the review).** `.linkActivated` alone does not mean the person clicked: a script's `element.click()` is reported the same way. The app also requires the person's own input in the window within 2 seconds. A script's `window.open` to another site never reaches the delegates, so a document-start user script reports it, for the `blocked` entry. See the platform notes.
- **Reading how the app was launched (decision 12).** The design reads `currentAppleEvent` in `applicationWillFinishLaunching`; on this Mac it is empty there, so the app registers a `kAEOpenApplication` handler at that point instead and reads the flag from the event it receives.
- **Two more content-rule exemptions, `^data:` and `^blob:` (decision 13).** Inline resources are not another origin, and blocking them would break pages that use them. WebKit needs one rule per pattern. For a server address on port 80 there is one more, the server's origin without the port (`^http://localhost/`), because WebKit writes such URLs without the default port.
- **`javaScriptCanOpenWindowsAutomatically` is on (decision 13; spec `board-window`, "New-window requests").** The spec loads a script's same-origin new-window request in the board window, which WebKit would drop while this is off. `createWebViewWith` never returns a window, and another site is handed on only for a clicked link.
- **App icon (decision 17, task 5.2).** The design's fallback, an `AppIcon` set with the white tile for both the Any and the Dark appearance, is only half possible: the asset catalog compiler drops Dark entries for a macOS app icon. The repo ships the Any half; the Dark variant needs the Icon Composer file of task 5.2, made by a person.
- **The 1024 px renderings in `Design/logo/` (task 5.1).** The approved logo files hold the 1024 px renderings only inside `Kaban-light.icns` and `Kaban-dark.icns`. They were extracted with `iconutil` as `app-icon-light-1024.png` and `app-icon-dark-1024.png`; each is byte-for-byte the `ic10` entry of its `.icns` file. `Resources/DockIcon-connected.png` and `DockIcon-not-connected.png` are the same bytes.
- **App Nap is turned off while Kaban runs (decision 9; spec `server-connection`, "Retry schedule" and "Retry timing"; spec `dock-badge`, the 10 to 12 seconds before the not-connected icon).** These timers must hold while Kaban is behind other windows or has no window at all, as after a login launch, and App Nap may delay a background app's timers by more than the half second the retry timing allows (the first real run measured retries 0.39 s and 0.57 s late with Kaban in the background). At launch the app calls `ProcessInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason:)` and holds the activity until it quits. What it costs: macOS no longer throttles Kaban in the background, so its timers and network callbacks run on time instead of being deferred and coalesced, and it wakes the processor a little more often than a napping app (while connected it mostly waits on the event stream, with a full read every five minutes; while not connected it makes an attempt every 10 seconds). The activity also turns off sudden and automatic termination, so macOS asks Kaban to quit at log-out instead of ending it. It does not keep the Mac awake: "allowing idle system sleep" means no idle-sleep assertion, so the Mac and its display still sleep when idle. The board window's web content runs in WebKit's own processes, which this does not change. Not yet observed in the running app: that Activity Monitor shows "App Nap: No" for Kaban, that `pmset -g assertions` lists no sleep assertion for it, and that the retry delays stay within the tolerance with Kaban in the background.
- **The event stream is read through a data task's delegate, not `URLSession.bytes(for:)` (decision 8), with a bounded buffer.** The stream's `URLSessionDataTask` delegate hands each block of the body to the parser as it arrives, so the byte that takes a line past the limit is seen at once even when no line end follows. `URLSession` keeps receiving whether or not anyone reads, so the buffer between the network and the parser is bounded: at most 8 MiB wait to be read, counted in bytes whatever the size of the blocks (`URLSession` delivers each small server write as its own block, so an earlier count of 128 blocks dropped a healthy connection after about 200 small events); when more would, the task is cancelled and the stream fails, which counts as a lost connection, so the app reconnects and reads every board again. On a line over the limit the task is cancelled at once, not when the stream is let go of. What it costs: a reader that falls more than 8 MiB behind loses the connection and reconnects instead of catching up. Checked with a loopback server: with nobody reading while the server sends 256 MiB, the connection is closed after less than 64 MiB has been sent, where before the fix all 256 MiB were taken; and 5,000 events of about 120 bytes, each its own write, read more slowly than sent, all arrive on the one connection.
- **`scripts/install.sh` also updates Launch Services.** It unregisters the build product and registers the installed copy, so the Dock, Notification Centre and UI tests that launch by bundle identifier find `~/Applications/Kaban.app` rather than a build folder.

Readings of the specs where the wording left a choice:

- **Settled by the review:** the first build's readings of the `badge none` entry, of `state connecting` after the not-connected state, and of the menu's connection line were replaced by the amended specs: `badge` entries now follow spec `activity-log` as amended; an attempt made while not connected never logs `state connecting`; and the menu heads its list `Last known: N waiting (not connected)` while not connected.
- **A banner waiting for a card's title** (an event for a card the app has not read) is held until that board's cards are read, as decision 7 says, and then joins the one-second batch.

## The settings update loop of the first build

During the first build's first run against a server, with the menu bar item switched on, the app spun at full CPU for about 90 seconds until it was killed. A sample of the main thread showed SwiftUI's `MenuBarExtraController` updating its configuration over and over, called from the `isInserted` binding of the `MenuBarExtra` scene. The binding's setter wrote the setting every time it was called, even with the value it already had; each write changed the observable settings, which made SwiftUI rebuild the scene, which set the status item's visibility, which called the binding's setter again. Making every setter a no-op when the value equals the current one stopped it at once.

The rule since then (design decision 21): no setter writes a value equal to the current one, and observers are told of a change only when there is one. It lives in `SettingsModel` in the core, which `AppSettings` wraps, and is unit-tested. Nothing in the app observes `UserDefaults` itself.

## Licence

Not chosen yet. Not released.
