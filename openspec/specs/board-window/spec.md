# board-window Specification

## Purpose

Shows the Kaban web app, served by the Kaban server on the loopback address, in a window of the Mac app, and says plainly what is wrong when it cannot, while keeping every other site out of that window.

## Requirements

### Requirement: One board window
The app SHALL have one board window, titled `Kaban`, opened when the person launches the app (not when macOS opens it at login). Closing it SHALL leave the app running with its badge. `Open Board` in the Window menu SHALL show it again, reusing the same window.

Check: automated, through the app's windows in UI tests.

#### Scenario: Window at launch
- **WHEN** the app is launched
- **THEN** it has exactly one window titled `Kaban`

#### Scenario: Closing keeps the app
- **GIVEN** the app is connected with 2 waiting
- **WHEN** the owner closes the board window
- **THEN** the app is still running, no `badge none` entry is written, and `Open Board` in the Window menu shows the window again

### Requirement: Opened at login
When macOS opens the app at login, the app SHALL connect and show its Dock icon and count as after any launch, SHALL NOT open the board window, and SHALL log `launched at-login`. When it cannot tell how it was launched, it SHALL treat the launch as the person's, open the window and log `launched by-person`.

Check: manual, since it needs a person to log out and in; the log entries and the stand-in's requests are then read as usual.

#### Scenario: Logged in with Open at Login on
- **GIVEN** `Open at Login` is on and the server address names a Kaban server that itself starts at login, with N waiting cards (N above zero)
- **WHEN** the owner logs out and logs in again
- **THEN** Kaban is running with the white Dock icon and the badge `N`, no Kaban window is open, and the log has `launched at-login`

#### Scenario: Server starts after login
- **GIVEN** `Open at Login` is on and the Kaban server, itself started at login on port 4999, begins answering 20 seconds after Kaban starts
- **WHEN** the owner logs in
- **THEN** Kaban shows the black icon while the server is not answering, is connected within 11 seconds of the server starting, then shows the white icon and the count, and still opens no window

#### Scenario: Opening Kaban after a login launch
- **GIVEN** Kaban was opened at login and has no window
- **WHEN** the owner opens Kaban from the Applications folder
- **THEN** the board window opens, exactly one Kaban process is running, and the server sees no second stream

### Requirement: Checking for the web app before loading
Before showing a page, the app SHALL send `GET /` to the server. It SHALL load the page in the window only when that answer is 200 with a `text/html` content type; otherwise it SHALL show a native explanation instead of a web page.

Check: automated, with the stand-in answering `/` in different ways, through the window's accessibility tree.

#### Scenario: Web app served
- **GIVEN** the stand-in answers `GET /` with 200 and an HTML page whose heading is `Stand-in board`
- **WHEN** the board window opens
- **THEN** the window contains a web area showing `Stand-in board`

#### Scenario: Address on port 80
- **GIVEN** the server address is set to `HTTP://LOCALHOST:80`, and the stand-in listens on port 80 and answers `GET /` with 200 and an HTML page whose heading is `Stand-in board`
- **WHEN** the board window opens
- **THEN** within 5 seconds the window contains a web area showing `Stand-in board`, and no `blocked` entry is written

#### Scenario: First slice without a web app
- **GIVEN** the stand-in answers `GET /` with 404 and a JSON `error` body, as the server's first slice does
- **WHEN** the board window opens
- **THEN** the window shows no web area and shows the text `The Kaban server at <address> doesn't serve the board yet.`

### Requirement: Explanation while the board cannot be shown
Instead of a web page, the window SHALL show which case applies (connecting; the server unreachable; not a Kaban server or address refused; no web app served), the waiting cards as in the menu bar item's menu, a `Try again` button and an `Open Settings` button. `Try again` SHALL check for the web app again at once. Which case is shown: "Explanation follows the page check" and "Connecting explanation".

Check: automated, through the window's accessibility tree.

#### Scenario: Server not running
- **GIVEN** nothing listens at the server address
- **WHEN** the board window opens
- **THEN** it shows `Can't reach the Kaban server at <address>.`, a `Try again` button and an `Open Settings` button

#### Scenario: Server error at the page check
- **GIVEN** the app is connected to the stand-in, which answers `GET /` with 503
- **WHEN** the board window opens
- **THEN** it shows `Can't reach the Kaban server at <address>.` and not the not-a-Kaban-server explanation, and the log has `explain unreachable`

#### Scenario: Waiting cards without a web app
- **GIVEN** the stand-in has 2 waiting cards and answers `GET /` with 404
- **WHEN** the board window opens
- **THEN** it lists the 2 waiting cards with id, title and board name

#### Scenario: Web app appears
- **GIVEN** the window shows the no-web-app explanation
- **WHEN** the stand-in starts answering `GET /` with an HTML page and the owner presses `Try again`
- **THEN** the window shows the page within 2 seconds

