# Spec Delta

## MODIFIED Requirements

### Requirement: Menu contents
The item's menu SHALL hold, in order: a heading `N waiting for you` or `Nothing waiting`; up to ten waiting cards in the order of the `waiting-cards` spec, each one line: `<id>  <title>`, a space, an em dash (U+2014 EM DASH), a space, then `<board name> · <lane name>`; `and N more` when the count is above ten, N being the count less ten; the connection state, with `Try again` while not connected; `Open Board`; `Settings…`; `Quit Kaban`.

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
The accessible text of each waiting-card entry in the item's menu (its title, label or value, as assistive software reads the entry) SHALL hold the card's id, its title, its board's name and its lane's name, so that a person using VoiceOver hears the board and the lane with the card. A board or lane name shown only as a second visual line that accessibility does not report, as a heading above the entries or as a tooltip SHALL NOT count.

Check: automated, by reading the accessible text of the open menu's entries in UI tests.

#### Scenario: Entry names its board
- **GIVEN** the menu bar item is on and the app is connected with one waiting card, `task-0002` titled `Title two` on the board named `Alpha`, in a lane named `Approve`
- **WHEN** the owner opens the item's menu
- **THEN** the accessible text of that card's entry contains `task-0002`, `Title two`, `Alpha` and `Approve`

#### Scenario: Entry names a lane of another workflow
- **GIVEN** the menu bar item is on and the app is connected with one waiting card, `doc-0002` titled `Pricing page draft` on the board named `Document review`, in a lane named `Awaiting decision`
- **WHEN** the owner opens the item's menu
- **THEN** the accessible text of that card's entry contains `doc-0002`, `Pricing page draft`, `Document review` and `Awaiting decision`
