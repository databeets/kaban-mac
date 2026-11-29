# server-connection Specification

## Purpose

Connects the app to one Kaban server on the owner's Mac, reading its boards and cards and following its event stream, so the rest of the app always knows whether what it shows is current.

Conventions for every capability of this change: "the stand-in" is a test server that answers like a Kaban server under the verifier's control and records every request it receives; "the status line" is the one in the `app-settings` spec; "log entry" means the `activity-log` spec. Each requirement ends with how it is checked: **automated** (Xcode UI tests, the stand-in and the activity log, no person needed) or **manual** (a person, or a screenshot read by one).

## Requirements

### Requirement: One server address
The app SHALL talk to exactly one Kaban server, at the address in its settings, `http://127.0.0.1:4100` when none is set. Every request the app itself sends SHALL go to that host and port, with a `Host` header naming that host and port; for port 80 the header may name the host alone, as the system's HTTP stack writes it. On port 80 it SHALL treat a URL of the server the same with or without `:80`.

Check: automated, by the requests the stand-in records.

#### Scenario: Default address
- **GIVEN** no server address is set and the stand-in listens on `127.0.0.1:4100`
- **WHEN** the app is launched
- **THEN** within 5 seconds the stand-in receives `GET /api/v1/events/stream` and then `GET /api/v1/overview?group=waiting-on-me&limit=500`, each with `Host: 127.0.0.1:4100`

#### Scenario: Configured address with localhost
- **GIVEN** the server address is set to `http://localhost:4999` and the stand-in listens on port 4999
- **WHEN** the app is launched
- **THEN** every request the stand-in receives carries `Host: localhost:4999`

#### Scenario: Address on port 80
- **GIVEN** the server address is set to `HTTP://LOCALHOST:80` and the stand-in listens on port 80
- **WHEN** the app is launched
- **THEN** the status line reads `Connected to <address>` within 5 seconds, and every request the stand-in receives carries `Host: localhost` or `Host: localhost:80`

### Requirement: Read-only requests
The app's own requests SHALL be `GET` requests for exactly `/api/v1/events/stream` (with no query), `/api/v1/overview?group=waiting-on-me&limit=500` and `/`, with no `Origin` header, no `Authorization` header and no body. The app SHALL NOT send any other method, path or query itself. Requests made by the web page in the board window are not the app's own.

Check: automated, with a stand-in that serves no web app.

#### Scenario: A session sends only reads
- **GIVEN** the stand-in has boards `alpha` and `docs` and answers `/` with 404
- **WHEN** the app runs for 30 seconds while the stand-in sends five `card.moved` events, a `card.updated` event and two `stream.ping` messages, and the board window is opened
- **THEN** every request the stand-in received is a `GET` for one of the three, without an `Origin` header, without an `Authorization` header and without a body, and none is for a path starting with `/api/v1/boards`

### Requirement: Stream before reading
On every connection attempt the app SHALL open `GET /api/v1/events/stream` and wait for its response headers before sending its overview request, so that no change made during the read is missed.

Check: automated, by the order and timing of the requests the stand-in records.

#### Scenario: Reads wait for the stream
- **GIVEN** the stand-in holds the stream's response headers for 2 seconds after the stream request arrives
- **WHEN** the app connects
- **THEN** the stand-in receives no overview request before it has sent the stream's response headers, and receives one within 2 seconds after

#### Scenario: A move during the first read is counted
- **GIVEN** the stand-in has a card in `inbox` on `alpha`, and answers the first overview request after a delay of 2 seconds with `last_event` `E1` and no card listed
- **WHEN** during that delay the stand-in moves the card to `approve` with event `E2`
- **THEN** the stand-in receives a second overview request after its first answer, and the status line shows 1 waiting once that second answer is applied

### Requirement: Connected state
The app SHALL count as connected once the stream is open and a full read (spec `waiting-cards`, "Full read on connecting") has succeeded. It SHALL show its state on the status line and log each change of state.

Check: automated, by the status line and log entries.

