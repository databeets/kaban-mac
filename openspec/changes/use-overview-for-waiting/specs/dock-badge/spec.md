# Spec Delta

## MODIFIED Requirements

### Requirement: Dock icon while not connected
When the app enters the not-connected state (10 seconds without a successful connection since launch or since a loss, or at once when the address is not Kaban, is refused, or is a Kaban server too old to have the overview), the Dock icon SHALL switch to the black-background version of the logo with no badge, within 2 seconds, and SHALL log `icon not-connected` and `badge none`.

Check: automated through `badge` log entries; that the Dock tile shows the black version is manual (a person or a screenshot).

#### Scenario: Server goes away
- **GIVEN** the app is connected with 2 waiting and shows the white icon
- **WHEN** the stand-in stops and stays stopped
- **THEN** between 10 and 12 seconds after the loss the log has `icon not-connected` and `badge none`, and the Dock shows the black-background icon without a badge

#### Scenario: Unreachable from launch
- **GIVEN** nothing listens at the server address
- **WHEN** the app is launched
- **THEN** between 10 and 12 seconds after launch the log has `icon not-connected`, and the Dock shows the black-background icon without a badge

#### Scenario: Not a Kaban server
- **GIVEN** the stand-in answers the stream normally and the overview request with 200 and `text/html`
- **WHEN** the app connects
- **THEN** within 2 seconds of that answer the log has `icon not-connected`

#### Scenario: Server too old
- **GIVEN** the stand-in answers the stream normally and the overview request with 404 and a JSON `error` body, and its card lists hold cards in `approve`
- **WHEN** the app connects
- **THEN** within 2 seconds of that answer the log has `icon not-connected` and `badge none`, no other `badge` entry is written, and the Dock shows the black-background icon without a badge

#### Scenario: Server goes away while Kaban is in the background
- **GIVEN** the app is connected with 2 waiting, its board window is closed, and another app has been in front for 2 minutes
- **WHEN** the stand-in stops and stays stopped, and Kaban is not brought to the front
- **THEN** between 10 and 12 seconds after the loss the log has `icon not-connected` and `badge none`

#### Scenario: Short server error keeps the white icon
- **GIVEN** the app is connected with 2 waiting and shows the white icon
- **WHEN** the stand-in closes the stream and answers every request with 503 for 4 seconds, then answers normally again
- **THEN** no `icon not-connected` and no `badge none` entry is written

#### Scenario: Short restart keeps the white icon
- **GIVEN** the app is connected and shows the white icon
- **WHEN** the stand-in stops and is answering again 4 seconds later
- **THEN** no `icon not-connected` entry is written
