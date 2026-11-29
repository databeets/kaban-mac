# dock-badge Specification

## Purpose

Shows on the app's Dock icon, at a glance and from anywhere, how many cards are waiting for the owner and whether the app is connected to the server, and lets him open the board from there.

## Requirements

### Requirement: Badge shows the count
While connected, the app SHALL set the Dock badge to the count of waiting cards, written as a plain decimal number, whenever the count is above zero, and to no badge when it is zero, within 2 seconds of the count changing. Scenarios reading the Dock tile assume Kaban's badge setting is on.

Check: automated through `badge` log entries; that the Dock tile shows the same badge is manual (a person or a screenshot), unless the Dock's accessibility tree is found to expose it (design, decision 15).

#### Scenario: Count on the badge
- **GIVEN** the stand-in has 3 waiting cards
- **WHEN** the app connects
- **THEN** a log entry `badge 3` is written and the Dock icon shows the badge `3`

#### Scenario: Badge follows a move
- **GIVEN** the app is connected with 3 waiting
- **WHEN** one waiting card is moved to `archive`
- **THEN** within 2 seconds a log entry `badge 2` is written and the Dock icon shows `2`

#### Scenario: No badge at zero
- **GIVEN** the app is connected with 1 waiting
- **WHEN** that card is moved to `implement`
- **THEN** a log entry `badge none` is written and the Dock icon has no badge

#### Scenario: Large count
- **GIVEN** the stand-in has 1234 waiting cards
- **WHEN** the app connects
- **THEN** a log entry `badge 1234` is written

### Requirement: No badge without a current count
The Dock icon SHALL carry no badge from launch until the first successful full read, and from 10 seconds after the connection is lost until the next successful full read. During the first 10 seconds after a loss it SHALL keep the last badge, so a server restart does not make it flicker.

Check: automated through `badge` log entries; the Dock tile itself is manual as above.

#### Scenario: Unreachable at launch
- **GIVEN** nothing listens at the server address
- **WHEN** the app is launched
- **THEN** no `badge` entry other than `badge none` is written and the Dock icon has no badge

#### Scenario: Short restart keeps the badge
- **GIVEN** the app is connected with 2 waiting
- **WHEN** the stand-in stops and is answering again 4 seconds later with the same cards
- **THEN** no `badge none` entry is written

#### Scenario: Long outage removes the badge
- **GIVEN** the app is connected with 2 waiting
- **WHEN** the stand-in stops and stays stopped
- **THEN** between 10 and 12 seconds after the loss a `badge none` entry is written, and once the stand-in answers again and the app has reconnected, `badge 2` is written

### Requirement: Dock icon while connected
While the app runs and is not in the not-connected state, its Dock icon SHALL be the white-background version of the logo, whatever the system's appearance and icon style settings are, and SHALL carry the badge as above. The app SHALL log `icon connected` each time it shows this version.

Check: automated through `badge` log entries; that the Dock tile shows the white version is manual (a person or a screenshot).

#### Scenario: Connected icon
- **GIVEN** the stand-in has 3 waiting cards
- **WHEN** the app is launched and connects
- **THEN** the log has `icon connected` and `badge 3`, and the Dock shows the white-background icon with the badge `3`

#### Scenario: Dark appearance does not change it
- **GIVEN** the app is connected, and the Mac's appearance and icon style are set to Dark in System Settings
- **WHEN** a person looks at the Dock
- **THEN** Kaban's icon is still the white-background version

### Requirement: Dock icon while not connected
When the app enters the not-connected state (10 seconds without a successful connection since launch or a loss, or at once when the address is not Kaban, is refused or has no overview), the Dock icon SHALL switch to the black-background version of the logo with no badge, within 2 seconds, and SHALL log `icon not-connected` and `badge none`.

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

### Requirement: Back to connected
When the connection returns after the not-connected state, the Dock icon SHALL switch back to the white-background version and the badge SHALL reappear with the current count, both within 2 seconds of the first successful full read, logged as `icon connected` and `badge <n>` (or `badge none` at zero).

Check: automated through `badge` log entries; the Dock tile itself is manual.

#### Scenario: Server comes back
- **GIVEN** the app shows the black icon after the stand-in stopped, and the stand-in's cards changed while it was stopped so that 4 are waiting
- **WHEN** the stand-in answers again and the app reconnects
- **THEN** the log has `icon connected` followed by `badge 4`, and the Dock shows the white-background icon with the badge `4`

#### Scenario: Back with nothing waiting
- **GIVEN** the app shows the black icon and the stand-in now has no waiting cards
- **WHEN** the app reconnects
- **THEN** the log has `icon connected` and the Dock shows the white-background icon with no badge

### Requirement: Dock icon when the app is not running
The app bundle's own icon SHALL be the white-background version in every appearance the app supplies, so that the Dock shows that version, without a badge, when the app is not running or has just quit.

Check: manual (a person or a screenshot).

#### Scenario: After quitting while disconnected
- **GIVEN** Kaban is kept in the Dock and shows the black icon because the server is stopped
- **WHEN** the owner quits Kaban
- **THEN** its Dock item shows the white-background icon without a badge

### Requirement: Badge needs the notification badge setting
The app SHALL set the badge and write `badge` entries whatever the permission. The Dock draws it only while Kaban's notification badge setting is on, so with notifications refused or that setting off there is no Dock badge; the icon SHALL still show the connection in white or black, and settings SHALL say why the count is missing.

Check: manual, since a person sets the badge setting; the log entries are then read automatically.

#### Scenario: Badge setting on
- **GIVEN** Kaban's notifications are allowed and the log's last `permission` entry has `badge=enabled`
- **WHEN** the app is connected with 2 waiting
- **THEN** the log has `badge 2` and the Dock icon shows the badge `2`

#### Scenario: Notifications refused
- **GIVEN** the owner has refused Kaban's notifications, and the log's last `permission` entry has `authorization=denied`
- **WHEN** the app is connected with 2 waiting
- **THEN** the log has `badge 2`, the Dock shows the white-background icon with no badge, and settings read `Dock badges are turned off for Kaban in System Settings`

#### Scenario: Badge turned off in System Settings
- **GIVEN** Kaban's notifications are allowed and the Dock shows the badge `2`
- **WHEN** a person turns off Badge application icon for Kaban in System Settings › Notifications and then brings Kaban to the front or launches it
- **THEN** a `permission` entry with `badge=disabled` is written, the Dock no longer shows the badge, and settings read `Dock badges are turned off for Kaban in System Settings`

### Requirement: Clicking the Dock icon
Clicking the app's Dock icon while the app is running SHALL show the board window, opening it at `/` if it is closed, and bring the app to the front. If the window is already open it SHALL be brought forward without reloading.

Check: manual (a person clicks the Dock icon), unless UI tests can click the app's Dock item through the Dock's accessibility tree (design, decision 15).

#### Scenario: Window closed
- **GIVEN** the app is running and its board window is closed
- **WHEN** the owner clicks Kaban's Dock icon
- **THEN** the board window opens and the stand-in receives `GET /`

#### Scenario: Window open behind other apps
- **GIVEN** the board window is open showing a page and another app is in front
- **WHEN** the owner clicks Kaban's Dock icon
- **THEN** the board window comes to the front and the stand-in receives no new request for `/` or for any path outside `/api/`