#### Scenario: Connected after the first read
- **GIVEN** the stand-in has board `alpha` with no cards
- **WHEN** the app is launched pointed at it
- **THEN** the status line reads `Connected to <address>` and a `connection` log entry `state connected <address>` is written

### Requirement: Losing the connection
The app SHALL count the connection as lost when the stream ends or fails, or when a request fails to connect, gets no complete answer within 10 seconds (for the stream: no response headers within 10 seconds), or answers with a status other than 200. It SHALL then close the stream, end any open read, keep the last known waiting cards, and retry.

Check: automated, with the stand-in closing, refusing or holding requests.

#### Scenario: Stream ends
- **GIVEN** the app is connected to the stand-in
- **WHEN** the stand-in closes the stream
- **THEN** within 2 seconds the status line no longer reads `Connected` and a log entry `state connecting <address>` is written

#### Scenario: Read without an answer
- **GIVEN** the stand-in accepts the overview request but never answers it
- **WHEN** the app connects
- **THEN** between 10 and 12 seconds after that request the app closes it and its stream, and the stand-in then receives a new stream request on the retry schedule

#### Scenario: Read for an event without an answer
- **GIVEN** the app is connected, and the stand-in accepts the next overview request but never answers it
- **WHEN** an event calls for a read
- **THEN** between 10 and 12 seconds after that request the app closes it and its stream, and the stand-in then receives a new stream request on the retry schedule

#### Scenario: Stream without headers
- **GIVEN** the stand-in accepts stream connections but never sends response headers
- **WHEN** the app makes an attempt
- **THEN** between 10 and 10.5 seconds after the stream request arrived the app closes that connection, and a new stream request follows on the retry schedule

#### Scenario: Server dropping a slow subscriber
- **GIVEN** the app is connected to the stand-in
- **WHEN** the stand-in ends the stream the way the server ends a subscriber 1000 events behind (the connection is closed without an error message)
- **THEN** the app reconnects, opening a new stream and making a full read

### Requirement: Retry schedule
After a lost connection, or a failed first attempt, the app SHALL try again after 1, 2, 4 and 8 seconds, then every 10 seconds, without end, until an attempt succeeds. A success SHALL reset the schedule.

Check: automated, by the times of the attempts the stand-in records.

#### Scenario: Growing delays
- **GIVEN** the stand-in answers every request with status 503 and records when each arrives
- **WHEN** the app is launched pointed at it and runs for 50 seconds
- **THEN** each stream request after the first arrives 1, 2, 4, 8, 10, 10 and 10 seconds after the 503 that answered the one before, each within the retry tolerance

#### Scenario: Server starts later
- **GIVEN** nothing listens at the app's server address
- **WHEN** the stand-in starts listening there 20 seconds after the app was launched
- **THEN** the app is connected within 11 seconds of the stand-in starting

### Requirement: Retry timing
Each retry delay SHALL count from the moment the failed attempt ended: its last answer was received, its connection was refused or closed, or its deadline passed. The next attempt's stream request SHALL reach the server no earlier than 0.1 seconds before the delay is over and no later than 0.5 seconds after (the retry tolerance). Every scenario that says "on the retry schedule" means this.

Check: automated, by the times of the answers the stand-in sent and the requests it received.

#### Scenario: Delay counts from the failure, not the attempt's start
- **GIVEN** the app is not connected with its delay at 10 seconds, and the stand-in answers the stream normally but holds the overview request for 3 seconds before answering 503
- **WHEN** the next attempt is made
- **THEN** the following stream request arrives between 9.9 and 10.5 seconds after the 503 was sent, that is about 13 seconds after the attempt's own stream request

### Requirement: Timers hold in the background
The retry schedule with its tolerance, and the 10 to 12 seconds before the not-connected state (spec `dock-badge`), SHALL hold while Kaban is not the active app and while it has no window open.

Check: automated, with the board window closed and another app brought to the front by the check, by the times the stand-in records and `badge` log entries.

#### Scenario: Retries in the background with no window
- **GIVEN** the app is running with its board window closed and another app in front, has been so for 2 minutes, and the stand-in answers every request with 503
- **WHEN** the app keeps running so for another 60 seconds, without being brought to the front
- **THEN** every stream request after the first arrives 10 seconds after the 503 that answered the one before, within the retry tolerance

