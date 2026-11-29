# Spec Delta

## MODIFIED Requirements

### Requirement: Status line
The status line SHALL read `Connected to <address> · N waiting` while connected, `Connecting to <address>…` while trying, and `Not connected: ` followed by the reason (`can't reach <address>`, `<address> is not a Kaban server`, `the server at <address> refused this address`, or `the Kaban server at <address> is too old for this app`) otherwise. It SHALL change within 1 second of the state changing.

Check: automated, through the settings window's accessibility tree.

#### Scenario: Connected status
- **GIVEN** the stand-in has 3 waiting cards
- **WHEN** the app has connected
- **THEN** the status line reads `Connected to http://127.0.0.1:<port> · 3 waiting`

#### Scenario: Unreachable status
- **GIVEN** nothing listens at `http://127.0.0.1:4999`
- **WHEN** the app is launched with that address and has tried for 15 seconds
- **THEN** the status line reads `Not connected: can't reach http://127.0.0.1:4999`

#### Scenario: Too old status
- **GIVEN** the stand-in listens at `http://127.0.0.1:4999`, opens its stream normally and answers the overview request with 404
- **WHEN** the app is launched with that address
- **THEN** within 2 seconds of the 404 the status line reads `Not connected: the Kaban server at http://127.0.0.1:4999 is too old for this app`
