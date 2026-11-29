# activity-log Specification

## Purpose

Records what the app decides and does in the macOS unified log, in a fixed format, so that a verifier, or the owner, can see from outside the app what is not visible on screen or cannot be read from it automatically: the badge, banners and refused loads.

## Requirements

### Requirement: Where entries go
The app SHALL write its entries to the unified log with the subsystem equal to its bundle identifier and the categories `connection`, `waiting`, `badge`, `banner`, `window` and `login`, at the default level, with every field public, so that `log stream` and `log show` print them in full in a release build.

Check: automated, by reading `log stream --predicate 'subsystem == "<bundle id>"'` while a check runs.

#### Scenario: Entries visible in a release build
- **GIVEN** a release build of the app connects to the stand-in
- **WHEN** a verifier runs `log show --last 1m --predicate 'subsystem == "<bundle id>"'`
- **THEN** the output contains a `connection` entry `state connected http://127.0.0.1:<port>` with no `<private>` placeholder

### Requirement: Connection entries
In category `connection` the app SHALL write `state connecting <address>`, `state connected <address>` and `state not-connected <address> <reason>`, with reason `unreachable`, `not-kaban`, `refused` or `too-old`, at each change of state or reason; `stream-line-too-long <address>` for a stream line over the limit; `stream-silent <address>` for a stream that fell silent; and `override-ignored <name>` for an ignored override.

Check: automated, by reading the log.

#### Scenario: Lost and found
- **GIVEN** the app is connected to the stand-in at `<address>`
- **WHEN** the stand-in stops for 15 seconds and then answers again
- **THEN** the log has, in order, `state connecting <address>`, `state not-connected <address> unreachable` and `state connected <address>`, with no other `state` entry between them

#### Scenario: Too old logged once
- **GIVEN** the stand-in opens its stream normally and answers every overview request with 404
- **WHEN** the app is launched pointed at it and runs for 40 seconds
- **THEN** the log has exactly one `state not-connected <address> too-old` entry and no `state not-connected <address> not-kaban` entry

#### Scenario: Silent stream logged
- **GIVEN** the app is connected and the stand-in has sent `stream.ping` messages
- **WHEN** the stand-in sends nothing more for 20 seconds, keeping the connection open
- **THEN** the log has exactly one `stream-silent <address>` entry, before the next `state` entry

### Requirement: Waiting entries
In category `waiting` the app SHALL write `count <n>` each time the count changes, and `reread <reason>` at the start of each full read, with reason `connect` (the first read of a connection attempt), `event` (a read an event called for) or `periodic` (the read 60 seconds after the last).

Check: automated, by reading the log.

#### Scenario: Count entries
- **GIVEN** the app is connected with 0 waiting
- **WHEN** a card is moved to `approve` and then, after the count has changed, to `implement`
- **THEN** the log has `count 1` followed by `count 0`

#### Scenario: Reread reasons
- **GIVEN** the stand-in has one board and no events have been sent
- **WHEN** the app connects, the stand-in then sends one event, and 65 seconds pass without another
- **THEN** the log has, in order, `reread connect`, `reread event` and `reread periodic`, and no `reread new-board` entry

### Requirement: Badge entries
In category `badge` the app SHALL write `badge <n>` (`badge none` at zero) at each change of the count while not in the not-connected state; `badge none` on entering that state, even if no badge was shown; `badge <n>` or `badge none` on leaving it; and `icon connected` or `icon not-connected` at each change of the Dock icon. It SHALL write no other `badge` entries.

Check: automated, by reading the log.

#### Scenario: One entry per change
- **GIVEN** the app is connected with 1 waiting
- **WHEN** the same move event for another card entering `verify` arrives twice
- **THEN** exactly one `badge 2` entry is written

#### Scenario: Entering not connected with nothing waiting
- **GIVEN** the app is connected with 0 waiting, so no badge is shown
- **WHEN** the stand-in stops and 12 seconds pass
- **THEN** the log has `icon not-connected` and `badge none`

#### Scenario: Leaving not connected
- **GIVEN** the app is not connected after having counted 2 waiting, and the stand-in still has those 2
- **WHEN** the stand-in answers again and the app reconnects
- **THEN** the log has `icon connected` and `badge 2`

