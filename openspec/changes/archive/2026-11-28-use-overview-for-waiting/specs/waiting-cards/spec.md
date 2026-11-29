# Spec Delta

## MODIFIED Requirements

### Requirement: What waiting means
A card SHALL count as waiting while the server's overview lists it in the group `waiting-on-me`: every card in a lane of kind `gate`, on any board, as the server decides. The count SHALL be that group's `count` in the latest answer the app has applied. The app SHALL NOT decide from lane names, lane kinds or any other field whether a card waits.

Check: automated, by the status line, `count` log entries and the menu; the two "on a real server" scenarios run against a real Kaban server.

#### Scenario: Count across boards and lanes
- **GIVEN** the stand-in has, on board `alpha`, cards in `inbox`, `approve`, `verify` and `archive`, and on board `docs`, cards in `awaiting-decision`, `open-for-comment` and `drafted`, and its overview lists in `waiting-on-me` the cards in `approve`, `verify` and `awaiting-decision`, with `count` 3
- **WHEN** the app connects
- **THEN** the status line shows 3 waiting and the last `count` log entry is `count 3`

#### Scenario: Nothing waiting
- **GIVEN** the stand-in's overview has `count` 0 and no entries
- **WHEN** the app connects
- **THEN** the status line shows 0 waiting

#### Scenario: The server's answer decides, not the lane name
- **GIVEN** the stand-in's overview lists one card, on board `alpha`, whose `card.lane` is `inbox` and whose `lane_name` is `Inbox`, with `count` 1, and its data also holds a card in `approve` that the overview does not list
- **WHEN** the app connects and the owner opens the menu bar item's menu
- **THEN** the status line shows 1 waiting and the menu lists exactly the `inbox` card

#### Scenario: Default workflow on a real server
- **GIVEN** a real Kaban server with the overview, holding only board `alpha` with the default workflow and one card in each of its seven lanes
- **WHEN** the app connects and the owner opens the menu bar item's menu
- **THEN** the status line shows 3 waiting, and the menu lists exactly the cards in `approve`, `verify` and `needs-input`, as the first change counted them

#### Scenario: Two workflows on a real server
- **GIVEN** a real Kaban server with the overview, with board `alpha` (default workflow) holding cards in `approve` and `implement`, and board `docs` (the `document-review` example) holding cards in `awaiting-decision`, `revising` and `decided`
- **WHEN** the app connects and the owner opens the menu bar item's menu
- **THEN** the status line shows 2 waiting, and the menu lists exactly the `approve` card with the lane name `Approve` and the `awaiting-decision` card with the lane name `Awaiting decision`

### Requirement: Full read on connecting
A full read SHALL be one `GET /api/v1/overview?group=waiting-on-me&limit=500` answered completely; the app SHALL make no other request to learn what waits or what to show of it. Once the read has succeeded, the app SHALL hold exactly the count and the cards of that answer, whatever it held before: a card the answer does not list SHALL no longer be shown. A read that fails SHALL change nothing held.

Check: automated, by the stand-in's recorded requests and the status line.

#### Scenario: Every board is read
- **GIVEN** the stand-in has boards `alpha`, `beta` and `gamma`, each with one card in a gate lane, and its overview lists those 3
- **WHEN** the app connects
- **THEN** after the stream request the stand-in receives exactly one `GET /api/v1/overview?group=waiting-on-me&limit=500`, and no request for any path starting with `/api/v1/boards`, and the status line shows 3 waiting

#### Scenario: Empty server
- **GIVEN** the stand-in has no boards and its overview has `count` 0
- **WHEN** the app connects
- **THEN** the status line reads `Connected to <address>` with 0 waiting

#### Scenario: Board no longer listed
- **GIVEN** the app counted 2 waiting cards on board `beta` and 1 on `alpha`
- **WHEN** the stand-in deletes board `beta`, closes the stream, and the app reconnects
- **THEN** the status line shows 1 waiting and the log has `count 1`

#### Scenario: Card no longer listed
- **GIVEN** the app counted 3 waiting cards on `alpha`
- **WHEN** the stand-in moves one of them to `implement`
- **THEN** within 2 seconds the status line shows 2 waiting and the menu no longer lists that card

