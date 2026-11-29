# question-banners Specification

## Purpose

Tells the owner, with a notification banner, when an agent has newly stopped to wait for his answer, without interrupting him for his gates or for questions he already knows about.

## Requirements

### Requirement: Banner for a new question
When the app learns from an event that a card has entered `needs-input` from another lane, it SHALL post one notification for that card within 2 seconds, titled `Needs your answer`, with the board's name as subtitle and the card's id and title as text.

Check: automated through `banner` log entries; the banner's appearance and text on screen are manual (a person or a screenshot).

#### Scenario: Agent asks a question
- **GIVEN** the app is connected, banners are on and allowed, and card `task-0007` titled `Pick a database` on board `alpha` (name `Alpha project`) is in `implement`
- **WHEN** the card is moved to `needs-input`
- **THEN** within 2 seconds a log entry `posted alpha/task-0007` is written
- **AND** a banner appears with title `Needs your answer`, subtitle `Alpha project` and text `task-0007 Pick a database`

### Requirement: No banner for what is already known
The app SHALL NOT post a banner for a card that the first full read after launch or after a change of server address lists in `needs-input`, unless an event received while that read was in flight moved it there, nor for a card entering `approve` or `verify`. A card that entered `needs-input` while the app was not running SHALL get no banner.

Check: automated through `banner` log entries (absence of `posted`).

#### Scenario: Question already there at launch
- **GIVEN** the stand-in has a card in `needs-input`, and banners are on and allowed
- **WHEN** the app is launched and connects
- **THEN** no `posted` entry is written for that card within 5 seconds of connecting

#### Scenario: Question during the first read
- **GIVEN** the app is launched, banners are on and allowed, and the stand-in delays its answer to `GET /api/v1/boards/alpha/cards` by 2 seconds
- **WHEN** during the delay the stand-in emits an event moving `task-0004` on `alpha` from `implement` to `needs-input` at revision 2, and the delayed answer lists it there at revision 2
- **THEN** a `posted alpha/task-0004` entry is written

#### Scenario: Gates get no banner
- **GIVEN** the app is connected, and banners are on and allowed
- **WHEN** one card is moved to `approve` and another to `verify`
- **THEN** no `posted` entry is written, and the count rises by 2

#### Scenario: New server address
- **GIVEN** the app is connected to stand-in A, and stand-in B has 2 cards in `needs-input`
- **WHEN** the owner changes the server address to B's
- **THEN** no `posted` entry is written for B's cards

### Requirement: Questions that arrived during an outage
After a reconnect, the app SHALL post a banner for each card the re-read lists in `needs-input`, unless before the loss the app held that card in `needs-input` at the same or a higher revision. So a question answered and asked again during the outage gets a new banner; one asked and answered during it gets none.

Check: automated, with the stand-in moving cards while the stream is down, and `banner` log entries.

#### Scenario: Question asked while disconnected
- **GIVEN** the app is connected, banners are on and allowed, and card `task-0009` on `alpha` is in `implement`
- **WHEN** the stand-in stops answering, moves `task-0009` to `needs-input` without an event, and answers again 5 seconds later
- **THEN** after the reconnect a `posted alpha/task-0009` entry is written

#### Scenario: Question already known before the outage
- **GIVEN** card `task-0009` was in `needs-input` before the connection was lost and its banner was posted then
- **WHEN** the app reconnects and the re-read still shows it in `needs-input` at the same revision
- **THEN** no new `posted alpha/task-0009` entry is written

#### Scenario: Answered and asked again during the outage
- **GIVEN** card `task-0009` on `alpha` was in `needs-input` at revision 3 before the connection was lost, and its banner was posted then
- **WHEN** during the outage the stand-in moves it to `implement` (revision 4) and back to `needs-input` (revision 5), and the app reconnects
- **THEN** a new `posted alpha/task-0009` entry is written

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
When a card leaves `needs-input`, or a full read no longer lists it, the app SHALL remove that card's banner from Notification Centre. If the card enters `needs-input` again later, it SHALL get a new banner.

Check: automated through `withdrawn` and `posted` log entries; that the banner disappears from Notification Centre is manual.

