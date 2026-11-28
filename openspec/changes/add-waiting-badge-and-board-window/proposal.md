# Proposal

## Why

The Kaban server is the system of record for the owner's AI factory, and three of its seven lanes wait on him: Approve and Verify are his gates, and Needs input means an agent has stopped until he answers. Today he only finds those cards by looking. He asked for a "MacOS Kaban app (wrapper for web ui/view + notification badges if there are any item pending for me or waiting for my answers)": a number on the Dock icon that is always right, a banner when an agent asks him something, and the board in a window of its own.

The badge, the banners and the menu bar item need only the server's first slice (`add-card-store-and-move-events`: list boards, list cards, the `card.moved` stream), which is implemented and about to be accepted. The board window needs the web app (`add-web-board`) built and served from `/` (`add-web-app-serving`), which comes later; until then the window says so and lists the waiting cards itself. This change is planned now and built only after the first slice is accepted.

The change is done when, from outside the app, with a running Kaban server or a stand-in for one: the Dock badge shows the number of cards in Approve, Verify and Needs input across all boards, the Dock icon turns to its black version while the server cannot be reached, and follows moves within two seconds, through restarts of the server, reconnects and new boards; a banner appears when, and only when, a card newly enters Needs input while the app is running; clicking the Dock icon, a banner or a menu entry opens the board window at the right board; the window shows the server's web app when it is served and an explanation when it is not, opens other sites in the default browser and loads nothing from anywhere but the server; and the settings change the server address and switch the menu bar item and the banners.

## What Changes

- A new macOS app, built from the command line with `xcodebuild`, in this repo. It talks only to the Kaban server on the loopback address (`http://127.0.0.1:4100` by default), sends only `GET` requests, and never writes to the server itself.
- **Waiting cards.** A card is waiting while it is in `approve`, `verify` or `needs-input`, on any board. The app keeps the set of waiting cards by reading every board's cards when it connects, following the unfiltered event stream, reading a board it has not seen when one of its events arrives, re-reading everything after every reconnect (the server has no replay) and every five minutes as a safety net. It never counts a card twice and never goes backwards on a card's revision.
- **Server connection.** The app opens the stream first and reads second, so no move is lost in between. When the server is not running, stops, or the stream ends (including the server dropping a subscriber 1000 events behind), the app retries after 1, 2, 4, 8 and then every 10 seconds, at once after the Mac wakes, and at once on "Try again". A server that answers but is not Kaban, or refuses the address, is reported as such.
- **Dock badge and Dock icon.** The number of waiting cards, as one number, on the Dock icon; no badge at zero or before the first successful read. While connected, the Dock icon is the white-background version of the logo. When the app has not been connected for more than 10 seconds, the Dock icon switches to the black-background version and the badge is removed; when the connection returns, the icon switches back and the badge reappears. Clicking the Dock icon opens the board window.
- **Question banners.** A banner is posted when a card enters Needs input while the app is running and connected, or is found to have entered it during an outage; not for cards already there at launch or after changing the server address, not for Approve or Verify, not while banners are switched off or not allowed. More than three new questions at once make one summary banner. A card's banner is removed when it leaves Needs input, and a new one is posted if it comes back. Clicking a banner opens the board window at that card's board. Notification permission is asked for after the first successful connection, in context; when refused, the badge and the menu bar item keep working and the settings say how to allow banners.
- **Menu bar item (optional, off by default).** The Kaban mark and the count; a menu with the waiting cards (Needs input first, then Approve, then Verify, at most ten, then "and N more"), each opening its board; the connection state with "Try again" while not connected; Open Board, Settings and Quit.
- **Board window.** One window showing the server's web app in a web view at its loopback address, at `/` or `/boards/<key>`. Before loading, the app checks that `/` answers with a page; while the server is unreachable, or serves no web app yet (the first slice answers 404), the window shows a native explanation, the waiting cards and "Try again" instead. Links to any other site open in the default browser, never in the window; the web view loads nothing from any other origin. Focusing one card waits for a web app address for cards, which neither web change defines yet.
- **Settings.** Server address (`http`, host `127.0.0.1` or `localhost`, a port); menu bar item on or off; banners on or off, with the system permission state; a status line with the connection state and the count. Each can be overridden for one launch with a command-line argument, which is how checks point the app at a stand-in server.
- **Activity log.** The app records connection states, the count, the badge, banners posted, skipped and withdrawn, and the board window's loads and refusals in the macOS unified log, with card ids but never titles, so a verifier can observe what is not visible on screen.
- The app icon from the approved logo (the sticky K): the white-background version, in every system appearance, built from the prepared Icon Composer layers. Because the two versions now mean connected and not connected, the black-background version is no longer the icon's dark appearance; it is used only by the running app while not connected.

