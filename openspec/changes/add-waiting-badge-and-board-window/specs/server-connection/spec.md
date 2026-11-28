# Spec Delta

## Purpose

Connects the app to one Kaban server on the owner's Mac, reading its boards and cards and following its event stream, so the rest of the app always knows whether what it shows is current.

Conventions for every capability of this change: "the stand-in" is a test server that answers like a Kaban server under the verifier's control and records every request it receives; "the status line" is the one in the `app-settings` spec; "log entry" means the `activity-log` spec. Each requirement ends with how it is checked: **automated** (Xcode UI tests, the stand-in and the activity log, no person needed) or **manual** (a person, or a screenshot read by one).

## ADDED Requirements

### Requirement: One server address
The app SHALL talk to exactly one Kaban server, at the address in its settings, `http://127.0.0.1:4100` when none is set. Every request the app itself sends SHALL go to that host and port, with a `Host` header naming that host and port.

Check: automated, by the requests the stand-in records.

#### Scenario: Default address
- **GIVEN** no server address is set and the stand-in listens on `127.0.0.1:4100`
- **WHEN** the app is launched
- **THEN** the stand-in receives `GET /api/v1/boards` with `Host: 127.0.0.1:4100` within 5 seconds

#### Scenario: Configured address with localhost
- **GIVEN** the server address is set to `http://localhost:4999` and the stand-in listens on port 4999
- **WHEN** the app is launched
- **THEN** every request the stand-in receives carries `Host: localhost:4999`

### Requirement: Read-only requests
The app's own requests SHALL be `GET` requests for exactly `/api/v1/boards`, `/api/v1/boards/<key>/cards`, `/api/v1/events/stream` (with no query) and `/`, with no `Origin` header and no body. The app SHALL NOT send any other method or path itself. Requests made by the web page in the board window are not the app's own.

Check: automated, with a stand-in that serves no web app.

#### Scenario: A session sends only reads
- **GIVEN** the stand-in has boards `alpha` and `beta` and answers `/` with 404
- **WHEN** the app runs for 30 seconds while the stand-in emits five `card.moved` events and the board window is opened
- **THEN** every request the stand-in received is a `GET` for one of the four paths, without an `Origin` header and without a body

### Requirement: Stream before reading
On every connection attempt the app SHALL open `GET /api/v1/events/stream` and wait for its response headers before sending `GET /api/v1/boards`, so that no move made during the reads is missed.

Check: automated, by the order and timing of the requests the stand-in records.

#### Scenario: Reads wait for the stream
- **GIVEN** the stand-in holds the stream's response headers for 2 seconds after the stream request arrives
- **WHEN** the app connects
- **THEN** the stand-in receives no `GET /api/v1/boards` before it has sent the stream's response headers, and receives one within 2 seconds after

#### Scenario: A move during the first read is counted
- **GIVEN** the stand-in has a card in `inbox` on `alpha` and answers `GET /api/v1/boards/alpha/cards` after a delay of 2 seconds, still showing the card in `inbox`
- **WHEN** during that delay the stand-in emits a `card.moved` event moving the card to `approve` at revision 2
- **THEN** the status line shows 1 waiting once the read has completed

### Requirement: Connected state
The app SHALL count as connected once the stream is open and a full read of every board's cards has succeeded. It SHALL show its state on the status line and log each change of state.

Check: automated, by the status line and log entries.

#### Scenario: Connected after the first read
- **GIVEN** the stand-in has board `alpha` with no cards
- **WHEN** the app is launched pointed at it
- **THEN** the status line reads `Connected to <address>` and a `connection` log entry `state connected <address>` is written

### Requirement: Losing the connection
The app SHALL count the connection as lost when the stream ends or fails, or when a request fails to connect, gets no complete answer within 10 seconds, or answers with a status other than 200. It SHALL then close the stream, keep the last known waiting cards, and retry.

Check: automated, with the stand-in closing, refusing or holding requests.

#### Scenario: Stream ends
- **GIVEN** the app is connected to the stand-in
- **WHEN** the stand-in closes the stream
- **THEN** within 2 seconds the status line no longer reads `Connected` and a log entry `state connecting <address>` is written

