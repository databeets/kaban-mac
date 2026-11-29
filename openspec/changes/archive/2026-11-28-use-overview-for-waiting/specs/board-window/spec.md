# Spec Delta

## MODIFIED Requirements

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

## ADDED Requirements

### Requirement: A listed card is read out with its board and lane
Each card in the explanation's list of waiting cards SHALL be one accessibility element whose text holds the card's id, its title, its board's name and its lane's name.

Check: automated, through the window's accessibility tree.

#### Scenario: List item names its board and lane
- **GIVEN** the stand-in answers `GET /` with 404, and its overview lists `doc-0002` titled `Pricing page draft` on `docs` with `board_name` `Document review` and `lane_name` `Awaiting decision`
- **WHEN** the board window opens
- **THEN** the accessible text of `doc-0002`'s list item contains `doc-0002`, `Pricing page draft`, `Document review` and `Awaiting decision`
