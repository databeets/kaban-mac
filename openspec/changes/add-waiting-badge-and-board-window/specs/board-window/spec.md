# Spec Delta

## Purpose

Shows the Kaban web app, served by the Kaban server on the loopback address, in a window of the Mac app, and says plainly what is wrong when it cannot, while keeping every other site out of that window.

## ADDED Requirements

### Requirement: One board window
The app SHALL have one board window, titled `Kaban`, opened when the app is launched. Closing it SHALL leave the app running with its badge. `Open Board` in the Window menu SHALL show it again, reusing the same window.

Check: automated, through the app's windows in UI tests.

#### Scenario: Window at launch
- **WHEN** the app is launched
- **THEN** it has exactly one window titled `Kaban`

#### Scenario: Closing keeps the app
- **GIVEN** the app is connected with 2 waiting
- **WHEN** the owner closes the board window
- **THEN** the app is still running, no `badge none` entry is written, and `Open Board` in the Window menu shows the window again

### Requirement: Checking for the web app before loading
Before showing a page, the app SHALL send `GET /` to the server. It SHALL load the page in the window only when that answer is 200 with a `text/html` content type; otherwise it SHALL show a native explanation instead of a web page.

Check: automated, with the stand-in answering `/` in different ways, through the window's accessibility tree.

#### Scenario: Web app served
- **GIVEN** the stand-in answers `GET /` with 200 and an HTML page whose heading is `Stand-in board`
- **WHEN** the board window opens
- **THEN** the window contains a web area showing `Stand-in board`

#### Scenario: First slice without a web app
- **GIVEN** the stand-in answers `GET /` with 404 and a JSON `error` body, as the server's first slice does
- **WHEN** the board window opens
- **THEN** the window shows no web area and shows the text `The Kaban server at <address> doesn't serve the board yet.`

### Requirement: Explanation while the board cannot be shown
Instead of a web page, the window SHALL show which case applies (connecting; the server unreachable; not a Kaban server or address refused; no web app served), the waiting cards as in the menu bar item's menu, a `Try again` button and an `Open Settings` button. `Try again` SHALL check for the web app again at once.

Check: automated, through the window's accessibility tree.

#### Scenario: Server not running
- **GIVEN** nothing listens at the server address
- **WHEN** the board window opens
- **THEN** it shows `Can't reach the Kaban server at <address>.`, a `Try again` button and an `Open Settings` button

#### Scenario: Waiting cards without a web app
- **GIVEN** the stand-in has 2 waiting cards and answers `GET /` with 404
- **WHEN** the board window opens
- **THEN** it lists the 2 waiting cards with id, title and board name

#### Scenario: Web app appears
- **GIVEN** the window shows the no-web-app explanation
- **WHEN** the stand-in starts answering `GET /` with an HTML page and the owner presses `Try again`
- **THEN** the window shows the page within 2 seconds

### Requirement: Opening at a board
When the window is asked to show a board (from a banner or a menu entry), it SHALL load `/boards/<key>` on the server's address; otherwise it SHALL load `/`. If the window already shows a page of the server, it SHALL load the requested address in place.

Check: automated, by the stand-in's recorded requests and the window's web area.

#### Scenario: Board from the menu
- **GIVEN** the stand-in serves an HTML page for every path outside `/api/` and the window shows `/`
- **WHEN** the owner chooses a waiting card on board `beta` in the menu bar item's menu
- **THEN** the stand-in receives `GET /boards/beta` and the window shows that page

### Requirement: Other sites open in the default browser
A navigation in the window to an address whose scheme, host or port differs from the server's SHALL be cancelled. If its scheme is `http`, `https` or `mailto`, the address SHALL be opened with the system's default app for it; any other scheme SHALL be ignored.

Check: automated, through `window` log entries and the window's current address; that the default browser opens the address is manual.

#### Scenario: Link to another site
- **GIVEN** the window shows a stand-in page with a link to `https://example.org/`
- **WHEN** the owner clicks the link
- **THEN** a log entry `external https://example.org/` is written and the window still shows the stand-in page

#### Scenario: Same-origin link
- **GIVEN** the window shows a stand-in page with a link to `/boards/alpha`
- **WHEN** the owner clicks the link
- **THEN** the window shows `/boards/alpha` and no `external` entry is written

#### Scenario: Unknown scheme ignored
- **GIVEN** the window shows a stand-in page with a link to `ftp://example.org/`
- **WHEN** the owner clicks the link
- **THEN** a log entry `blocked ftp://example.org/` is written and nothing else opens

#### Scenario: Other port is another site
- **GIVEN** the window shows the stand-in's page on port A, which links to the same host on port B
- **WHEN** the owner clicks the link
- **THEN** a log entry `external http://127.0.0.1:<B>/` is written and the window still shows the page from port A

### Requirement: New-window requests
A request from the page to open a new window (a link with a target, or a script) SHALL NOT open a second window. A same-origin address SHALL be loaded in the board window; any other follows the rule for other sites.

Check: automated, through the app's windows and `window` log entries.

#### Scenario: New window to another site
- **GIVEN** the window shows a stand-in page with a link to `https://example.org/` that has `target="_blank"`
- **WHEN** the owner clicks the link
- **THEN** a log entry `external https://example.org/` is written and the app still has exactly one window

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
