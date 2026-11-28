# Spec Delta

## MODIFIED Requirements

### Requirement: Waiting list in the explanation
The explanation's list of waiting cards SHALL be headed `Waiting for you` while connected and SHALL show the cards as the menu bar item's menu does: at most ten, each as `<id>  <title>` with `<board name> · <lane name>` beside it, then `and N more`; each card's list item SHALL be one accessibility element whose text holds the id, the title, the board's name and the lane's name. While not connected, it SHALL keep the last known cards, headed `Last known: N waiting (not connected)`. Before the first successful full read since launch or an address change, it SHALL show no list.

Check: automated, through the window's accessibility tree.

#### Scenario: Connected list
- **GIVEN** the stand-in has 2 waiting cards and answers `GET /` with 404
- **WHEN** the board window opens
- **THEN** the list is headed `Waiting for you` and holds the 2 cards

#### Scenario: Cards of two workflows in the list
- **GIVEN** the stand-in answers `GET /` with 404, and its overview lists `task-0003` on `alpha` with `board_name` `Alpha project` and `lane_name` `Approve`, and `doc-0002` on `docs` with `board_name` `Document review` and `lane_name` `Awaiting decision`
- **WHEN** the board window opens
- **THEN** the list holds `task-0003` with `Alpha project · Approve` and `doc-0002` with `Document review · Awaiting decision`
- **AND** the accessible text of `doc-0002`'s list item contains `doc-0002`, its title, `Document review` and `Awaiting decision`

#### Scenario: Last known list
- **GIVEN** the window shows the no-web-app explanation with 2 waiting cards
- **WHEN** the stand-in stops and 12 seconds pass
- **THEN** the window shows `Can't reach the Kaban server at <address>.` and the list, headed `Last known: 2 waiting (not connected)`, still holds the 2 cards

#### Scenario: Never connected
- **GIVEN** nothing listens at the server address
- **WHEN** the app is launched and the board window opens
- **THEN** the explanation shows no list of waiting cards