### Requirement: Try again at once
"Try again", where the app offers it (board window, menu bar item), SHALL start a connection attempt at once, without waiting for the retry delay, cancelling any attempt still waiting for an answer.

Check: automated, through the board window's "Try again" button and the stand-in.

#### Scenario: Try again from the window
- **GIVEN** the app's retry delay has reached 10 seconds and the stand-in has just started answering normally
- **WHEN** the owner presses "Try again" in the board window
- **THEN** the stand-in receives a stream request within 1 second

### Requirement: Reconnect after waking
When the Mac wakes from sleep, the app SHALL close its stream and start a connection attempt at once, making a full read, also while not connected; if that attempt fails, it SHALL return to not connected with the failure's reason.

Check: manual, since a check cannot put the Mac to sleep; a person sleeps and wakes the Mac and reads the log.

#### Scenario: Wake
- **GIVEN** the app is connected to a running Kaban server
- **WHEN** the Mac sleeps for at least one minute and is woken
- **THEN** within 5 seconds of waking the log shows a new `state connected <address>` entry after a `reread connect` entry

#### Scenario: Wake while not connected
- **GIVEN** the app is not connected because the stand-in answers the overview request with 200 and `text/html`
- **WHEN** the Mac sleeps for at least one minute and is woken
- **THEN** within 5 seconds of waking the stand-in receives a new stream request, and the status line reads `Not connected: <address> is not a Kaban server` throughout, never `Connecting`

### Requirement: Something other than Kaban at the address
When something answers at the address but not as Kaban does (any status but 200, 421, 403, 5xx, or a 404 to the overview after the stream opened; a redirect; a stream without `Content-Type: text/event-stream`; an answer "What an overview answer must hold" refuses), the app SHALL report at once that the address is not a Kaban server, and keep retrying. A 421 or 403 SHALL be reported as the server refusing the address.

Check: automated, with the stand-in answering wrongly, and the status line.

#### Scenario: Not Kaban
- **GIVEN** the stand-in answers the stream normally and the overview request with 200 and `text/html`
- **WHEN** the app connects
- **THEN** the status line reads `Not connected: <address> is not a Kaban server`

#### Scenario: Stream with an error status
- **GIVEN** the stand-in answers `GET /api/v1/events/stream` with 404 and a JSON `error` body
- **WHEN** the app connects
- **THEN** within 2 seconds the status line reads `Not connected: <address> is not a Kaban server`, not `can't reach` and not `too old`

#### Scenario: Stream with the wrong content type
- **GIVEN** the stand-in answers `GET /api/v1/events/stream` with 200 and `Content-Type: text/plain`
- **WHEN** the app connects
- **THEN** within 2 seconds the status line reads `Not connected: <address> is not a Kaban server`

#### Scenario: Address refused
- **GIVEN** the stand-in answers every request with 421 and a JSON `error` body
- **WHEN** the app connects
- **THEN** the status line reads `Not connected: the server at <address> refused this address`

### Requirement: Server errors count as unreachable
A 5xx answer (status 500 to 599) to any of the app's own requests SHALL count exactly like a failed connection, never as not a Kaban server: the same 10 seconds keeping the last count and icon after a loss, then the reason `unreachable` (`Not connected: can't reach <address>`), and the same retry schedule.

Check: automated, with the stand-in answering 5xx, the status line, and `connection` and `badge` log entries.

#### Scenario: Server errors from launch
- **GIVEN** the stand-in answers every request with 503
- **WHEN** the app is launched pointed at it and runs for 15 seconds
- **THEN** the status line reads `Not connected: can't reach <address>`, the log has `state not-connected <address> unreachable`, and no `state not-connected <address> not-kaban` entry is written

#### Scenario: Short server error keeps the count
- **GIVEN** the app is connected with 2 waiting
- **WHEN** the stand-in closes the stream and answers every request with 500 for 4 seconds, then answers normally again with the same cards
- **THEN** the app is connected again within 11 seconds of the stand-in answering normally, and no `badge none`, `icon not-connected` or `state not-connected` entry is written

