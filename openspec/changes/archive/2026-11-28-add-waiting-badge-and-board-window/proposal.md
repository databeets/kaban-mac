# Proposal

## Why

The Kaban server is the system of record for the owner's AI factory, and three of its seven lanes wait on him: Approve and Verify are his gates, and Needs input means an agent has stopped until he answers. Today he only finds those cards by looking. He asked for a "MacOS Kaban app (wrapper for web ui/view + notification badges if there are any item pending for me or waiting for my answers)": a number on the Dock icon that is always right, a banner when an agent asks him something, and the board in a window of its own.

The badge, the banners and the menu bar item need only the server's first slice (`add-card-store-and-move-events`: list boards, list cards, the `card.moved` stream), which is implemented and about to be accepted. The board window needs the web app (`add-web-board`) built and served from `/` (`add-web-app-serving`), which comes later; until then the window says so and lists the waiting cards itself. This change is planned now and built only after the first slice is accepted.

The change is done when, from outside the app, with a running Kaban server or a stand-in for one: the Dock badge shows the number of cards in Approve, Verify and Needs input across all boards, the Dock icon turns to its black version while the server cannot be reached, and follows moves within two seconds, through restarts of the server, reconnects and new boards; a banner appears when, and only when, a card newly enters Needs input while the app is running; clicking the Dock icon, a banner or a menu entry opens the board window at the right board; the window shows the server's web app when it is served and an explanation when it is not, opens other sites in the default browser and loads nothing from anywhere but the server; and the settings change the server address and switch the menu bar item and the banners.

## What Changes

- A new macOS app, built from the command line with `xcodebuild`, in this repo. It talks only to the Kaban server on the loopback address (`http://127.0.0.1:4100` by default), sends only `GET` requests, and never writes to the server itself.
- **Waiting cards.** A card is waiting while it is in `approve`, `verify` or `needs-input`, on any board. The app keeps the set of waiting cards by reading every board's cards when it connects, following the unfiltered event stream, reading a board it has not seen when one of its events arrives, re-reading everything after every reconnect (the server has no replay) and every five minutes as a safety net. It never counts a card twice. A complete full read replaces what it holds, so boards and cards the server no longer lists are dropped; an event that arrives while a read is in flight is kept if it is newer than what the read lists.
- **Server connection.** The app opens the stream first and reads second, so no move is lost in between. When the server is not running, stops, or the stream ends (including the server dropping a subscriber 1000 events behind), the app retries after 1, 2, 4, 8 and then every 10 seconds, at once after the Mac wakes, and at once on "Try again". A server that answers but is not Kaban, or refuses the address, is reported as such; a server error (5xx) counts as the server being unreachable.
- **Dock badge and Dock icon.** The number of waiting cards, as one number, on the Dock icon; no badge at zero or before the first successful read. While connected, the Dock icon is the white-background version of the logo. When the app has not been connected for more than 10 seconds, the Dock icon switches to the black-background version and the badge is removed; when the connection returns, the icon switches back and the badge reappears. The Dock draws the badge only while Kaban's notification badge setting is on (see "Corrected in use" below). Clicking the Dock icon opens the board window.
- **Question banners.** A banner is posted when a card enters Needs input while the app is running and connected, or is found to have entered it during an outage; not for cards already there at launch or after changing the server address, not for Approve or Verify, not while banners are switched off or not allowed. More than three new questions at once make one summary banner. A card's banner is removed when it leaves Needs input, and a new one is posted if it comes back. Clicking a banner opens the board window at that card's board. Notification permission, for alerts, sound and the Dock badge together, is asked for after the first successful connection, in context, whether or not banners are switched on, because the Dock draws the badge only with it. When it is refused, or the badge is turned off in System Settings, there is no Dock badge; the white or black Dock icon, the status line and the optional menu bar item still work, and settings say why and suggest the menu bar item. A banner is logged as posted only once the system has accepted it.
- **Menu bar item (optional, off by default).** The Kaban mark and the count; a menu with the waiting cards (Needs input first, then Approve, then Verify, at most ten, then "and N more"), each opening its board; the connection state with "Try again" while not connected; Open Board, Settings and Quit.
- **Board window.** One window showing the server's web app in a web view at its loopback address, at `/` or `/boards/<key>`. Before loading, the app checks that `/` answers with a page; while the server is unreachable, or serves no web app yet (the first slice answers 404), the window shows a native explanation, the waiting cards and "Try again" instead. Links to any other site that the owner clicks open in the default browser, never in the window; navigation or new windows started by a page's script to another site are blocked; the web view loads nothing from any other origin. Focusing one card waits for a web app address for cards, which neither web change defines yet.
- **Settings.** Server address (`http`, host `127.0.0.1` or `localhost`, a port); menu bar item on or off; banners on or off, with the system permission state; `Open at Login`, off by default, which registers Kaban with macOS to open when the owner logs in and always shows the system's real state; a status line with the connection state and the count. Each can be overridden for one launch with a command-line argument, which is how checks point the app at a stand-in server.
- **Activity log.** The app records connection states, the count, the badge, banners posted, skipped and withdrawn, and the board window's loads and refusals in the macOS unified log, with card ids but never titles, so a verifier can observe what is not visible on screen.
- The app icon from the approved logo (the sticky K): the white-background version, in every system appearance, built from the prepared Icon Composer layers. Because the two versions now mean connected and not connected, the black-background version is no longer the icon's dark appearance; it is used only by the running app while not connected.