#### Scenario: One icon entry per change
- **GIVEN** the app is in the not-connected state and has logged `icon not-connected`
- **WHEN** the stand-in keeps refusing connections for another 30 seconds
- **THEN** no further `icon` entry is written

### Requirement: Banner entries
In category `banner` the app SHALL write `posted <board>/<card>` and `posted-summary <n>` once the system has accepted the post (failures: "Failure entries"), `withdrawn <board>/<card>`, `withdrawn-summary`, `withdrawn-all`, and `skipped <board>/<card> <reason>` with reason `off` or `not-allowed`.

Check: automated, by reading the log.

#### Scenario: Posted then withdrawn
- **GIVEN** banners are on and allowed and the app is connected
- **WHEN** card `task-0005` on `alpha` is moved to `needs-input` and then to `implement`
- **THEN** the log has `posted alpha/task-0005` followed by `withdrawn alpha/task-0005`

### Requirement: Permission entries
In category `banner` the app SHALL write `permission authorization=<a> alert=<s> sound=<s> badge=<s>` when the system's answer differs from the last one logged (`<a>`: `not-asked`, `denied`, `authorized`, `provisional` or `ephemeral`; `<s>`: `enabled`, `disabled` or `not-supported`), and per answered request `permission-request alert+sound+badge granted` or `refused` (errors: "Failure entries").

Check: automated, by reading the log.

#### Scenario: Permission at launch
- **WHEN** a UI test launches the app
- **THEN** within 2 seconds the log has one `permission authorization=… alert=… sound=… badge=…` entry with a value from each list

#### Scenario: Unchanged answer is not repeated
- **GIVEN** the app has logged a `permission` entry
- **WHEN** a UI test brings the app to the front three times without the system's answer changing
- **THEN** no further `permission` entry is written

### Requirement: Failure entries
In category `banner` the app SHALL write `post-failed <board>/<card> <domain> <code>` or `post-failed-summary <domain> <code>` when the system does not accept a post, and `permission-request failed <domain> <code>` when a permission request ends in an error, with the error's domain and code.

Check: manual, since a check cannot make the system refuse a post or a request on demand; the formats are also covered by unit tests (task 10.3).

#### Scenario: Summary post refused
- **GIVEN** banners are on and allowed, and the system refuses Kaban's notifications at that moment
- **WHEN** four cards are moved to `needs-input` within half a second
- **THEN** a `post-failed-summary <domain> <code>` entry is written and no `posted-summary` entry

#### Scenario: Permission request fails
- **GIVEN** the system cannot answer a permission request (for example while Notification settings are being reset)
- **WHEN** the app asks for permission after connecting
- **THEN** a `permission-request failed <domain> <code>` entry is written and no `permission-request … granted` or `refused` entry for that request

### Requirement: Window entries
In category `window` the app SHALL write `load <url>` for each page it loads, `explain <case>` with case `connecting`, `unreachable`, `not-kaban`, `refused`, `no-web-app` or `stopped` each time the window comes to show that explanation (once per opening for `connecting`; `stopped` every time), `external <url>` for an address handed to the default app, and `blocked <url>` for a navigation it refused and did not hand on.

Check: automated, by reading the log.

#### Scenario: Explanation logged
- **GIVEN** the stand-in answers `GET /` with 404
- **WHEN** the board window opens
- **THEN** the log has `explain no-web-app`

#### Scenario: One entry per explanation shown
- **GIVEN** the board window is closed and the stand-in answers `GET /` with 404
- **WHEN** the owner opens the board window and then presses `Try again` twice
- **THEN** after the opening the log has exactly one `explain connecting` entry followed by exactly one `explain no-web-app` entry

### Requirement: Addresses on the server keep their path
A `<url>` on the configured server (scheme `http`, the same host in any letter case, the same port, a port left out counting as 80) SHALL be logged as `http://<host>` with the host in lower case, then `:<port>` when the address names one, then its path as it is, and never with its query string, fragment, user name or password.

Check: automated, by reading the log while the window shows stand-in pages with such links.

#### Scenario: Query and fragment left out
- **GIVEN** the window shows a stand-in page with a link to `/boards/alpha?q=zebracorn#zebracorn`
- **WHEN** the owner clicks the link
- **THEN** the log has `load http://127.0.0.1:<port>/boards/alpha`, and no entry contains `zebracorn` or `?`