### Requirement: Explanation follows the page check
The case shown SHALL follow the latest page check's own result, not the connection state: a check that fails to connect, gets no answer in 10 seconds or gets a 5xx shows `Can't reach the Kaban server at <address>.` also while the app is connecting or connected. Only while the app is not connected because the address is not a Kaban server or refused does such a check show that case instead.

Check: automated, through the window's accessibility tree and `window` log entries.

#### Scenario: Can't reach at once while connecting
- **GIVEN** nothing listens at the server address
- **WHEN** the app is launched and the board window opens
- **THEN** within 2 seconds of launch, while the status line still reads `Connecting to <address>…`, the window shows `Can't reach the Kaban server at <address>.` and the log has `explain unreachable`

### Requirement: Connecting explanation
The window SHALL show `Connecting to the Kaban server at <address>…` only from the moment it opens (at launch, after being closed, or after the address changed while it was closed) until the first page check since then answers. A re-check while it is open (`Try again`, `Reload`, a change of the connection) SHALL keep what the window shows until that check answers; for an address change see "Address change while open".

Check: automated, with the stand-in holding `GET /`.

#### Scenario: Page check without an answer
- **GIVEN** the app is connected to the stand-in, the board window is closed, and the stand-in accepts `GET /` but never answers it
- **WHEN** the owner opens the board window with `Open Board`
- **THEN** within 2 seconds the window shows `Connecting to the Kaban server at <address>…` and the log has `explain connecting`, and between 10 and 12 seconds after `GET /` arrived the window shows `Can't reach the Kaban server at <address>.` and the log has `explain unreachable`

#### Scenario: Re-check keeps the explanation
- **GIVEN** the window shows the no-web-app explanation, and the stand-in now accepts `GET /` but never answers it
- **WHEN** the owner presses `Try again`
- **THEN** for the next 5 seconds the window still shows `The Kaban server at <address> doesn't serve the board yet.` and no `explain connecting` entry is written

### Requirement: Address change while open
When the address changes while the window is open, a page of the old server SHALL be removed at once, leaving the window without it and without the connecting explanation until the new address's page check answers; an explanation already shown SHALL be kept until then.

Check: automated, with two stand-ins, through the window's accessibility tree and `window` log entries.

#### Scenario: Address change with a page shown
- **GIVEN** the window shows stand-in A's page, whose heading is `Stand-in A board`, and stand-in B accepts `GET /` but never answers it
- **WHEN** the owner changes the server address to B's in the settings window
- **THEN** within 2 seconds the window no longer shows `Stand-in A board`, and no `explain connecting` entry is written

### Requirement: Waiting list in the explanation
The explanation's list of waiting cards SHALL be headed `Waiting for you` while connected and SHALL show at most ten cards, each `<id>  <title>` with `<board name> · <lane name>` beside it, then `and N more`. While not connected, it SHALL keep the last known cards, headed `Last known: N waiting (not connected)`. Before the first successful full read since launch or an address change, it SHALL show no list.

Check: automated, through the window's accessibility tree.

#### Scenario: Connected list
- **GIVEN** the stand-in has 2 waiting cards and answers `GET /` with 404
- **WHEN** the board window opens
- **THEN** the list is headed `Waiting for you` and holds the 2 cards

#### Scenario: Cards of two workflows in the list
- **GIVEN** the stand-in answers `GET /` with 404, and its overview lists `task-0003` on `alpha` with `board_name` `Alpha project` and `lane_name` `Approve`, and `doc-0002` on `docs` with `board_name` `Document review` and `lane_name` `Awaiting decision`
- **WHEN** the board window opens
- **THEN** the list holds `task-0003` with `Alpha project · Approve` and `doc-0002` with `Document review · Awaiting decision`

#### Scenario: Last known list
- **GIVEN** the window shows the no-web-app explanation with 2 waiting cards
- **WHEN** the stand-in stops and 12 seconds pass
- **THEN** the window shows `Can't reach the Kaban server at <address>.` and the list, headed `Last known: 2 waiting (not connected)`, still holds the 2 cards

#### Scenario: Never connected
- **GIVEN** nothing listens at the server address
- **WHEN** the app is launched and the board window opens
- **THEN** the explanation shows no list of waiting cards

### Requirement: Opening at a board
When the window is asked to show a board (from a banner or a menu entry), it SHALL load `/boards/<key>` on the server's address; otherwise it SHALL load `/`. If the window already shows a page of the server, it SHALL load the requested address in place.

Check: automated, by the stand-in's recorded requests and the window's web area.

#### Scenario: Board from the menu
- **GIVEN** the stand-in serves an HTML page for every path outside `/api/` and the window shows `/`
- **WHEN** the owner chooses a waiting card on board `beta` in the menu bar item's menu
- **THEN** the stand-in receives `GET /boards/beta` and the window shows that page

### Requirement: Other sites open in the default browser
A navigation in the window to another scheme, host or port than the server's SHALL be cancelled. Only one the person started by clicking a link, with scheme `http`, `https` or `mailto`, SHALL be opened with the system's default app; every other such navigation, including one started by the page's script, SHALL be logged as blocked.

Check: automated, through `window` log entries and the window's current address; that the default browser opens the address is manual.

