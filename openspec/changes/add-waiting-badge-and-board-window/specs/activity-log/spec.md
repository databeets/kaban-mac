# Spec Delta

## Purpose

Records what the app decides and does in the macOS unified log, in a fixed format, so that a verifier, or the owner, can see from outside the app what is not visible on screen or cannot be read from it automatically: the badge, banners and refused loads.

## ADDED Requirements

### Requirement: Where entries go
The app SHALL write its entries to the unified log with the subsystem equal to its bundle identifier and the categories `connection`, `waiting`, `badge`, `banner` and `window`, at the default level, with every field public, so that `log stream` and `log show` print them in full in a release build.

Check: automated, by reading `log stream --predicate 'subsystem == "<bundle id>"'` while a check runs.

#### Scenario: Entries visible in a release build
- **GIVEN** a release build of the app connects to the stand-in
- **WHEN** a verifier runs `log show --last 1m --predicate 'subsystem == "<bundle id>"'`
- **THEN** the output contains a `connection` entry `state connected http://127.0.0.1:<port>` with no `<private>` placeholder

### Requirement: Connection entries
In category `connection` the app SHALL write `state connecting <address>`, `state connected <address>` and `state not-connected <address> <reason>`, with reason `unreachable`, `not-kaban` or `refused`, at each change of state, and `override-ignored <name>` for an ignored override.

Check: automated, by reading the log.

#### Scenario: Lost and found
- **GIVEN** the app is connected to the stand-in at `<address>`
- **WHEN** the stand-in stops for 15 seconds and then answers again
- **THEN** the log has, in order, `state connecting <address>`, `state not-connected <address> unreachable`, `state connecting <address>` and `state connected <address>`

### Requirement: Waiting entries
In category `waiting` the app SHALL write `count <n>` each time the count changes, and `reread <reason>` at the start of each full read, with reason `connect`, `new-board` or `periodic`.

Check: automated, by reading the log.

#### Scenario: Count entries
- **GIVEN** the app is connected with 0 waiting
- **WHEN** a card is moved to `approve` and then to `implement`
- **THEN** the log has `count 1` followed by `count 0`

### Requirement: Badge entries
In category `badge` the app SHALL write `badge <n>` or `badge none` each time it changes the Dock badge, and `icon connected` or `icon not-connected` each time it changes the Dock icon, and only then.

Check: automated, by reading the log.

#### Scenario: One entry per change
- **GIVEN** the app is connected with 1 waiting
- **WHEN** the same move event for another card entering `verify` arrives twice
- **THEN** exactly one `badge 2` entry is written

#### Scenario: One icon entry per change
- **GIVEN** the app is in the not-connected state and has logged `icon not-connected`
- **WHEN** the stand-in keeps refusing connections for another 30 seconds
- **THEN** no further `icon` entry is written

### Requirement: Banner entries
In category `banner` the app SHALL write `posted <board>/<card>`, `posted-summary <n>`, `withdrawn <board>/<card>`, and `skipped <board>/<card> <reason>` with reason `off` or `not-allowed`, each when it happens.

Check: automated, by reading the log.

#### Scenario: Posted then withdrawn
- **GIVEN** banners are on and allowed and the app is connected
- **WHEN** card `task-0005` on `alpha` is moved to `needs-input` and then to `implement`
- **THEN** the log has `posted alpha/task-0005` followed by `withdrawn alpha/task-0005`

### Requirement: Window entries
In category `window` the app SHALL write `load <url>` for each page it loads, `explain <case>` with case `connecting`, `unreachable`, `not-kaban`, `refused`, `no-web-app` or `stopped` when it shows an explanation, `external <url>` for an address handed to the default app, and `blocked <url>` for a navigation it refused and did not hand on.

Check: automated, by reading the log.

#### Scenario: Explanation logged
- **GIVEN** the stand-in answers `GET /` with 404
- **WHEN** the board window opens
- **THEN** the log has `explain no-web-app`

### Requirement: No card content in the log
Log entries SHALL contain only board keys, card ids, lanes, counts, addresses and the fixed words above; never a card's title, body or any other field, and never a board's name.

Check: automated, by searching the log for the stand-in's titles and board names.

#### Scenario: Titles stay out
- **GIVEN** the stand-in's cards have titles containing the word `zebracorn` and its board is named `Zebracorn board`
- **WHEN** the app connects, a card moves to `needs-input`, and the menu and board window are shown
- **THEN** no entry from the app's subsystem contains `zebracorn` in any letter case