#### Scenario: Lasting server error
- **GIVEN** the app is connected with 2 waiting
- **WHEN** the stand-in closes the stream and from then on answers every request with 503
- **THEN** between 10 and 12 seconds after the stream closed the log has `state not-connected <address> unreachable`, `icon not-connected` and `badge none`, the status line reads `Not connected: can't reach <address>`, and the stand-in keeps receiving stream requests on the retry schedule

#### Scenario: Server error from the stream only
- **GIVEN** the app is not connected, and the stand-in answers `GET /api/v1/events/stream` with 502 and every other request normally
- **WHEN** the app makes its next attempt
- **THEN** the status line reads `Not connected: can't reach <address>`, never `is not a Kaban server`

### Requirement: Changing the address
When the server address is changed in settings, the app SHALL close its stream, forget every waiting card, and connect to the new address at once.

Check: automated, with two stand-ins and the settings window.

#### Scenario: Switch servers
- **GIVEN** the app is connected to stand-in A with 2 waiting cards, and stand-in B has 5
- **WHEN** the owner changes the server address to B's in the settings window
- **THEN** A sees its stream closed, B receives a stream request within 1 second, and the status line shows 5 waiting within 3 seconds

### Requirement: Reading the stream
The app SHALL read every stream message only for its own SSE `id` field and its event type, as spec `waiting-cards`, "Which events call for a read", and "Silent stream" say. It SHALL ignore comment lines, unknown event types, unknown keys and data of any form, without losing the connection.

Check: automated, with the stand-in sending messages of each kind.

#### Scenario: Noise on the stream is ignored
- **GIVEN** the app is connected with 0 waiting
- **WHEN** the stand-in sends a comment line, a message of type `card.created` without an id, a `card.moved` message with id `E2` whose data is `not json`, and then moves a known card to `verify` with event `E3`
- **THEN** the status line shows 1 waiting and the log has no new `state` entry

### Requirement: No stuck connecting
The app SHALL be connecting only during the 10 seconds after a launch, an address change or a loss while connected. An attempt made while not connected SHALL leave it not connected unless it succeeds; if it fails, even after its stream opened, the reason SHALL be that failure's within 2 seconds, logged when it changes. A stream's end arriving with an overview answer SHALL be handled first.

Check: automated, with the stand-in, the status line and `connection` log entries.

#### Scenario: Overview read fails after the stream opens
- **GIVEN** the app is not connected with reason `unreachable`, and the stand-in now answers the stream normally but the overview request with 200 and `text/html`
- **WHEN** the next attempt opens the stream
- **THEN** within 2 seconds of that answer the log has `state not-connected <address> not-kaban`, no `state connecting` entry is written, and the stand-in keeps receiving attempts on the retry schedule, every 10 seconds counted from each answer

#### Scenario: Board list fails after the stream opens
- **GIVEN** the app is not connected with reason `unreachable`, and the stand-in now answers the stream and the overview normally and `GET /api/v1/boards` with 404 and a JSON `error` body
- **WHEN** the next attempt opens the stream
- **THEN** within 2 seconds of the overview's answer the log has `state connected <address>`, no `state connecting` entry is written, and the stand-in receives no `GET /api/v1/boards`, since the app no longer reads the board list

#### Scenario: Stream opens and closes at once
- **GIVEN** the app is not connected, and the stand-in now, on every attempt, sends the stream's response headers and closes that connection immediately, and holds every overview request for 2 seconds before answering it normally
- **WHEN** the app makes three attempts
- **THEN** the status line never reads `Connecting`, reads `Not connected: can't reach <address>` within 2 seconds after each closure, and no `state connecting` or `state connected` entry is written
- **AND** the stand-in answers no overview request before the stream's closure, so each closure comes first

### Requirement: No redirects
The app SHALL NOT follow a redirect. A 3xx answer to any of its own requests SHALL count as an answer from something that is not a Kaban server (5xx answers: "Server errors count as unreachable"), and the app SHALL send no request to any host or port other than the configured one.

Check: automated, with two stand-ins.