#### Scenario: Answered
- **GIVEN** a banner was posted for `alpha/task-0007`
- **WHEN** the card is moved to `implement`
- **THEN** a log entry `withdrawn alpha/task-0007` is written and Notification Centre no longer lists the banner

#### Scenario: Asked again
- **GIVEN** card `alpha/task-0007` left `needs-input` after its banner was posted
- **WHEN** it is moved to `needs-input` again
- **THEN** a second `posted alpha/task-0007` entry is written

#### Scenario: Card no longer listed
- **GIVEN** a banner was posted for `alpha/task-0007`
- **WHEN** the stand-in stops listing board `alpha` and the app reconnects
- **THEN** a log entry `withdrawn alpha/task-0007` is written

### Requirement: Leftover banners at launch
After the first complete full read following a launch, the app SHALL remove every banner left in Notification Centre by an earlier run whose card that read does not list in `needs-input`, and every summary banner left by an earlier run. Banners for cards still in `needs-input` SHALL stay and SHALL NOT be posted again.

Check: automated through `withdrawn` log entries; that Notification Centre no longer lists them is manual.

#### Scenario: Answered while the app was quit
- **GIVEN** a banner for `alpha/task-0007` was posted, the app was quit, and the stand-in then moved the card to `implement`
- **WHEN** the app is launched and connects
- **THEN** a log entry `withdrawn alpha/task-0007` is written

#### Scenario: Still waiting after a relaunch
- **GIVEN** a banner for `alpha/task-0008` was posted, the app was quit, and the card is still in `needs-input`
- **WHEN** the app is launched and connects
- **THEN** no `withdrawn alpha/task-0008` and no `posted alpha/task-0008` entry is written

### Requirement: Summary banner withdrawn
The app SHALL remove a summary banner once none of the cards it counted is still in `needs-input`, logging `withdrawn-summary`.

Check: automated through the log; Notification Centre itself is manual.

#### Scenario: All four answered
- **GIVEN** a summary banner was posted for four cards
- **WHEN** all four are moved out of `needs-input`
- **THEN** a log entry `withdrawn-summary` is written after the fourth move, and not before it

### Requirement: Banners cleared on an address change
When the server address is changed, the app SHALL remove every banner it has posted, logging `withdrawn-all`, before connecting to the new address. It SHALL then start no post for a card of the old server, even one waiting for its title or batch; a post handed to the system before the change and accepted after it SHALL be withdrawn at once (`posted`, then `withdrawn`).

Check: automated through the log; Notification Centre is manual; the race has no scenario (sub-second).

#### Scenario: Switch servers with open questions
- **GIVEN** banners were posted for two cards on stand-in A
- **WHEN** the owner changes the server address to stand-in B's
- **THEN** a log entry `withdrawn-all` is written before B receives its first request

#### Scenario: Question pending at the switch
- **GIVEN** the app is connected to stand-in A, banners are on and allowed, and A holds every `GET /api/v1/boards/alpha/cards` after the first one for 20 seconds
- **WHEN** A emits an event moving card `task-0042`, which the app has not seen, on `alpha` to `needs-input`, and 2 seconds later the owner changes the server address to stand-in B's
- **THEN** a `withdrawn-all` entry is written, no `posted alpha/task-0042` and no `posted-summary` entry is written after it within the next 20 seconds, and after those 20 seconds Notification Centre lists no Kaban banner for `task-0042`

### Requirement: Clicking a banner
Clicking a card's banner SHALL bring the app to the front and show the board window at `/boards/<key>` for the card's board; clicking a summary banner SHALL show it at `/`.

Check: manual, since a check cannot reliably click a banner; a person clicks it and the stand-in's recorded requests are read.

#### Scenario: Open the question's board
- **GIVEN** the stand-in serves an HTML page for every path outside `/api/`, and a banner for a card on board `beta` is on screen
- **WHEN** the owner clicks it
- **THEN** the board window is in front and the stand-in receives `GET /boards/beta`