#### Scenario: Read without an answer
- **GIVEN** the stand-in accepts `GET /api/v1/boards` but never answers it
- **WHEN** the app connects
- **THEN** between 10 and 12 seconds after that request the app closes it and logs `state connecting <address>`

#### Scenario: Server dropping a slow subscriber
- **GIVEN** the app is connected to the stand-in
- **WHEN** the stand-in ends the stream the way the server ends a subscriber 1000 events behind (the connection is closed without an error message)
- **THEN** the app reconnects, opening a new stream and reading every board again

### Requirement: Retry schedule
After a lost connection, or a failed first attempt, the app SHALL try again after 1, 2, 4 and 8 seconds, then every 10 seconds, without end, until an attempt succeeds. A success SHALL reset the schedule.

Check: automated, by the times of the attempts the stand-in records.

#### Scenario: Growing delays
- **GIVEN** the stand-in answers every request with status 503 and records when each arrives
- **WHEN** the app is launched pointed at it and runs for 50 seconds
- **THEN** the gaps between consecutive stream requests are about 1, 2, 4, 8, 10, 10 and 10 seconds, each within half a second

#### Scenario: Server starts later
- **GIVEN** nothing listens at the app's server address
- **WHEN** the stand-in starts listening there 20 seconds after the app was launched
- **THEN** the app is connected within 11 seconds of the stand-in starting

### Requirement: Try again at once
"Try again", where the app offers it (board window, menu bar item), SHALL start a connection attempt at once, without waiting for the retry delay.

Check: automated, through the board window's "Try again" button and the stand-in.

#### Scenario: Try again from the window
- **GIVEN** the app's retry delay has reached 10 seconds and the stand-in has just started answering normally
- **WHEN** the owner presses "Try again" in the board window
- **THEN** the stand-in receives a stream request within 1 second

### Requirement: Reconnect after waking
When the Mac wakes from sleep, the app SHALL close its stream and start a connection attempt at once, reading every board again.

Check: manual, since a check cannot put the Mac to sleep; a person sleeps and wakes the Mac and reads the log.

#### Scenario: Wake
- **GIVEN** the app is connected to a running Kaban server
- **WHEN** the Mac sleeps for at least one minute and is woken
- **THEN** within 5 seconds of waking the log shows a new `state connected <address>` entry after a `reread connect` entry

### Requirement: Something other than Kaban at the address
When `GET /api/v1/boards` answers 200 with anything but a JSON object holding a `boards` list, or the stream answers without `Content-Type: text/event-stream`, the app SHALL report that the address is not a Kaban server and keep retrying. When the server answers 421 or 403, it SHALL report that the server refused the address.

Check: automated, with the stand-in answering wrongly, and the status line.

#### Scenario: Not Kaban
- **GIVEN** the stand-in answers `GET /api/v1/boards` with 200 and `text/html`
- **WHEN** the app connects
- **THEN** the status line reads `Not connected: <address> is not a Kaban server`

#### Scenario: Address refused
- **GIVEN** the stand-in answers every request with 421 and a JSON `error` body
- **WHEN** the app connects
- **THEN** the status line reads `Not connected: the server at <address> refused this address`

### Requirement: Changing the address
When the server address is changed in settings, the app SHALL close its stream, forget every waiting card, and connect to the new address at once.

Check: automated, with two stand-ins and the settings window.

#### Scenario: Switch servers
- **GIVEN** the app is connected to stand-in A with 2 waiting cards, and stand-in B has 5
- **WHEN** the owner changes the server address to B's in the settings window
- **THEN** A sees its stream closed, B receives a stream request within 1 second, and the status line shows 5 waiting within 3 seconds

### Requirement: Reading the stream
The app SHALL treat each stream message with event type `card.moved` and JSON data holding `board`, `card`, `lane` and `revision` as a move. It SHALL ignore comment lines, other event types, unknown keys, and data that is not such an object, without losing the connection.

Check: automated, with the stand-in sending messages of each kind.

#### Scenario: Noise on the stream is ignored
- **GIVEN** the app is connected with 0 waiting
- **WHEN** the stand-in sends a comment line, a message of type `card.created`, a `card.moved` message whose data is `not json`, and then a valid `card.moved` event moving a known card to `verify`
- **THEN** the status line shows 1 waiting and the log has no new `state` entry