#### Scenario: Redirected overview
- **GIVEN** stand-in A, at the app's address, answers the stream normally and the overview request with 302 and `Location: http://127.0.0.1:<B>/api/v1/overview?group=waiting-on-me&limit=500`, where stand-in B listens
- **WHEN** the app connects
- **THEN** stand-in B receives no request and the status line reads `Not connected: <address> is not a Kaban server`

#### Scenario: Redirected board list
- **GIVEN** stand-in A, at the app's address, answers the stream and the overview normally and `GET /api/v1/boards` with 302 and `Location: http://127.0.0.1:<B>/api/v1/boards`, where stand-in B listens
- **WHEN** the app connects
- **THEN** stand-in B receives no request, A receives no `GET /api/v1/boards`, and the status line reads `Connected to <address>`

#### Scenario: Redirected page check
- **GIVEN** the app is connected to stand-in A, which answers `GET /` with 302 to stand-in B
- **WHEN** the board window opens
- **THEN** stand-in B receives no request and the window shows the not-a-Kaban-server explanation

### Requirement: Event stream line limit
A line of the event stream longer than 1,048,576 bytes, not counting its line end, SHALL make the app close the stream, log `stream-line-too-long <address>`, and reconnect as after a lost connection, with a full read. Lines up to that length SHALL be accepted.

Check: automated, with the stand-in sending long lines.

#### Scenario: Line over the limit
- **GIVEN** the app is connected
- **WHEN** the stand-in sends a `data:` line of 1,048,577 bytes and no line end
- **THEN** within 2 seconds the log has `stream-line-too-long <address>`, and the stand-in receives a new stream request and a full read

#### Scenario: Line at the limit
- **GIVEN** the app is connected with 0 waiting
- **WHEN** the stand-in sends a comment line of exactly 1,048,576 bytes and then a valid event moving a card to `approve`
- **THEN** the status line shows 1 waiting and no `stream-line-too-long` entry is written

### Requirement: One running instance
When the app is launched while a copy with the same bundle identifier is already running for the same user, the new copy SHALL bring the running one to the front and quit within 2 seconds, without sending any request.

Check: automated, by the process list and the stand-in's recorded requests.

#### Scenario: Launched twice
- **GIVEN** the app is running and connected to the stand-in
- **WHEN** a second copy is started with `open -n` on the installed app
- **THEN** within 3 seconds exactly one Kaban process is running, and the stand-in has received no new stream request

### Requirement: What an overview answer must hold
An overview answer SHALL count as Kaban's only when it is a JSON object whose `last_event` is a string or `null` and whose `groups` list holds exactly one object with `group` `waiting-on-me`, with `count` a whole number of zero or more and `entries` a list in which every entry is as "What an overview entry must hold" says. Any other answer SHALL count as not Kaban.

Check: automated, with the stand-in answering malformed overviews, by the status line.

#### Scenario: Missing group
- **GIVEN** the stand-in answers the overview request with 200 and `{"at": "2026-11-28T10:00:00Z", "last_event": null, "groups": []}`
- **WHEN** the app connects
- **THEN** the status line reads `Not connected: <address> is not a Kaban server`

#### Scenario: Count that is not a number
- **GIVEN** the stand-in's overview has `count` `"3"` for `waiting-on-me`
- **WHEN** the app connects
- **THEN** the status line reads `Not connected: <address> is not a Kaban server`

### Requirement: What an overview entry must hold
Each entry of the group `waiting-on-me` SHALL be a JSON object with a `card` object holding `id`, `board`, `title` and `lane` as strings and `lane_revision` as a whole number, and with `board_name` and `lane_name` strings. An entry without any of them, or with one of another type, SHALL make the whole answer count as not Kaban.

Check: automated, with the stand-in answering malformed entries, by the status line.

#### Scenario: Entry without a lane name
- **GIVEN** the stand-in's overview lists one entry whose object has no key `lane_name`
- **WHEN** the app connects
- **THEN** the status line reads `Not connected: <address> is not a Kaban server`

