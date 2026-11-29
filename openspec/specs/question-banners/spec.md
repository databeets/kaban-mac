# question-banners Specification

## Purpose

Tells the owner, with a notification banner, when an agent has newly stopped to wait for his answer, without interrupting him for his gates or for questions he already knows about.

## Requirements

### Requirement: Banner for a new question
When an applied answer shows an ask the app did not hold as asking in the answer before it, the app SHALL post one notification for that card within 2 seconds of receiving the event that called for the read, titled `Needs your answer`, with the board's name as subtitle and the card's id and title as text.

Check: automated through `banner` log entries; the banner's appearance and text on screen are manual (a person or a screenshot).

#### Scenario: Agent asks a question
- **GIVEN** the app is connected, banners are on and allowed, and card `task-0007` titled `Pick a database` on board `alpha` (name `Alpha project`) is in `implement`
- **WHEN** the card is moved to `needs-input`
- **THEN** within 2 seconds a log entry `posted alpha/task-0007` is written
- **AND** a banner appears with title `Needs your answer`, subtitle `Alpha project` and text `task-0007 Pick a database`

#### Scenario: Question on a card in Approve
- **GIVEN** the app is connected, banners are on and allowed, and card `task-0004` titled `Ship the release` on `alpha` is in `approve` with no open question
- **WHEN** a question `c1` is added to it, with a `card.commented` event
- **THEN** within 2 seconds a log entry `posted alpha/task-0004` is written
- **AND** a banner appears with title `Needs your answer`, subtitle `Alpha project` and text `task-0004 Ship the release`

#### Scenario: Question in another workflow
- **GIVEN** the app is connected, banners are on and allowed, and card `doc-0002` titled `Pricing page draft` on board `docs` (name `Document review`) is in `revising`
- **WHEN** it is moved to `awaiting-decision` with an open question `c1`
- **THEN** within 2 seconds a log entry `posted docs/doc-0002` is written
- **AND** a banner appears with title `Needs your answer`, subtitle `Document review` and text `doc-0002 Pricing page draft`

### Requirement: No banner for what is already known
The app SHALL NOT post a banner for an ask that the first full read after launch or after a change of server address lists, nor for a card listed in `waiting-on-me` that does not ask. A card that began asking while the app was not running SHALL get no banner, except one that the first full read, cut at fewer entries than its `count`, did not list: it gets a banner when a later answer lists it asking.

Check: automated through `banner` log entries (absence of `posted`).

#### Scenario: Question already there at launch
- **GIVEN** the stand-in has a card in `needs-input`, and banners are on and allowed
- **WHEN** the app is launched and connects
- **THEN** no `posted` entry is written for that card within 5 seconds of connecting

#### Scenario: Question during the first read
- **GIVEN** the app is launched, banners are on and allowed, and the stand-in delays its first overview answer by 2 seconds, an answer with `last_event` `E1` that does not list `task-0004`
- **WHEN** during the delay the stand-in moves `task-0004` on `alpha` from `implement` to `needs-input` with event `E2`, and its next answer lists it there
- **THEN** a `posted alpha/task-0004` entry is written

#### Scenario: Question the first read already reflects
- **GIVEN** the app is launched, banners are on and allowed, and the stand-in delays its first overview answer by 2 seconds
- **WHEN** during the delay the stand-in moves `task-0004` on `alpha` to `needs-input` with event `E2`, and the delayed answer lists it there with `last_event` `E2`
- **THEN** no `posted alpha/task-0004` entry is written within 5 seconds of that answer

#### Scenario: Asking beyond a cut first read
- **GIVEN** banners are on and allowed, and the stand-in's overview has `count` 501 and lists 500 entries, leaving out `task-0600` on `alpha`, which is in `needs-input`
- **WHEN** the app is launched and connects, and the stand-in then moves one listed card to `archive` with an event, so that its next answer lists all 500 waiting cards, `task-0600` among them
- **THEN** a `posted alpha/task-0600` entry is written after that answer

#### Scenario: Gates get no banner
- **GIVEN** the app is connected, and banners are on and allowed
- **WHEN** one card is moved to `approve` and another to `verify`, neither with an open question
- **THEN** no `posted` entry is written, and the count rises by 2

#### Scenario: New server address
- **GIVEN** the app is connected to stand-in A, and stand-in B has 2 cards in `needs-input`
- **WHEN** the owner changes the server address to B's
- **THEN** no `posted` entry is written for B's cards

### Requirement: Questions that arrived during an outage
After a reconnect, the app SHALL post a banner for each ask the re-read lists, unless the app held that same ask (board, id and `lane_revision`) as asking before the loss. So a question answered and asked again during the outage gets a new banner; one asked and answered during it gets none.