Deliberately not in this slice: moving or creating cards natively (the web app does it); focusing a card in the web app; banners for Approve or Verify; sounds other than the system default; anything that reaches beyond the loopback server; sharing the app with others (signing and notarization, see `design.md`); coordinating with the owner's separate menu bar notification centre for agents.

## Capabilities

### New Capabilities

- `server-connection`: the server address the app talks to, the requests it sends and what they carry, the event stream and how it is followed, reconnecting, and the connection states it reports.
- `waiting-cards`: which cards count as waiting, how the app builds and keeps the set across all boards (first read, events, new boards, reconnects, periodic re-reads), and the count.
- `dock-badge`: the number on the Dock icon, when it is absent, which version of the icon the running app shows for the connection state, and what clicking the Dock icon does.
- `question-banners`: when a banner for a question is posted, withdrawn, summarised or not posted; what it says; clicking it; and asking for, and living without, notification permission.
- `menu-bar-item`: the optional menu bar item, its count and menu, and switching it on and off.
- `board-window`: the window that shows the server's web app: what it loads, what it shows when it cannot, opening it at a board, and keeping other sites out of it.
- `app-settings`: the settings window, its fields and checks, where settings are kept, the status line, and one-launch overrides.
- `activity-log`: the entries the app writes to the unified log for verification, their format, and what they must never contain.

### Modified Capabilities

None. There are no existing specs.

## Impact

- New in this repo: an Xcode project with the app target, a local Swift package with the UI-free logic and its unit tests, the app icon, entitlements and an `Info.plist` (see `design.md`). No third-party dependency.
- Consumes, unchanged, from the Kaban server's first slice: `GET /api/v1/boards`, `GET /api/v1/boards/<board>/cards`, `GET /api/v1/events/stream` and its `card.moved` events (`board`, `card`, `lane`, `from`, `revision` used). Relies on its request-safety rules: every request names `127.0.0.1` or `localhost` in `Host`; the app sends no `Origin` and no `POST`.
- Consumes later, from `add-web-board` and `add-web-app-serving`: the web app at `/` and `/boards/<key>` on the same address. The web app's own writes from the window carry a loopback `Origin` and pass the server's checks.
- Needs, at build time only: Xcode 27.2 and its command-line tools. Runs on macOS 26 or later.
- Signing: signed to run locally only, since no signing identity is installed. Sharing the app later needs a Developer ID and notarization.
- Acceptance checks live outside this repo, written by a separate verifier from the specs, with a stand-in server and Xcode UI tests driving the built app by its bundle identifier.

