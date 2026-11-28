# Spec Delta

## Purpose

Tells the owner, with a notification banner, when an agent has newly stopped to wait for his answer, without interrupting him for his gates or for questions he already knows about.

## ADDED Requirements

### Requirement: Banner for a new question
When the app learns from an event that a card has entered `needs-input` from another lane, it SHALL post one notification for that card within 2 seconds, titled `Needs your answer`, with the board's name as subtitle and the card's id and title as text.

Check: automated through `banner` log entries; the banner's appearance and text on screen are manual (a person or a screenshot).

#### Scenario: Agent asks a question
- **GIVEN** the app is connected, banners are on and allowed, and card `task-0007` titled `Pick a database` on board `alpha` (name `Alpha project`) is in `implement`
- **WHEN** the card is moved to `needs-input`
- **THEN** within 2 seconds a log entry `posted alpha/task-0007` is written
- **AND** a banner appears with title `Needs your answer`, subtitle `Alpha project` and text `task-0007 Pick a database`

### Requirement: No banner for what is already known
The app SHALL NOT post a banner for a card that was already in `needs-input` at the first full read after launch or after a change of server address, nor for a card that enters `approve` or `verify`. A card that entered `needs-input` while the app was not running SHALL get no banner.

Check: automated through `banner` log entries (absence of `posted`).

#### Scenario: Question already there at launch
- **GIVEN** the stand-in has a card in `needs-input`, and banners are on and allowed
- **WHEN** the app is launched and connects
- **THEN** no `posted` entry is written for that card within 5 seconds of connecting

#### Scenario: Gates get no banner
- **GIVEN** the app is connected, and banners are on and allowed
- **WHEN** one card is moved to `approve` and another to `verify`
- **THEN** no `posted` entry is written, and the count rises by 2

#### Scenario: New server address
- **GIVEN** the app is connected to stand-in A, and stand-in B has 2 cards in `needs-input`
- **WHEN** the owner changes the server address to B's
- **THEN** no `posted` entry is written for B's cards

### Requirement: Questions that arrived during an outage
After a reconnect, the app SHALL post a banner for each card that the re-read finds in `needs-input` and that the app held in another lane, or did not hold, before the connection was lost. A card that entered and left `needs-input` during the outage SHALL get none.

Check: automated, with the stand-in moving cards while the stream is down, and `banner` log entries.

#### Scenario: Question asked while disconnected
- **GIVEN** the app is connected, banners are on and allowed, and card `task-0009` on `alpha` is in `implement`
- **WHEN** the stand-in stops answering, moves `task-0009` to `needs-input` without an event, and answers again 5 seconds later
- **THEN** after the reconnect a `posted alpha/task-0009` entry is written

#### Scenario: Question already known before the outage
- **GIVEN** card `task-0009` was in `needs-input` before the connection was lost and its banner was posted then
- **WHEN** the app reconnects and the re-read still shows it in `needs-input` at the same revision
- **THEN** no new `posted alpha/task-0009` entry is written

#### Scenario: Asked and answered during the outage
- **GIVEN** card `task-0009` on `alpha` is in `implement` and the app is connected
- **WHEN** during an outage the stand-in moves it to `needs-input` and then to `implement`, and the app reconnects
- **THEN** no `posted alpha/task-0009` entry is written

### Requirement: Many questions at once
When more than three cards newly enter `needs-input` within one second, or are found together by one re-read, the app SHALL post one summary banner, `N cards need your answer`, instead of one banner for each of them.

Check: automated through `banner` log entries; the summary's text on screen is manual.

#### Scenario: Four at once
- **GIVEN** the app is connected, and banners are on and allowed
- **WHEN** the stand-in moves four cards to `needs-input` within half a second
- **THEN** exactly one entry `posted-summary 4` is written and no `posted <board>/<card>` entry for those cards

#### Scenario: Three at once
- **GIVEN** the app is connected, and banners are on and allowed
- **WHEN** the stand-in moves three cards to `needs-input` within half a second
- **THEN** three `posted <board>/<card>` entries are written and no `posted-summary` entry

### Requirement: Banner removed when the question is answered
When a card leaves `needs-input`, the app SHALL remove that card's banner from Notification Centre. If the card enters `needs-input` again later, it SHALL get a new banner.

Check: automated through `withdrawn` and `posted` log entries; that the banner disappears from Notification Centre is manual.

#### Scenario: Answered
- **GIVEN** a banner was posted for `alpha/task-0007`
- **WHEN** the card is moved to `implement`
- **THEN** a log entry `withdrawn alpha/task-0007` is written and Notification Centre no longer lists the banner

#### Scenario: Asked again
- **GIVEN** card `alpha/task-0007` left `needs-input` after its banner was posted
- **WHEN** it is moved to `needs-input` again
- **THEN** a second `posted alpha/task-0007` entry is written

### Requirement: Clicking a banner
Clicking a card's banner SHALL bring the app to the front and show the board window at `/boards/<key>` for the card's board; clicking a summary banner SHALL show it at `/`.

Check: manual, since a check cannot reliably click a banner; a person clicks it and the stand-in's recorded requests are read.

#### Scenario: Open the question's board
- **GIVEN** the stand-in serves an HTML page for every path outside `/api/`, and a banner for a card on board `beta` is on screen
- **WHEN** the owner clicks it
- **THEN** the board window is in front and the stand-in receives `GET /boards/beta`

### Requirement: Banners switched off
While banners are switched off in settings, the app SHALL post no banners and SHALL log a `skipped <board>/<card> off` entry for each card that would have had one. Switching them on again SHALL NOT post banners for questions that arrived while they were off.

Check: automated through `banner` log entries.

#### Scenario: Off
- **GIVEN** the app is connected and banners are switched off
- **WHEN** a card on `alpha` is moved to `needs-input`
- **THEN** a `skipped alpha/<card> off` entry is written and no `posted` entry

### Requirement: Asking for permission
After the first successful connection, if banners are on and the system has never asked about Kaban's notifications, the app SHALL ask for permission to show alerts with sound. It SHALL ask again only when the owner turns banners on in settings while the system has still never asked.

Check: manual, since the system's permission prompt is a person's decision.

#### Scenario: First connection asks
- **GIVEN** a fresh install whose notification permission has never been asked
- **WHEN** the app connects for the first time
- **THEN** the system's prompt to allow notifications from Kaban appears

#### Scenario: No prompt before connecting
- **GIVEN** a fresh install and nothing listening at the server address
- **WHEN** the app is launched and runs for 30 seconds
- **THEN** no notification permission prompt appears

### Requirement: Living without permission
When notifications are not allowed, the app SHALL post no banners, SHALL log `skipped <board>/<card> not-allowed` for each card that would have had one, and SHALL keep the badge and the menu bar item working. Settings SHALL say that banners are not allowed and offer to open the system's notification settings.

Check: manual, since refusing the permission is a person's choice; after that the log entries are checked automatically.

#### Scenario: Refused
- **GIVEN** the owner refused Kaban's notifications
- **WHEN** a card is moved to `needs-input`
- **THEN** a `skipped <board>/<card> not-allowed` entry is written, the badge count rises by 1, and settings read `Banners are not allowed in System Settings` with an `Open System Settings` button