#### Scenario: Entry without a board name
- **GIVEN** the stand-in's overview lists one entry whose object has no key `board_name`
- **WHEN** the app connects
- **THEN** the status line reads `Not connected: <address> is not a Kaban server`

#### Scenario: Card without a lane revision
- **GIVEN** the stand-in's overview lists one entry whose `card` has no key `lane_revision`
- **WHEN** the app connects
- **THEN** the status line reads `Not connected: <address> is not a Kaban server`

### Requirement: Server without the overview
When the stream has opened as Kaban's and the overview answers 404, the app SHALL be not connected at once with the reason `too-old` (spec `activity-log`). As for any loss it SHALL show no badge, say in its connection line that the server is too old, and keep the last known cards listed as last known. It SHALL keep retrying and SHALL NOT read card lists instead.

Check: automated, by the status line, the menu, the log and the stand-in's requests.

#### Scenario: Older server at launch
- **GIVEN** the stand-in answers the stream, `GET /api/v1/boards` and every board's card list as the server's first slice did, and the overview request with 404 and a JSON `error` body
- **WHEN** the app is launched pointed at it
- **THEN** within 2 seconds of the 404 the status line reads `Not connected: the Kaban server at <address> is too old for this app` and the log has `state not-connected <address> too-old`, `icon not-connected` and `badge none`
- **AND** the stand-in receives no request for a path starting with `/api/v1/boards`, and keeps receiving stream requests on the retry schedule

#### Scenario: Server updated
- **GIVEN** the app is not connected with reason `too-old`
- **WHEN** the stand-in starts answering the overview with 2 waiting cards
- **THEN** the app is connected within 11 seconds, the status line reads `Connected to <address> · 2 waiting`, and the log has `icon connected` and `badge 2`

#### Scenario: Server replaced by an older one
- **GIVEN** the app is connected with 2 waiting
- **WHEN** the stand-in closes the stream and from then on answers the overview with 404
- **THEN** within 2 seconds of the first 404 the log has `state not-connected <address> too-old`, `icon not-connected` and `badge none`, without waiting the 10 seconds a loss otherwise keeps the count
- **AND** the status line reads `Not connected: the Kaban server at <address> is too old for this app`, and the menu bar item's menu, with the item on, is headed `Last known: 2 waiting (not connected)` and still lists the 2 card entries

### Requirement: Silent stream
Once the stream of a connection has carried at least one `stream.ping` message, the app SHALL count the connection as lost when 15 seconds pass without any byte arriving on that stream: it SHALL close the stream, log `stream-silent <address>`, and reconnect as after any loss, with a full read. A stream that has carried no ping SHALL NOT be judged by its silence.

Check: automated, with the stand-in keeping a connection open without sending, by the log and its recorded requests.

#### Scenario: Stream goes silent
- **GIVEN** the app is connected and the stand-in has sent `stream.ping` every 5 seconds for 20 seconds
- **WHEN** the stand-in stops sending anything on the stream but keeps the connection open
- **THEN** between 15 and 17 seconds after the last byte it sent, the log has `stream-silent <address>`, the stand-in sees that connection closed, and it receives a new stream request on the retry schedule followed by a full read

#### Scenario: Quiet stream with pings
- **GIVEN** the app is connected
- **WHEN** for 60 seconds the stand-in sends only `stream.ping` messages, every 5 seconds
- **THEN** no `stream-silent` entry is written and the stand-in receives no new stream request

#### Scenario: Busy stream without pings
- **GIVEN** the app is connected, and the stand-in has sent no `stream.ping` but an event every 5 seconds for 30 seconds
- **WHEN** the stand-in stops sending anything for 60 seconds, keeping the connection open
- **THEN** no `stream-silent` entry is written and the stand-in receives no new stream request

#### Scenario: Silence while connecting
- **GIVEN** the app is connected, the stand-in sends `stream.ping` every 5 seconds, and the stand-in then stops sending and answers no request for 30 seconds while keeping its connections open
- **WHEN** the app notices the silence
- **THEN** the log has `stream-silent <address>`, then `state connecting <address>`, and 10 to 12 seconds after `stream-silent` it has `state not-connected <address> unreachable`, `icon not-connected` and `badge none`