#### Scenario: Server data replaced with lower revisions
- **GIVEN** the app holds card `task-0001` on `alpha` as waiting, in `approve` at revision 7, with 1 waiting
- **WHEN** the stand-in's data is replaced so that it holds `task-0001` in `inbox` at revision 1 and its overview lists no card, with `last_event` `null`, and it closes the stream and the app reconnects
- **THEN** the status line shows 0 waiting

#### Scenario: A failed read changes nothing
- **GIVEN** the app is connected with 2 waiting
- **WHEN** the stand-in sends an event and answers the overview read it calls for with 503
- **THEN** no `count` entry other than `count 2` is written before the next successful read

### Requirement: Following moves
When the app receives an event that calls for a read ("Which events call for a read"), it SHALL request the overview at once, or after the open read ("One read at a time"). Within 2 seconds of receiving the event it SHALL show the result of an overview request the server received after sending that event, when the server answers each overview request within 0.5 seconds.

Check: automated, by the status line, `count` log entries and the times of the stand-in's events and recorded requests.

#### Scenario: Entering a gate
- **GIVEN** the app is connected with 0 waiting and a card is in `implement` on `alpha`
- **WHEN** the card is moved to `verify`
- **THEN** within 2 seconds the status line shows 1 waiting, and after the event the stand-in received exactly one `GET /api/v1/overview?group=waiting-on-me&limit=500` and no other request

#### Scenario: Entering a gate of another workflow
- **GIVEN** the app is connected with 0 waiting and a card is in `revising` on `docs`
- **WHEN** the card is moved to `awaiting-decision`
- **THEN** within 2 seconds the status line shows 1 waiting and the menu lists the card with the lane name `Awaiting decision`

#### Scenario: Between waiting lanes
- **GIVEN** the app is connected and a card on `alpha` is in `verify`, with 1 waiting
- **WHEN** the card is moved to `needs-input`
- **THEN** the count stays 1, with no `count` log entry for a different number in between

#### Scenario: Leaving
- **GIVEN** the app is connected and a card on `alpha` is in `approve`, with 1 waiting
- **WHEN** the card is moved to `implement`
- **THEN** within 2 seconds the status line shows 0 waiting

#### Scenario: Leaving a gate of another workflow
- **GIVEN** the app is connected and a card on `docs` is in `awaiting-decision`, with 1 waiting
- **WHEN** the card is moved to `decided`
- **THEN** within 2 seconds the status line shows 0 waiting

#### Scenario: New card in Inbox
- **GIVEN** the app is connected with 1 waiting
- **WHEN** a card is created on `alpha` (a `card.moved` event entering `inbox` with `from` `null`)
- **THEN** the count stays 1

#### Scenario: An edit shows in the menu
- **GIVEN** the app is connected and card `task-0004` on `alpha`, titled `Old title`, is in `approve`
- **WHEN** the stand-in edits its title to `New title` and sends `card.updated`
- **THEN** within 2 seconds the menu bar item's menu lists `task-0004  New title`

### Requirement: Events during a read
While an overview request is open, an event that calls for a read SHALL NOT start another. Once that request's answer is applied, the app SHALL make exactly one more read if any event received while it was open has an id that sorts after that answer's `last_event`, or that `last_event` is `null`, and none otherwise.

Check: automated, with the stand-in delaying its overview answer and sending events meanwhile, by its recorded requests and the status line.

#### Scenario: Events during a read lead to one more read
- **GIVEN** the app is connected, and the stand-in holds its next overview answer for 2 seconds, an answer with `last_event` `E1`
- **WHEN** an event `E1` calls for that read, and during the delay the stand-in sends events `E2`, `E3` and `E4`
- **THEN** after that answer the stand-in receives exactly one more overview request, and no further one within 3 seconds after answering it

#### Scenario: Events the answer already reflects
- **GIVEN** the app is connected, and the stand-in holds its next overview answer for 2 seconds
- **WHEN** an event `E1` calls for that read, during the delay the stand-in sends `E2`, and the delayed answer has `last_event` `E2`
- **THEN** the stand-in receives no further overview request within 3 seconds after that answer

#### Scenario: An older event does not undo the read
- **GIVEN** the app is connected with 0 waiting, its last answer had `last_event` `E1`, and the stand-in holds its next overview answer for 2 seconds, an answer with `last_event` `E3` that lists no card
- **WHEN** an event `E3` calls for that read, and during the delay the stand-in sends a `card.moved` event with the older id `E2`, moving `task-0001` on `alpha` to `approve`
- **THEN** once the answer has arrived the status line shows 0 waiting, and the stand-in receives no further overview request within 3 seconds