#### Scenario: Link to another site
- **GIVEN** the window shows a stand-in page with a link to `https://example.org/`
- **WHEN** the owner clicks the link
- **THEN** a log entry `external https://example.org` is written and the window still shows the stand-in page

#### Scenario: Same-origin link
- **GIVEN** the window shows a stand-in page with a link to `/boards/alpha`
- **WHEN** the owner clicks the link
- **THEN** the window shows `/boards/alpha` and no `external` entry is written

#### Scenario: Unknown scheme ignored
- **GIVEN** the window shows a stand-in page with a link to `ftp://example.org/`
- **WHEN** the owner clicks the link
- **THEN** a log entry `blocked ftp:` is written and nothing else opens

#### Scenario: Script navigation to another site
- **GIVEN** the window shows a stand-in page whose script sets its location to `https://example.org/` one second after loading
- **WHEN** the page has been shown for 3 seconds
- **THEN** a log entry `blocked https://example.org` is written, no `external` entry is written, and the window still shows the stand-in page

#### Scenario: Other port is another site
- **GIVEN** the window shows the stand-in's page on port A, which links to the same host on port B
- **WHEN** the owner clicks the link
- **THEN** a log entry `external http://127.0.0.1:<B>` is written and the window still shows the page from port A

### Requirement: New-window requests
A request from the page to open a new window (a link with a target, or a script) SHALL NOT open a second window. A same-origin address SHALL be loaded in the board window. Another site's address SHALL be handed to the default app only when the person clicked a link to it; a window opened by the page's script SHALL be blocked and logged.

Check: automated, through the app's windows and `window` log entries.

#### Scenario: New window to another site
- **GIVEN** the window shows a stand-in page with a link to `https://example.org/` that has `target="_blank"`
- **WHEN** the owner clicks the link
- **THEN** a log entry `external https://example.org` is written and the app still has exactly one window

#### Scenario: Script opens a window to another site
- **GIVEN** the window shows a stand-in page whose script calls `window.open("https://example.org/")` one second after loading
- **WHEN** the page has been shown for 3 seconds
- **THEN** a log entry `blocked https://example.org` is written, no `external` entry is written, and the app still has exactly one window

#### Scenario: New window on the same origin
- **GIVEN** the window shows a stand-in page with a link to `/boards/alpha` that has `target="_blank"`
- **WHEN** the owner clicks the link
- **THEN** the board window shows `/boards/alpha` and the app still has exactly one window

### Requirement: Nothing loaded from elsewhere
The page in the window SHALL NOT load anything (scripts, styles, images, fonts, frames, fetches, event streams) from any origin but the server's, even if the page asks for it.

Check: automated, with a second stand-in on another port that records any request it receives.

#### Scenario: Page asks for other origins
- **GIVEN** the stand-in on port A serves a page that loads an image, a script, a style sheet and a `fetch` from a second stand-in on port B, and has no content security policy
- **WHEN** the window shows the page for 5 seconds
- **THEN** the stand-in on port B receives no request

### Requirement: The page manages itself once shown
Once the window shows the server's page, the app SHALL NOT replace it with the explanation when the connection is lost; the web app shows its own connection state. `Reload` (⌘R) in the View menu SHALL check for the web app again and reload.

Check: automated, with the stand-in stopping while its page is shown.

#### Scenario: Server stops while the page is shown
- **GIVEN** the window shows the stand-in's page
- **WHEN** the stand-in stops
- **THEN** after 15 seconds the window still contains the web area

#### Scenario: Reload after the server is gone
- **GIVEN** the window shows the stand-in's page and the stand-in has stopped
- **WHEN** the owner presses ⌘R
- **THEN** the window shows `Can't reach the Kaban server at <address>.`

### Requirement: Page stopped
If the web page's content process ends, the window SHALL show `The board stopped.` with a `Reload` button instead of a blank page.

Check: manual, since ending the right web content process from a check is not reliable.

#### Scenario: Content process ends
- **GIVEN** the window shows the server's page
- **WHEN** a person ends Kaban's web content process with Activity Monitor
- **THEN** the window shows `The board stopped.` and `Reload` loads the page again

### Requirement: Page storage kept
The page's own storage (for example the web app's remembered board, density and theme) SHALL be kept between launches of the app, for the server's origin.

Check: automated, with a stand-in page that stores a value and shows it.

#### Scenario: Value survives a relaunch
- **GIVEN** the window shows a stand-in page that stores a random value in its local storage and shows the stored value
- **WHEN** the app is quit and launched again
- **THEN** the page shows the same value

### Requirement: A listed card is read out with its board and lane
Each card in the explanation's list of waiting cards SHALL be one accessibility element whose text holds the card's id, its title, its board's name and its lane's name.

Check: automated, through the window's accessibility tree.

#### Scenario: List item names its board and lane
- **GIVEN** the stand-in answers `GET /` with 404, and its overview lists `doc-0002` titled `Pricing page draft` on `docs` with `board_name` `Document review` and `lane_name` `Awaiting decision`
- **WHEN** the board window opens
- **THEN** the accessible text of `doc-0002`'s list item contains `doc-0002`, `Pricing page draft`, `Document review` and `Awaiting decision`