## Corrected in use

On 2026-11-28, at the Verify stage, the owner ran the installed app against his own server: the menu bar item showed the count and the Dock showed no badge. The cause, found by the builder and confirmed by the owner on the fixed build: on macOS 27.2.1 the Dock draws an app's badge label only while that app's notification badge setting is on, and that setting exists only once the app has asked for the badge option. The first build asked for alerts and sound only. This plan had said the badge needs no notification permission (`design.md`, decision 10, and the former `dock-badge` requirement "Badge does not need notification permission"); that was false. The specs now ask for alerts, sound and the badge together, also with banners off, say what the owner sees without the badge, and log each permission state and request. A second finding from the same use: banners were logged as posted before the system had accepted them, so a failed post could not be seen; they are now logged only after acceptance, and failures are logged as such.

## Confirmed at review

1. The app is a normal Dock app, not menu-bar-only. Closing the board window keeps it running; Quit (⌘Q) ends it.
2. The board window opens when the app is launched.
3. The menu bar item is off by default.
4. Banners are on by default, use the system's default sound, and also appear while Kaban is the frontmost app.
5. A card already in Needs input when the app starts gets no banner; a card that entered Needs input while the app was disconnected gets one after the reconnect.
6. More than three new questions at once make one summary banner instead of one banner each.
7. A card's banner is removed from Notification Centre when the card leaves Needs input, and a new one is posted if it enters again.
8. The app has an `Open at Login` setting, off by default, worded as macOS words it. This replaces the earlier decision to leave launch at login for a later change.
9. The minimum macOS version is 26.
10. The bundle identifier is `xyz.databeets.kaban`.
11. The Dock icon shows the connection: the white-background version of the logo while connected, with the count badge; the black-background version, with no badge, once the app has not been connected for more than 10 seconds; back to white, with the badge, when the connection returns. The two versions therefore no longer serve as the icon's light and dark appearance variants (see `design.md`, decision 17).
12. A complete full read replaces what the app holds: boards and cards the server no longer lists are dropped from the count, and after the read the app holds exactly the lanes and revisions it listed, even if they are lower than before. An event received while a board's read is in flight is kept when it is newer than what that read lists.
13. Whether a question in Needs input after a reconnect gets a banner is decided by revision: a question answered and asked again while the app was disconnected gets a new banner.
14. A question that arrives by event while the first full read is still in flight gets a banner; only cards that first read finds already in Needs input are exempt.
15. Only links the owner clicks open in the default browser. Navigation and new windows started by a page's script to another site are blocked and logged, never handed on.
16. Web addresses are logged without their query string or fragment.
17. When something answers at the configured address but not as a Kaban event stream does (a status other than 200, or the wrong content type), the app reports that the address is not a Kaban server, not that it cannot reach it. A 5xx answer is the exception (item 20).
18. While not connected, the menu bar list and the board window's waiting list keep the last known cards, headed `Last known: N waiting (not connected)`; the Dock count stays removed.
19. Without the Dock badge (notifications refused, or the badge turned off for Kaban), settings show a hint to turn on the menu bar item; the app does not turn the menu bar item on by itself (2026-11-28).

From the second review of the build (2026-11-28, each decided by the owner in a dialog):