#### Scenario: A move during the read is kept
- **GIVEN** the app is connected with 0 waiting, and the stand-in holds its next overview answer for 2 seconds, an answer with `last_event` `E1` that lists no card
- **WHEN** an event `E1` calls for that read, during the delay the stand-in moves `task-0001` on `alpha` to `approve` with event `E2`, and its next answer lists that card
- **THEN** once that next answer is applied, the status line shows 1 waiting

### Requirement: Re-reading after a reconnect
After every reconnect the app SHALL make a full read, logged `reread connect`, and SHALL count from it, because the server does not replay the events missed while the stream was down.

Check: automated, by moving cards on the stand-in while the stream is down.

#### Scenario: Moves during an outage
- **GIVEN** the app is connected with 2 waiting cards on `alpha`
- **WHEN** the stand-in closes the stream, refuses connections for 5 seconds while it moves one waiting card to `archive` and two other cards into `verify` without sending events, and then answers again
- **THEN** after the reconnect the log has `reread connect` and the status line shows 3 waiting

### Requirement: Periodic re-read
While connected, the app SHALL make a full read 60 seconds after the last read was answered, logged `reread periodic`, so that the count corrects itself even if an event is lost. Every answered read, whatever started it, SHALL restart the 60 seconds. When they fall due while a read is open, the periodic read SHALL be dropped, not kept waiting: the open read restarts them when answered.

Check: automated, with the stand-in changing its overview without an event; slow (one to three minutes).

#### Scenario: Lost event corrected
- **GIVEN** the app is connected with 0 waiting
- **WHEN** the stand-in moves a card to `approve` without sending an event
- **THEN** within 70 seconds the status line shows 1 waiting and the log shows `reread periodic`

#### Scenario: Reads for events restart the interval
- **GIVEN** the app is connected
- **WHEN** the stand-in sends an event every 30 seconds for 3 minutes, each calling for a read
- **THEN** no `reread periodic` entry is written in those 3 minutes

#### Scenario: The interval falls due during a read
- **GIVEN** the app is connected, its last read was answered 55 seconds ago, and the stand-in will hold its answer to the next overview request for 8 seconds (under the 10 seconds after which a request without an answer loses the connection)
- **WHEN** an event calls for a read, so that the 60 seconds fall due while that request is open, and the stand-in then sends no event
- **THEN** after the stand-in has answered, it receives no overview request until 60 seconds after that answer, receives one between 60 and 61 seconds after it, and the log has no `reread periodic` entry before that one

### Requirement: What the app knows about a waiting card
For each listed waiting card the app SHALL hold its id, board key, title, lane, its board's name (`board_name`), the lane's name (`lane_name`), and whether it asks for an answer (spec `question-banners`). It SHALL list the cards that ask first and then the others, each in the order of the answer.

Check: automated, through the menu bar item's menu and the board window's list of waiting cards, which show this order.

#### Scenario: Order of waiting cards
- **GIVEN** the menu bar item is on, and the stand-in's overview lists, in this order, `task-0010` on `alpha` in `verify`, `task-0003` on `alpha` in `approve`, `task-0012` on `beta` in `needs-input`, and `task-0002` on `docs` in `awaiting-decision` with `open_questions` `["c1"]`
- **WHEN** the app connects and the owner opens the menu bar item's menu
- **THEN** the cards are listed as `task-0012`, `task-0002`, `task-0010`, `task-0003`, each with its title, its board's name and its lane's name

#### Scenario: Board name from the entry
- **GIVEN** the menu bar item is on, and the stand-in's overview lists `task-0006` on board `delta` with `board_name` `Delta work`, while its board list does not hold `delta` at all
- **WHEN** the app connects and the owner opens the menu bar item's menu
- **THEN** the entry for `task-0006` shows the board name `Delta work`, and the stand-in received no `GET /api/v1/boards`

#### Scenario: Lane name as the server gives it
- **GIVEN** the menu bar item is on, and the stand-in's overview lists `task-0005` on `alpha` with `card.lane` `approve` and `lane_name` `Sign-off`
- **WHEN** the owner opens the menu bar item's menu
- **THEN** the entry for `task-0005` shows the lane name `Sign-off`, not `Approve`

