# Spec Delta

## MODIFIED Requirements

### Requirement: Menu contents
The item's menu SHALL hold, in order: a heading `N waiting for you` or `Nothing waiting`; up to ten waiting cards in the order of the `waiting-cards` spec, each as `<id>  <title>` with `<board name> · <lane name>` under it; `and N more` when the count is above ten, N being the count less ten; the connection state, with `Try again` while not connected; `Open Board`; `Settings…`; `Quit Kaban`.

Check: automated, by reading the open menu's items in UI tests.

#### Scenario: Twelve waiting
- **GIVEN** the menu bar item is on and the app is connected with 12 waiting
- **WHEN** the owner opens the item's menu
- **THEN** the menu shows `12 waiting for you`, ten card entries, `and 2 more`, `Connected to <address>`, `Open Board`, `Settings…` and `Quit Kaban`, in that order

#### Scenario: Cards of two workflows
- **GIVEN** the menu bar item is on, and the stand-in's overview lists `task-0003` titled `Ship it` on board `alpha` (name `Alpha project`) in `approve` with `lane_name` `Approve`, and `doc-0002` titled `Pricing page draft` on board `docs` (name `Document review`) in `awaiting-decision` with `lane_name` `Awaiting decision`
- **WHEN** the owner opens the item's menu
- **THEN** the menu shows `2 waiting for you`, an entry `task-0003  Ship it` with `Alpha project · Approve`, and an entry `doc-0002  Pricing page draft` with `Document review · Awaiting decision`

#### Scenario: Not connected menu
- **GIVEN** the menu bar item is on, and the server address accepts connections but never answers, so the app is not connected
- **WHEN** the owner opens the item's menu
- **THEN** it shows the connection state `Not connected` with a `Try again` entry, and choosing `Try again` brings a new stream request to the server address within 1 second

#### Scenario: Server too old
- **GIVEN** the menu bar item is on, and since launch the stand-in has answered the overview request with 404 after opening its stream normally
- **WHEN** the owner opens the item's menu
- **THEN** the heading is `Not connected`, the menu has no card entries, it shows `Not connected: the Kaban server at <address> is too old for this app` with a `Try again` entry, and the item's accessible name is `Kaban, not connected`