### Requirement: Other sites' addresses without their path
Any other `<url>` with scheme `http` or `https` SHALL be logged as `<scheme>://<host>`, scheme and host in lower case, then `:<port>` when the address names one, with nothing after it, not even `/`, and never with a user name or password.

Check: automated, by reading the log while the window shows stand-in pages with such links.

#### Scenario: Another site's path left out
- **GIVEN** the window shows a stand-in page with a link to `https://example.org/zebracorn-title/page?q=zebracorn#zebracorn`
- **WHEN** the owner clicks the link
- **THEN** the log has `external https://example.org`, and no entry contains `zebracorn` or `?`

#### Scenario: Another port of the same host
- **GIVEN** the window shows the stand-in's page on port A, with a link to `http://127.0.0.1:<B>/zebracorn` where nothing listens on port B
- **WHEN** the owner clicks the link
- **THEN** the log has `external http://127.0.0.1:<B>`, and no entry contains `zebracorn`

#### Scenario: Letter case of another site
- **GIVEN** the window shows a stand-in page with a link to `HTTPS://Example.ORG/Zebracorn`
- **WHEN** the owner clicks the link
- **THEN** the log has `external https://example.org`, and no entry contains `zebracorn` in any letter case

#### Scenario: Credentials left out
- **GIVEN** the window shows a stand-in page with a link to `https://zebracorn:zebracorn@example.org/`
- **WHEN** the owner clicks the link
- **THEN** the log has `external https://example.org`, and no entry contains `zebracorn` or `@`

### Requirement: Other schemes as the scheme only
A `<url>` whose scheme is neither `http` nor `https` SHALL be logged as its scheme in lower case and a colon only, for example `blocked data:`, `blocked ftp:` or `external mailto:`.

Check: automated, by reading the log while the window shows stand-in pages with such links.

#### Scenario: Other schemes as the scheme only
- **GIVEN** the window shows a stand-in page with a link to `mailto:zebracorn@example.org?subject=zebracorn`
- **WHEN** the owner clicks the link
- **THEN** the log has `external mailto:`, and no entry contains `zebracorn`

### Requirement: No card content in the log
Log entries SHALL contain only board keys, card ids, lanes, counts, addresses and the fixed words above; never a card's title, body or any other field, and never a board's name.

Check: automated, by searching the log for the stand-in's titles and board names.

#### Scenario: Titles stay out
- **GIVEN** the stand-in's cards have titles containing the word `zebracorn` and its board is named `Zebracorn board`
- **WHEN** the app connects, a card moves to `needs-input`, and the menu and board window are shown
- **THEN** no entry from the app's subsystem contains `zebracorn` in any letter case

### Requirement: Login entries
In category `login` the app SHALL write `launched at-login` or `launched by-person` at every launch; `login-item <status>` with status `enabled`, `not-registered`, `requires-approval` or `not-found` (when: "When login-item entries are written"); and `login-item refused <code>` when macOS refuses a registration.

Check: automated, by reading the log.

#### Scenario: Launch by the person
- **WHEN** a UI test launches the app
- **THEN** the log has `launched by-person` within 2 seconds of launch

### Requirement: When login-item entries are written
After each registration or removal the app asks macOS for on the person's click, it SHALL write one `login-item <status>` entry with the status read then, even if unchanged. Any other read of the status (settings window shown, Kaban made active with it open, the read before acting on a click) SHALL write one only when the status differs from the last such entry since launch; the first read after launch always does.

Check: automated, by reading the log.

#### Scenario: Unchanged login status is not repeated
- **GIVEN** the app has been launched, the settings window has been shown once, and one `login-item <status>` entry has been written since the launch
- **WHEN** a UI test closes and shows the settings window three times, and brings another app and then Kaban to the front three times with the settings window open, without `Open at Login` changing
- **THEN** no further `login-item` entry is written

#### Scenario: Each click logs its result
- **GIVEN** the settings window is open and `Open at Login` is off
- **WHEN** the owner turns it on and then off
- **THEN** the log has `login-item enabled` followed by `login-item not-registered`, one entry for each click