20. A 5xx answer counts as unreachable. His choice: "Unreachable (Recommended)". A 5xx answer to any of the app's own requests counts exactly like a failed connection: the last count and icon stay for the usual 10 seconds, then the not-connected state with the cannot-reach explanation, with retries on the usual schedule. It is no longer reported as "not a Kaban server"; 3xx answers and the other not-a-Kaban-server cases stay as they were. Reason: a real Kaban server that restarts or fails for a moment must not flip the app to "not a Kaban server" and drop the badge.
21. The activity log keeps a URL's path only for the configured server. His choice: "Path for own server only (Recommended)". A logged `http` or `https` URL on the configured server (same scheme, host and port, the default port counting as equal whether written or not) keeps its path; any other `http` or `https` URL is logged with scheme, host and port only. Query and fragment are never logged, as before. Reason: an outside link's path can carry page text such as a title, which "No card content in the log" forbids; the server's own paths hold only board keys and card ids and are useful for diagnosis.
22. The settings controls are checkboxes. His choice: "Checkboxes (Recommended)". `Show in menu bar`, `Show banners for questions` and `Open at Login` are checkboxes whose accessible name is their title. The wording "on/off controls (checkbox or switch)" introduced in `app-settings` earlier on 2026-11-28 had not been approved by him and is reverted.
23. `Open at Login` re-reads the real state when the person comes back to Kaban. His choice: "Also on clicking back (Recommended)". The state is read each time the settings window is shown and each time Kaban becomes the active app while the settings window is open. Reason: with the settings window left open, removing Kaban in System Settings left the checkbox showing on.
24. The board window shows cannot-reach at once; "connecting" is only the moment before the page check answers. His choice: "Can't-reach at once (Recommended)". What the person sees does not change: the explanation follows the page check's own result, so a failed check shows the cannot-reach explanation whatever the connection state. The connecting explanation is what the window shows from its opening until a check answers, and each time it is shown one `explain connecting` entry is written, like every other explanation, so a check that never answers is visible in the log.

## Remaining assumptions

These were not raised at review. The specs assume them; correct any at approval.

1. When the app is not running, the Dock shows the white-background icon with no badge, as the system renders it for the owner's chosen icon appearance (Default, Dark, Clear or Tinted); the app cannot show the black version while it is not running without a Dock tile plug-in, which is out of scope.
2. The black icon follows the same rule as the removed badge: from launch, it appears once 10 seconds pass without a successful connection; after a loss, once 10 seconds pass without reconnecting; at once when the address answers but is not Kaban, or refuses the address. A shorter outage, such as a server restart, keeps the white icon and the badge.
3. The menu bar item, when switched on, holds: the mark with the count (no number at zero), up to ten waiting cards (Needs input first, then Approve, then Verify, each by id), "and N more", the connection state with "Try again", Open Board, Settings and Quit.
4. "At once" for the summary banner means within one second, or found together by one re-read after a reconnect.
5. Changing the server address counts like a launch: cards already in Needs input on the new server get no banner.
6. Notification permission (alerts, sound and badge) is asked for after a successful connection, not at first launch, whenever the system has never asked or an earlier request left the badge out, and whether or not banners are switched on in Kaban.
7. The badge shows the exact number, however large.
8. Clicking the Dock icon, the summary banner, Open Board or "and N more" opens the window at `/`; a card's banner or menu entry opens `/boards/<key>` for its board. Focusing the card itself waits for a web app address for cards.
9. The board window opens at `/`, where the web app opens the board last used.
10. Until the web app is served, the board window shows an explanation, the waiting cards (as in the menu) and "Try again"; there is no separate setting to point the window at the web app's development or preview server.
11. The only address setting is the server's: `http`, host `127.0.0.1` or `localhost`, any port from 1 to 65535, nothing after the port. The default is `http://127.0.0.1:4100`.
12. The app logs card ids, board keys, lanes and counts to the unified log as public data, never card titles; this is acceptable for a log that stays on the Mac.
13. The owner's separate menu bar notification centre for agents may later take over the banners or the menu bar item; this change does not design around it, and nothing in it prevents that split.
14. A periodic full re-read every five minutes is an acceptable cost (one list request per board) for a count that corrects itself even if an event is lost.

From the review of the first build, as precision:

15. No stuck "Connecting": the app is connecting only in the 10 seconds after a launch, an address change or a loss while connected. Retries made while not connected leave it not connected unless they succeed; a stream that opens and then fails leaves it not connected with that failure's reason.
16. The app never follows a redirect: a redirect answer from the configured address counts as not a Kaban server, and no request goes to any other host or port.
17. Banners are withdrawn: at launch, after the first full read, for every card from an earlier run no longer in Needs input, and every leftover summary; a summary once none of its cards is still in Needs input; and all of them when the server address changes.
18. A `badge` log entry is written at every change of the count while not in the not-connected state, `badge none` on entering that state (even if no badge was shown), and `badge <n>` or `badge none` on leaving it.
19. One line of the event stream may be at most 1,048,576 bytes; a longer one closes the stream and the app reconnects with a full read.
20. Only one copy of the app runs: launching it again brings the running copy forward and starts no second connection.
21. The `Info.plist` lists only `127.0.0.1` and `localhost` as App Transport Security exceptions, with no general local-networking exception, since plain `http` to both works without one.

Added with `Open at Login`:

22. Opened by macOS at login, the app connects and shows its Dock icon and count but does not open the board window; opened by the person, it opens the window as before. If the app cannot tell the two apart on this Mac (task 8.1 checks the documented launch flag), every launch counts as the person's and opens the window.
23. If macOS refuses to register a copy signed only to run locally, `Open at Login` is disabled with an explanation until the app is signed for distribution; the app never installs a launch agent of its own instead.
24. At login the server may start later than Kaban; Kaban follows its usual rules meanwhile (black icon after 10 seconds, retries every 10 seconds), so it connects within about 10 seconds of the server answering, on whatever port is set.

From the defect found in use (2026-11-28):

25. The permission entries are written in category `banner`, with the banner entries, as the fixed build already does.

From the second review of the build (2026-11-28), as precision:

26. A logged URL with a scheme other than `http` or `https` is logged as its scheme only (for example `blocked data:`, `external mailto:`, `blocked ftp:`). User name and password in a URL are never logged. A URL of another site is written with no path at all, not even `/` (`external https://example.org`).
27. For a server address on port 80 (which, like every address, must be entered with its port), the app treats a URL of that server the same whether it writes `:80` or leaves the port out, as WebKit does, including the board window loading its page; for such an address the request's `Host` header is whatever the system's HTTP stack sends (it leaves out `:80`), which is acceptable under "One server address". Before the fix every page load at such an address was blocked and the window stayed blank.
28. A `login-item <status>` entry is written once after each registration or removal the app asks macOS for on the person's click, even if the status is unchanged; every other read of the status writes one only when it differs from the last one logged since launch, the first read always writing one.
29. Switching `Open at Login` off when the item has already been removed in System Settings counts as success: the checkbox ends off, no refusal text is shown and no refusal is logged. Before switching either way the app re-reads the real state, and asks macOS for nothing when it already matches.
30. The event stream keeps its line limit; in addition at most 8 MiB of the stream may wait to be read, and beyond that the stream counts as a lost connection (reconnect with a full read). This cannot be caused from outside the app, so it has no scenario; unit and loopback tests cover it.
31. After the server address is changed, no banner of the old server is posted or left showing, including one waiting for its card's title or its one-second batch at the moment of the change.
32. The retry schedule and the 10 to 12 seconds before the not-connected icon hold while Kaban is in the background or has no window.
33. The scheme and host of a logged URL are written in lower case; the path of a URL on the configured server is written as it is.
34. After an address change the app starts no post for a card of the old server. A post already handed to the system before the change and accepted only afterwards is withdrawn again at once, so the log shows its `posted` entry followed by its `withdrawn` entry. This race has no scenario, since it cannot be caused from outside without sub-second timing.
35. When the server address changes while the board window shows a page, the page is removed at once and the window stays without the old page (and without the connecting explanation) until the new address's page check answers, so the old server's page never stays on screen under the new address. An explanation already shown is kept until then; `Try again`, Reload and a connection change keep what is shown.