## REMOVED Requirements

### Requirement: Revisions never go backwards between events
**Reason**: The app no longer merges events into what it holds. Every answer of the overview replaces what is held, and the server's answer is the truth; an older or repeated event only calls for a read, which the "Events during a read" and "One read at a time" rules bound.
**Migration**: None for the owner. Checks that sent older or repeated `card.moved` events now find that the status line shows what the stand-in's next overview answer says.

### Requirement: Cards and boards the app has not seen
**Reason**: The overview lists every waiting card of every board, with its title and its board's name, so there is no unknown card or board to read, and the app reads neither card lists nor the board list.
**Migration**: None for the owner. Checks that expected `GET /api/v1/boards` or `GET /api/v1/boards/<key>/cards` after an event for an unknown board or card now expect one overview read and nothing else.

## ADDED Requirements

### Requirement: Which events call for a read
A stream message SHALL call for a read when it has its own non-empty SSE `id` field and that id sorts after the `last_event` of the latest answer the app has applied, or that `last_event` is `null`. Ids SHALL be compared as strings, code point by code point. The message's event type and data SHALL NOT matter.

Check: automated, by the stand-in's recorded overview requests after the messages it sends.

#### Scenario: Every kind of event
- **GIVEN** the app is connected and the stand-in's last answer had `last_event` `E1`
- **WHEN** the stand-in sends, 3 seconds apart, events `E2` of type `card.updated`, `E3` of type `run.changed`, `E4` of type `card.commented`, `E5` of type `workflow.replaced` and `E6` of type `something.new`, each with JSON data
- **THEN** the stand-in receives one overview request within 1 second after each of the five

#### Scenario: Data is not read
- **GIVEN** the app is connected and the stand-in's last answer had `last_event` `E1`
- **WHEN** the stand-in sends a `card.moved` message with id `E2` whose data is `not json`
- **THEN** the stand-in receives one overview request within 1 second, and the log has no new `state` entry

#### Scenario: An event already reflected
- **GIVEN** the app is connected and the stand-in's last answer had `last_event` `E5`
- **WHEN** the stand-in sends a `card.moved` event with id `E5` and then one with id `E3`
- **THEN** the stand-in receives no overview request within 3 seconds

#### Scenario: No event yet
- **GIVEN** the app is connected and the stand-in's last answer had `last_event` `null`
- **WHEN** the stand-in sends a `card.moved` event with id `E1`
- **THEN** the stand-in receives one overview request within 1 second

### Requirement: Messages without an id call for no read
A stream message without its own `id` field, such as `stream.ping`, and comment lines SHALL NOT call for a read, even when an earlier message on the same stream carried an id.

Check: automated, by the stand-in's recorded overview requests after the messages it sends.

#### Scenario: Pings call for no read
- **GIVEN** the app is connected and the stand-in's last answer had `last_event` `E1`, the id of the last event it sent
- **WHEN** for 30 seconds the stand-in sends only `stream.ping` messages, without an `id` field, every 5 seconds
- **THEN** the stand-in receives no overview request in those 30 seconds

#### Scenario: Comments and unnamed messages
- **GIVEN** the app is connected and the stand-in's last answer had `last_event` `null`
- **WHEN** the stand-in sends a comment line and then a message of type `card.moved` with data and no `id` field
- **THEN** the stand-in receives no overview request within 3 seconds

### Requirement: One read at a time
The app SHALL have at most one overview request open at any moment, whatever started it. A read wanted for an event while one is open SHALL wait for it, and at most one SHALL wait; a periodic read never waits ("Periodic re-read"). A lost connection, `Try again`, a wake and an address change SHALL end the open read before the next attempt sends its own.

Check: automated, by the times of the overview requests the stand-in receives and answers.

#### Scenario: Reads never overlap
- **GIVEN** the app is connected and the stand-in answers every overview request 1 second after it arrives
- **WHEN** the stand-in sends 20 events, 100 milliseconds apart, each calling for a read
- **THEN** every overview request the stand-in receives arrives after it sent its answer to the one before, and from the first event to 3 seconds after the last it receives at most 4 overview requests

