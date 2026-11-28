# Spec Delta

## Purpose

Keeps an always-correct set of the cards waiting for the owner, across every board on the server, so the Dock badge, the banners, the menu bar item and the board window all show the same thing.

## ADDED Requirements

### Requirement: What waiting means
A card SHALL count as waiting while its lane is `approve`, `verify` or `needs-input`, on any board. The count SHALL be the number of distinct waiting cards across all boards. No other lane, field or card property SHALL change the count.

Check: automated, by the status line and `count` log entries.

#### Scenario: Count across boards and lanes
- **GIVEN** the stand-in has, on board `alpha`, cards in `inbox`, `approve`, `verify` and `archive`, and on board `beta`, cards in `needs-input`, `needs-input` and `implement`
- **WHEN** the app connects
- **THEN** the status line shows 4 waiting and the last `count` log entry is `count 4`

#### Scenario: Nothing waiting
- **GIVEN** the stand-in has board `alpha` with cards only in `inbox`, `propose`, `implement` and `archive`
- **WHEN** the app connects
- **THEN** the status line shows 0 waiting

### Requirement: Full read on connecting
On every successful connection the app SHALL read the board list and then every listed board's cards, and SHALL replace its set of waiting cards with the result of those reads, merged with any events received since the stream opened.

Check: automated, by the stand-in's recorded requests and the status line.

#### Scenario: Every board is read
- **GIVEN** the stand-in has boards `alpha`, `beta` and `gamma`
- **WHEN** the app connects
- **THEN** the stand-in receives `GET /api/v1/boards/alpha/cards`, `GET /api/v1/boards/beta/cards` and `GET /api/v1/boards/gamma/cards`, each once

#### Scenario: Empty server
- **GIVEN** the stand-in has no boards
- **WHEN** the app connects
- **THEN** the status line reads `Connected to <address>` with 0 waiting

### Requirement: Following moves
For each `card.moved` event the app SHALL record the card's new lane and revision and update the count within 2 seconds of receiving it.

Check: automated, by the status line and `count` log entries after events from the stand-in or a real server.

#### Scenario: Entering a gate
- **GIVEN** the app is connected with 0 waiting and a card is in `implement` on `alpha`
- **WHEN** the card is moved to `verify`
- **THEN** within 2 seconds the status line shows 1 waiting

#### Scenario: Between waiting lanes
- **GIVEN** the app is connected and a card on `alpha` is in `verify`, with 1 waiting
- **WHEN** the card is moved to `needs-input`
- **THEN** the count stays 1, with no `count` log entry for a different number in between

#### Scenario: Leaving
- **GIVEN** the app is connected and a card on `alpha` is in `approve`, with 1 waiting
- **WHEN** the card is moved to `implement`
- **THEN** within 2 seconds the status line shows 0 waiting

#### Scenario: New card in Inbox
- **GIVEN** the app is connected with 1 waiting
- **WHEN** a card is created on `alpha` (an event entering `inbox` with `from` `null`)
- **THEN** the count stays 1

### Requirement: Revisions never go backwards
The app SHALL keep, for each card, the state with the highest revision it has seen, from a read or an event. A read or event with a lower revision than the one held SHALL NOT change that card, and an event repeated with the same revision SHALL NOT count the card again.

Check: automated, with the stand-in sending stale reads and repeated events.

#### Scenario: Stale read after an event
- **GIVEN** the app is connected and a card on `alpha` is in `inbox` at revision 1
- **WHEN** the stand-in emits an event moving it to `approve` at revision 2, and the next read of `alpha` (after a reconnect) still shows it in `inbox` at revision 1
- **THEN** the status line shows 1 waiting

#### Scenario: Repeated event
- **GIVEN** the app is connected with 0 waiting
- **WHEN** the stand-in sends the same event, moving a card to `verify` at revision 2, three times
- **THEN** the status line shows 1 waiting

### Requirement: Cards and boards the app has not seen
When an event names a board the app has not read, the app SHALL read the board list and that board's cards. When it names an unknown card on a known board, the app SHALL count it from the event at once and read that board's cards to learn its title.

Check: automated, by the stand-in's recorded requests and the status line.

#### Scenario: New board
- **GIVEN** the app is connected to a stand-in with only board `alpha`
- **WHEN** board `delta` is created, a card is created on it and moved to `approve`
- **THEN** the stand-in receives `GET /api/v1/boards` and `GET /api/v1/boards/delta/cards`, and within 2 seconds of the move the status line shows 1 more waiting than before

#### Scenario: New card on a known board
- **GIVEN** the app is connected and board `alpha` is known
- **WHEN** an event moves card `task-0042`, which the app has not seen, on `alpha` to `needs-input`
- **THEN** within 2 seconds the count includes it, and the stand-in receives `GET /api/v1/boards/alpha/cards`

### Requirement: Re-reading after a reconnect
After every reconnect the app SHALL read every board again and SHALL count from those reads, because the server does not replay the events missed while the stream was down.

Check: automated, by moving cards on the stand-in while the stream is down.

#### Scenario: Moves during an outage
- **GIVEN** the app is connected with 2 waiting cards on `alpha`
- **WHEN** the stand-in closes the stream, refuses connections for 5 seconds while it moves one waiting card to `archive` and two other cards into `verify` without sending events, and then answers again
- **THEN** after the reconnect the status line shows 3 waiting

### Requirement: Periodic re-read
While connected, the app SHALL read every board again 5 minutes after the last full read, so that the count corrects itself even if an event is lost.

Check: automated, with the stand-in changing a lane without an event; slow (about 5 minutes).

#### Scenario: Lost event corrected
- **GIVEN** the app is connected with 0 waiting
- **WHEN** the stand-in moves a card to `approve` without emitting an event
- **THEN** within 5 minutes and 10 seconds the status line shows 1 waiting and the log shows `reread periodic`

### Requirement: What the app knows about a waiting card
For each waiting card the app SHALL hold its id, its board's key and name, its lane and its title, and SHALL order waiting cards by lane (`needs-input`, then `approve`, then `verify`) and then by the number in their id, ascending.

Check: automated, through the menu bar item's menu and the board window's list of waiting cards, which show this order.

#### Scenario: Order of waiting cards
- **GIVEN** the stand-in has `task-0010` in `verify`, `task-0003` in `approve`, `task-0012` in `needs-input` and `task-0002` in `needs-input`, on boards `alpha` and `beta`, and the menu bar item is switched on
- **WHEN** the app connects and the owner opens the menu bar item's menu
- **THEN** the cards are listed as `task-0002`, `task-0012`, `task-0003`, `task-0010`, each with its title and board name

### Requirement: No data kept between launches
The app SHALL NOT keep cards or counts between launches: every launch, and every change of server address, SHALL start with no waiting cards and build the set from the server.

Check: automated, by relaunching the app against a stand-in whose cards changed while the app was not running.

#### Scenario: Relaunch against changed data
- **GIVEN** the app showed 3 waiting and was quit, and the stand-in then moved all three cards to `archive`
- **WHEN** the app is launched again
- **THEN** the status line shows 0 waiting and no `count 3` entry is logged after launch