Check: automated, with the stand-in moving cards while the stream is down, and `banner` log entries.

#### Scenario: Question asked while disconnected
- **GIVEN** the app is connected, banners are on and allowed, and card `task-0009` on `alpha` is in `implement`
- **WHEN** the stand-in stops answering, moves `task-0009` to `needs-input` without an event, and answers again 5 seconds later
- **THEN** after the reconnect a `posted alpha/task-0009` entry is written

#### Scenario: Question already known before the outage
- **GIVEN** card `task-0009` was in `needs-input` at `lane_revision` 3 before the connection was lost and its banner was posted then
- **WHEN** the app reconnects and the re-read still lists it in `needs-input` at `lane_revision` 3
- **THEN** no new `posted alpha/task-0009` entry is written

#### Scenario: Answered and asked again during the outage
- **GIVEN** card `task-0009` on `alpha` was in `needs-input` at `lane_revision` 3 before the connection was lost, and its banner was posted then
- **WHEN** during the outage the stand-in moves it to `implement` (revision 4) and back to `needs-input` (revision 5, `lane_revision` 5), and the app reconnects
- **THEN** a new `posted alpha/task-0009` entry is written

#### Scenario: Asked and answered during the outage
- **GIVEN** card `task-0009` on `alpha` is in `implement` and the app is connected
- **WHEN** during an outage the stand-in moves it to `needs-input` and then to `implement`, and the app reconnects
- **THEN** no `posted alpha/task-0009` entry is written

### Requirement: Many questions at once
When more than three new asks are found within one second, or together by one read, the app SHALL post one summary banner, `N cards need your answer`, instead of one banner for each of them.

Check: automated through `banner` log entries; the summary's text on screen is manual.

#### Scenario: Four at once
- **GIVEN** the app is connected, and banners are on and allowed
- **WHEN** the stand-in moves four cards to `needs-input` within half a second
- **THEN** exactly one entry `posted-summary 4` is written and no `posted <board>/<card>` entry for those cards

#### Scenario: Three at once
- **GIVEN** the app is connected, and banners are on and allowed
- **WHEN** the stand-in moves three cards to `needs-input` within half a second
- **THEN** three `posted <board>/<card>` entries are written and no `posted-summary` entry

#### Scenario: Four found by one read
- **GIVEN** the app is connected, banners are on and allowed, and the stand-in holds its next overview answer for 2 seconds
- **WHEN** an event calls for that read, and the delayed answer lists four new asks on `alpha` and `docs`
- **THEN** exactly one entry `posted-summary 4` is written

### Requirement: Banner removed when the question is answered
When an ask ends, the app SHALL remove that card's banner from Notification Centre: the card is listed without asking, or under another `lane_revision`, or is not listed by an answer that lists every card it counts. An answer that lists fewer cards than its `count` SHALL end no ask of a card it does not list. A new ask SHALL get a new banner.

Check: automated through `withdrawn` and `posted` log entries; that the banner disappears from Notification Centre is manual.

#### Scenario: Answered
- **GIVEN** a banner was posted for `alpha/task-0007`, in `needs-input`
- **WHEN** the card is moved to `implement`
- **THEN** a log entry `withdrawn alpha/task-0007` is written and Notification Centre no longer lists the banner

#### Scenario: Question answered in a gate lane
- **GIVEN** a banner was posted for `alpha/task-0004`, in `approve` with the open question `c1`
- **WHEN** `c1` is answered, with a `card.commented` event, and the stand-in's overview lists the card with `open_questions` `[]`
- **THEN** a log entry `withdrawn alpha/task-0004` is written and the count stays the same

#### Scenario: Asked again
- **GIVEN** card `alpha/task-0007` left `needs-input` after its banner was posted
- **WHEN** it is moved to `needs-input` again
- **THEN** a second `posted alpha/task-0007` entry is written

#### Scenario: Asked again between two reads
- **GIVEN** a banner was posted for `alpha/task-0007` in `needs-input` at `lane_revision` 3, and the stand-in holds its next overview answer for 2 seconds
- **WHEN** an event calls for that read, and meanwhile the stand-in moves the card to `implement` and back to `needs-input`, so that the delayed answer lists it at `lane_revision` 5
- **THEN** the log has `withdrawn alpha/task-0007` followed by `posted alpha/task-0007`

#### Scenario: Card no longer listed
- **GIVEN** a banner was posted for `alpha/task-0007`
- **WHEN** the stand-in deletes board `alpha` and the app reconnects
- **THEN** a log entry `withdrawn alpha/task-0007` is written

#### Scenario: Not listed by a cut answer
- **GIVEN** a banner was posted for `alpha/task-0007`, still in `needs-input`
- **WHEN** the stand-in's overview, after an event, has `count` 520 and lists 500 entries that do not include `task-0007`
- **THEN** no `withdrawn alpha/task-0007` entry is written

