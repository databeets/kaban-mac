# menu-bar-item Specification

## Purpose

Offers an optional, small menu bar item that repeats the count, lists the waiting cards and shows the connection state, as an extra view for an owner who wants it; the Dock badge stays the primary signal.

## Requirements

### Requirement: Optional item
The app SHALL show its menu bar item only while the setting "Show in menu bar" is on; it is off by default. Switching the setting SHALL add or remove the item at once, without relaunching.

Check: automated, through the system menu bar's accessibility tree in UI tests (design, decision 15).

#### Scenario: Off by default
- **GIVEN** a fresh install
- **WHEN** the app is launched
- **THEN** the menu bar has no item belonging to Kaban

#### Scenario: Switched on
- **GIVEN** the app is running with the menu bar item off
- **WHEN** the owner turns on "Show in menu bar" in settings
- **THEN** within 1 second a Kaban item is in the menu bar, and turning the setting off removes it within 1 second

### Requirement: Item label
The item SHALL show the Kaban mark, followed by the count when connected and the count is above zero. Its accessible name, the name assistive technology announces, SHALL be `Kaban, N waiting`, `Kaban, nothing waiting` or `Kaban, not connected`, whichever attribute carries it (description, or title when the description is empty).

Check: automated through the item's accessible name; the drawn mark and number are manual.

#### Scenario: Count in the label
- **GIVEN** the menu bar item is on and the app is connected with 3 waiting
- **WHEN** UI tests read the item
- **THEN** its accessible name is `Kaban, 3 waiting`, and the item shows the number `3` beside the mark

#### Scenario: Not connected
- **GIVEN** the menu bar item is on and nothing has answered at the server address for 10 seconds
- **WHEN** UI tests read the item
- **THEN** its accessible name is `Kaban, not connected`

### Requirement: Menu contents
The item's menu SHALL hold, in order: a heading `N waiting for you` or `Nothing waiting`; up to ten waiting cards in the order of the `waiting-cards` spec, each one line: `<id>  <title>`, an em dash (U+2014) between spaces, then `<board name> · <lane name>`; `and N more` when the count is above ten, N being the count less ten; the connection state, with `Try again` while not connected; `Open Board`; `Settings…`; `Quit Kaban`.

Check: automated, by reading the open menu's items in UI tests.

#### Scenario: Twelve waiting
- **GIVEN** the menu bar item is on and the app is connected with 12 waiting
- **WHEN** the owner opens the item's menu
- **THEN** the menu shows `12 waiting for you`, ten card entries, `and 2 more`, `Connected to <address>`, `Open Board`, `Settings…` and `Quit Kaban`, in that order

#### Scenario: Cards of two workflows
- **GIVEN** the menu bar item is on, and the stand-in's overview lists `task-0003` titled `Ship it` on board `alpha` with `board_name` `Alpha project` and `lane_name` `Approve`, and `doc-0002` titled `Pricing page draft` on board `docs` with `board_name` `Document review` and `lane_name` `Awaiting decision`
- **WHEN** the owner opens the item's menu
- **THEN** the menu shows `2 waiting for you`, an entry reading `task-0003  Ship it`, an em dash and `Alpha project · Approve`, and an entry reading `doc-0002  Pricing page draft`, an em dash and `Document review · Awaiting decision`

#### Scenario: Not connected menu
- **GIVEN** the menu bar item is on, and the server address accepts connections but never answers, so the app is not connected
- **WHEN** the owner opens the item's menu
- **THEN** it shows the connection state `Not connected` with a `Try again` entry, and choosing `Try again` brings a new stream request to the server address within 1 second

#### Scenario: Server too old
- **GIVEN** the menu bar item is on, and since launch the stand-in has answered the overview request with 404 after opening its stream normally
- **WHEN** the owner opens the item's menu
- **THEN** the heading is `Not connected`, the menu has no card entries, it shows `Not connected: the Kaban server at <address> is too old for this app` with a `Try again` entry, and the item's accessible name is `Kaban, not connected`

### Requirement: A waiting card is read out with its board
The accessible text of each waiting-card entry in the item's menu (its title, label or value, as assistive software reads the entry) SHALL hold the card's id, title, board's name and lane's name, so that a person using VoiceOver hears where the card waits. A name shown only as a second visual line that accessibility does not report, a heading above the entries or a tooltip SHALL NOT count.

Check: automated, by reading the accessible text of the open menu's entries in UI tests.

#### Scenario: Entry names its board
- **GIVEN** the menu bar item is on and the app is connected with one waiting card, `task-0002` titled `Title two` on the board named `Alpha`, in a lane named `Approve`
- **WHEN** the owner opens the item's menu
- **THEN** the accessible text of that card's entry contains `task-0002`, `Title two`, `Alpha` and `Approve`

#### Scenario: Entry names a lane of another workflow
- **GIVEN** the menu bar item is on and the app is connected with one waiting card, `doc-0002` titled `Pricing page draft` on the board named `Document review`, in a lane named `Awaiting decision`
- **WHEN** the owner opens the item's menu
- **THEN** the accessible text of that card's entry contains `doc-0002`, `Pricing page draft`, `Document review` and `Awaiting decision`

### Requirement: Last known cards while not connected
While not connected, the menu SHALL keep the last known waiting cards, under the heading `Last known: N waiting (not connected)` in place of `N waiting for you`, and their entries SHALL still open their boards. Before the first successful full read since launch or an address change, the heading SHALL be `Not connected` with no card entries.

Check: automated, by reading the open menu in UI tests.

#### Scenario: Server stops
- **GIVEN** the menu bar item is on and the app is connected with 3 waiting
- **WHEN** the stand-in stops and 12 seconds pass, and the owner opens the menu
- **THEN** the heading is `Last known: 3 waiting (not connected)`, the 3 card entries are still listed, and the item's accessible name is `Kaban, not connected`

#### Scenario: Never connected
- **GIVEN** the menu bar item is on and nothing listens at the server address
- **WHEN** the owner opens the menu
- **THEN** the heading is `Not connected` and the menu has no card entries

### Requirement: Menu actions
Choosing a card entry SHALL show the board window at `/boards/<key>` for that card's board. Choosing `and N more` or `Open Board` SHALL show it at `/`. `Settings…` SHALL open the settings window and `Quit Kaban` SHALL quit the app.

Check: automated, through UI tests choosing entries and the stand-in's recorded requests.

#### Scenario: Open a card's board
- **GIVEN** the menu bar item is on, the stand-in serves an HTML page for every path outside `/api/`, and a waiting card is on board `beta`
- **WHEN** the owner chooses that card in the menu
- **THEN** the board window is in front and the stand-in receives `GET /boards/beta`

#### Scenario: Quit from the menu
- **GIVEN** the menu bar item is on
- **WHEN** the owner chooses `Quit Kaban`
- **THEN** the app's process ends and the stand-in sees its stream closed