### Requirement: Posted only when the system accepts
The app SHALL log `posted <board>/<card>` or `posted-summary <n>` only after the system has accepted the notification. When the system returns an error, it SHALL log `post-failed <board>/<card> <domain> <code>` or `post-failed-summary <domain> <code>` instead, and SHALL treat that card as having no banner.

Check: automated for accepted posts through the log; the failure path is manual, since a check cannot make the system refuse a post on demand.

#### Scenario: Accepted post
- **GIVEN** banners are on and allowed and the app is connected
- **WHEN** a card on `alpha` is moved to `needs-input`
- **THEN** exactly one `posted alpha/<card>` entry is written and no `post-failed` entry

#### Scenario: Refused post
- **GIVEN** the system refuses to add Kaban's notification (for example while its notification settings are being changed)
- **WHEN** a card on `alpha` is moved to `needs-input`
- **THEN** a `post-failed alpha/<card> <domain> <code>` entry is written and no `posted alpha/<card>` entry

### Requirement: Banners switched off
While banners are switched off in settings, the app SHALL post no banners and SHALL log a `skipped <board>/<card> off` entry for each card that would have had one. Switching them on again SHALL NOT post banners for questions that arrived while they were off.

Check: automated through `banner` log entries.

#### Scenario: Off
- **GIVEN** the app is connected and banners are switched off
- **WHEN** a card on `alpha` is moved to `needs-input`
- **THEN** a `skipped alpha/<card> off` entry is written and no `posted` entry

### Requirement: Asking for permission
After each successful connection, the app SHALL ask for alerts, sound and the badge together when the system has never asked about Kaban's notifications, or when Kaban is allowed but an earlier request left the badge out. It SHALL ask whether banners are switched on or off, since the Dock badge needs the permission; the switch only decides whether banners are posted.

Check: manual, since the prompt is a person's decision; the log entries are then read automatically.

#### Scenario: First connection asks
- **GIVEN** a fresh install whose notification permission has never been asked
- **WHEN** the app connects for the first time
- **THEN** the system's prompt to allow notifications from Kaban appears, and after the owner's answer the log has `permission-request alert+sound+badge granted` or `permission-request alert+sound+badge refused`

#### Scenario: Asks with banners off
- **GIVEN** a fresh install launched with `-showBanners NO`
- **WHEN** the app connects for the first time
- **THEN** the system's prompt to allow notifications from Kaban appears

#### Scenario: Asks again when the badge was left out
- **GIVEN** Kaban is allowed to send notifications, but the log's `permission` entry at launch has `badge=not-supported` because an earlier build asked for alerts and sound only
- **WHEN** the app connects
- **THEN** the log has `permission-request alert+sound+badge granted`, then a `permission` entry with `badge=enabled`, and the Dock shows the badge

#### Scenario: No prompt before connecting
- **GIVEN** a fresh install and nothing listening at the server address
- **WHEN** the app is launched and runs for 30 seconds
- **THEN** no notification permission prompt appears and no `permission-request` entry is written

### Requirement: No repeated request
Once the system has answered a request that included the badge, the app SHALL NOT ask again, on any later connection or launch.

Check: automated in any run where the owner has already answered, read through `permission` and `permission-request` log entries.

#### Scenario: No second request once answered
- **GIVEN** the owner has already allowed or refused notifications for alerts, sound and badge
- **WHEN** the app reconnects
- **THEN** no new `permission-request` entry is written

### Requirement: Living without permission
When notifications are not allowed, the app SHALL post no banners and SHALL log `skipped <board>/<card> not-allowed` for each card that would have had one. The count stays in the menu bar item and the status line, but not on the Dock (spec `dock-badge`). Settings SHALL say that banners and Dock badges are not allowed and offer to open the system's notification settings.

Check: manual, since refusing the permission is a person's choice; after that the log entries are checked automatically.

#### Scenario: Refused
- **GIVEN** the owner refused Kaban's notifications
- **WHEN** a card is moved to `needs-input`
- **THEN** a `skipped <board>/<card> not-allowed` entry is written, the status line's count rises by 1, the Dock shows no badge, and settings read `Banners are not allowed in System Settings` and `Dock badges are turned off for Kaban in System Settings` with an `Open System Settings` button