### Requirement: Leftover banners at launch
After the first overview read answered after a launch, the app SHALL remove every summary banner left by an earlier run, and every card banner left by an earlier run whose card that answer lists without asking or, if it lists every card it counts, does not list. Other leftover banners SHALL stay, be held as asks and SHALL NOT be posted again.

Check: automated through `withdrawn` log entries; that Notification Centre no longer lists them is manual.

#### Scenario: Answered while the app was quit
- **GIVEN** a banner for `alpha/task-0007` was posted, the app was quit, and the stand-in then moved the card to `implement`
- **WHEN** the app is launched and connects
- **THEN** a log entry `withdrawn alpha/task-0007` is written

#### Scenario: Still waiting after a relaunch
- **GIVEN** a banner for `alpha/task-0008` was posted, the app was quit, and the card is still in `needs-input`
- **WHEN** the app is launched and connects
- **THEN** no `withdrawn alpha/task-0008` and no `posted alpha/task-0008` entry is written

#### Scenario: Leftover banner beyond a cut first read
- **GIVEN** a banner for `alpha/task-0600` was posted, the app was quit, and the stand-in then moved the card to `implement` and now counts 520 waiting cards, listing 500 of them
- **WHEN** the app is launched and connects
- **THEN** no `withdrawn alpha/task-0600` entry is written after the first answer, and once the stand-in moves 20 waiting cards to `archive`, with events, so that an answer lists every card it counts, a `withdrawn alpha/task-0600` entry is written

### Requirement: Summary banner withdrawn
The app SHALL remove a summary banner once none of the cards it counted still asks, logging `withdrawn-summary`.

Check: automated through the log; Notification Centre itself is manual.

#### Scenario: All four answered
- **GIVEN** a summary banner was posted for four cards
- **WHEN** all four are moved out of `needs-input`, one at a time with a second between moves
- **THEN** a log entry `withdrawn-summary` is written after the fourth move, and not before it

### Requirement: Banners cleared on an address change
When the server address is changed, the app SHALL remove every banner it has posted, logging `withdrawn-all`, before connecting to the new address. It SHALL then start no post for a card of the old server, even one whose read is open or that waits in its batch; a post handed to the system before the change and accepted after it SHALL be withdrawn at once (`posted`, then `withdrawn`).

Check: automated through the log; Notification Centre is manual; the race has no scenario (sub-second).

#### Scenario: Switch servers with open questions
- **GIVEN** banners were posted for two cards on stand-in A
- **WHEN** the owner changes the server address to stand-in B's
- **THEN** a log entry `withdrawn-all` is written before B receives its first request

#### Scenario: Question pending at the switch
- **GIVEN** the app is connected to stand-in A, banners are on and allowed, and A answers every overview request after the first one 20 seconds after it arrives
- **WHEN** A moves card `task-0042` on `alpha` to `needs-input` with an event, so that its held answer lists it, and 2 seconds later the owner changes the server address to stand-in B's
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

### Requirement: What a question is
A card SHALL ask for the owner's answer while the latest applied overview answer lists it in `waiting-on-me` and its `card.lane` is `needs-input` or its `card.open_questions` holds at least one id. Each ask SHALL be identified by the card's board key, its id and its `lane_revision`: the same card asking under a higher `lane_revision` is a new ask.

Check: automated through `banner` log entries.

#### Scenario: Needs input on the default workflow
- **GIVEN** the app is connected, banners are on and allowed, and card `task-0007` on `alpha` is in `implement` with no open question
- **WHEN** the card is moved to `needs-input`
- **THEN** within 2 seconds a log entry `posted alpha/task-0007` is written

#### Scenario: A gate card without a question
- **GIVEN** the app is connected, and banners are on and allowed
- **WHEN** card `task-0008` on `alpha` is moved to `approve`, and card `doc-0003` on `docs` to `awaiting-decision`, neither with an open question
- **THEN** no `posted` entry is written for either, and the count rises by 2

#### Scenario: A question on a gate card of another workflow
- **GIVEN** the app is connected, banners are on and allowed, and card `doc-0003` on `docs` is in `awaiting-decision` with no open question
- **WHEN** a question `c1` is added to it, with a `card.commented` event, and the stand-in's overview lists it with `open_questions` `["c1"]`
- **THEN** within 2 seconds a log entry `posted docs/doc-0003` is written

#### Scenario: A question on a card that is not waiting
- **GIVEN** the app is connected, and banners are on and allowed
- **WHEN** a question is added to card `task-0011`, which is in `implement` on `alpha` and so not listed in `waiting-on-me`
- **THEN** no `posted alpha/task-0011` entry is written