Deliberately not in this slice: launch at login (see `design.md`, decision 12); moving or creating cards natively (the web app does it); focusing a card in the web app; banners for Approve or Verify; sounds other than the system default; anything that reaches beyond the loopback server; sharing the app with others (signing and notarization, see `design.md`); coordinating with the owner's separate menu bar notification centre for agents.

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

## Confirmed at review

1. The app is a normal Dock app, not menu-bar-only. Closing the board window keeps it running; Quit (⌘Q) ends it.
2. The board window opens when the app is launched.
3. The menu bar item is off by default.
4. Banners are on by default, use the system's default sound, and also appear while Kaban is the frontmost app.
5. A card already in Needs input when the app starts gets no banner; a card that entered Needs input while the app was disconnected gets one after the reconnect.
6. More than three new questions at once make one summary banner instead of one banner each.
7. A card's banner is removed from Notification Centre when the card leaves Needs input, and a new one is posted if it enters again.
8. Launch at login is left for a later change.
9. The minimum macOS version is 26.
10. The bundle identifier is `xyz.databeets.kaban`.
11. The Dock icon shows the connection: the white-background version of the logo while connected, with the count badge; the black-background version, with no badge, once the app has not been connected for more than 10 seconds; back to white, with the badge, when the connection returns. The two versions therefore no longer serve as the icon's light and dark appearance variants (see `design.md`, decision 17).

## Remaining assumptions

These were not raised at review. The specs assume them; correct any at approval.

1. Item 11 above is a reading of the owner's answer about what the Dock should show while the server is unreachable (the black version for not connected, the white one for the normal, connected state), and is still to be confirmed.
2. When the app is not running, the Dock shows the white-background icon with no badge, as the system renders it for the owner's chosen icon appearance (Default, Dark, Clear or Tinted); the app cannot show the black version while it is not running without a Dock tile plug-in, which is out of scope.
3. The black icon follows the same rule as the removed badge: from launch, it appears once 10 seconds pass without a successful connection; after a loss, once 10 seconds pass without reconnecting; at once when the address answers but is not Kaban, or refuses the address. A shorter outage, such as a server restart, keeps the white icon and the badge.
4. The menu bar item, when switched on, holds: the mark with the count (no number at zero), up to ten waiting cards (Needs input first, then Approve, then Verify, each by id), "and N more", the connection state with "Try again", Open Board, Settings and Quit.
5. "At once" for the summary banner means within one second, or found together by one re-read after a reconnect.
6. Changing the server address counts like a launch: cards already in Needs input on the new server get no banner.
7. Notification permission is asked for after the first successful connection to a server, not at first launch, and again only if the owner turns banners on in Settings while the system has never been asked.
8. The badge shows the exact number, however large.
9. Clicking the Dock icon, the summary banner, Open Board or "and N more" opens the window at `/`; a card's banner or menu entry opens `/boards/<key>` for its board. Focusing the card itself waits for a web app address for cards.
10. The board window opens at `/`, where the web app opens the board last used.
11. Until the web app is served, the board window shows an explanation, the waiting cards (as in the menu) and "Try again"; there is no separate setting to point the window at the web app's development or preview server.
12. The only address setting is the server's: `http`, host `127.0.0.1` or `localhost`, any port from 1 to 65535, nothing after the port. The default is `http://127.0.0.1:4100`.
13. The app logs card ids, board keys, lanes and counts to the unified log as public data, never card titles; this is acceptable for a log that stays on the Mac.
14. The owner's separate menu bar notification centre for agents may later take over the banners or the menu bar item; this change does not design around it, and nothing in it prevents that split.
15. A periodic full re-read every five minutes is an acceptable cost (one list request per board) for a count that corrects itself even if an event is lost.