#### Scenario: The interval adds no read during an open read
- **GIVEN** the app is connected, its last read was answered 59 seconds ago, and the stand-in will answer the next overview request after 5 seconds
- **WHEN** an event calls for a read just then
- **THEN** the stand-in receives no second overview request while the first is open

### Requirement: Bursts of events
A burst of events of any size SHALL lead to reads one after another, not to work for each event: within 2 seconds of receiving its last event the app SHALL show the result of an overview request the server received after sending it, when the server answers each overview request within 0.5 seconds. The connection SHALL stay up throughout.

Check: automated, with the stand-in sending a burst, by the status line, `count` and `state` log entries and its recorded requests.

#### Scenario: Two thousand events against three thousand cards
- **GIVEN** the app is connected to the stand-in, which holds 3,000 cards on boards `alpha`, `beta` and `docs`, lists 400 of them in `waiting-on-me` (500 entries at most per answer), and answers each overview request within 0.2 seconds
- **WHEN** within 1 second the stand-in sends 2,000 `card.moved` events, changing its data with each, so that afterwards its overview has `count` 250
- **THEN** within 2 seconds after it sent the last event the status line shows 250 waiting and the last `count` entry is `count 250`
- **AND** no two of its overview requests were open at once, it received at most 10 overview requests from the first event to 2 seconds after the last, and the log has no `state` entry in that time

#### Scenario: A burst of events of other kinds
- **GIVEN** the app is connected to the stand-in holding 3,000 cards, which answers each overview request within 0.2 seconds
- **WHEN** within 1 second it sends 2,000 `card.updated` and `run.changed` events, and afterwards edits the title of the waiting card `task-0007` to `Final title` with one more `card.updated` event
- **THEN** within 2 seconds of that last event the menu bar item's menu lists `task-0007  Final title`

### Requirement: What the app reads from an answer
From an overview answer the app SHALL read only `last_event`, and of the group `waiting-on-me` its `count` and, for each entry, `card.id`, `card.board`, `card.title`, `card.lane`, `card.lane_revision`, `card.open_questions`, `board_name` and `lane_name`. Every other key, every other group and their values SHALL be ignored, so that keys the server adds later change nothing.

Check: automated, with the stand-in adding keys and groups, by the status line and the menu.

#### Scenario: Keys added later
- **GIVEN** the stand-in's overview also holds the groups `agents-working` and `stuck`, a top-level key `next_change`, an entry key `nudge` and a card key `priority`, and lists 2 cards in `waiting-on-me`
- **WHEN** the app connects
- **THEN** the status line reads `Connected to <address> · 2 waiting`

#### Scenario: Other groups are not counted
- **GIVEN** the stand-in's overview lists 1 card in `waiting-on-me` and 5 in `stuck`, with those counts
- **WHEN** the app connects
- **THEN** the status line shows 1 waiting

### Requirement: Open questions may be absent
An entry whose `card.open_questions` is absent or `null` SHALL count as having no open question; one whose value is a list of strings SHALL count as having open questions when the list is not empty. Any other value SHALL make the answer count as not Kaban.

Check: automated, with the stand-in leaving the key out or giving it a wrong type, by the status line and `banner` log entries.

#### Scenario: No open questions key
- **GIVEN** banners are on and allowed, and the stand-in's overview lists a card in `approve` whose `card` has no key `open_questions`
- **WHEN** the app connects and the stand-in then moves another card to `verify`, also without the key
- **THEN** the status line shows 2 waiting and no `posted` entry is written

#### Scenario: Open questions of the wrong type
- **GIVEN** the stand-in's overview lists a card whose `card.open_questions` is `"c1"`
- **WHEN** the app connects
- **THEN** the status line reads `Not connected: <address> is not a Kaban server`

### Requirement: Answers that list fewer cards than they count
When an answer's `count` is larger than the number of entries it lists, the app SHALL count the `count`, and SHALL list the entries it got; where fewer cards are shown than the count, `and N more` SHALL give N as the count less the cards shown.

Check: automated, with the stand-in counting more cards than it lists, by the status line and the menu.

#### Scenario: More than five hundred waiting
- **GIVEN** the menu bar item is on, and the stand-in's overview has `count` 620 and lists 500 entries
- **WHEN** the app connects and the owner opens the menu bar item's menu
- **THEN** the status line shows 620 waiting, and the menu shows `620 waiting for you`, ten card entries and `and 610 more`
