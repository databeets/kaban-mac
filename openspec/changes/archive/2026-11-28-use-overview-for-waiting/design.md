# Design

## Context

See `proposal.md` for why and what, and the eight delta specs for behaviour. This change is built on the code of `add-waiting-badge-and-board-window`, after that change is archived. What exists in `KabanCore` today and matters here:

- `ConnectionSupervisor` (an actor) runs one attempt at a time: it opens the stream through `KabanClient.openEventStream()`, then, in a task group, runs the stream (`EventStream.run(onMove:)`), the full read (`GET /api/v1/boards` and then every board's cards) followed by a queue of `Job`s (`newBoard`, `titles`, `periodic`), and a five-minute periodic timer. It publishes a `ConnectionSnapshot` after every event and every read, and logs `count` when the count changes.
- `WaitingStore` holds a record (lane, revision, title) for every card of every board, merges events by revision, stages events during reads (`recorded`, `fullReadsInFlight`, `boardReadsInFlight`), counts the three lanes of `Lane.waiting`, keeps `questions` (cards in `needs-input` with their revision) and returns `BannerDecision`s. `waitingCards` sorts every waiting card on every call. That sort, and a snapshot published per event, are what made 2,000 events against 3,000 cards take about 18 seconds: each event costs work in proportion to the cards held.
- `SSEParser` implements the SSE framing; it keeps `lastEventID` across messages, as the SSE standard's "last event ID buffer" does, so a message dispatched after an event carries that event's id even when it has no `id` line of its own. `EventStream` decodes only `card.moved` messages into `MoveEvent`s.
- `KabanClient` has `boards()`, `cards(board:)`, `checkWebApp()` and `openEventStream()`, with `check(_:)` turning statuses into `ClientError`s; `ConnectionSupervisor.immediateReason` maps `refused` and `notKaban`/`badStatus` to an immediate not-connected reason.
- `Texts.menuEntry(card)` writes each menu entry as one title, `<id>  <title> — <board name>`, which is the menu item's accessible text (first change, `menu-bar-item`, "A waiting card is read out with its board"); `WaitingListView` shows `cardLine` and the board's name as two texts in one combined accessibility element.
- `BannerBatcher` (one-second batch, summary above three) and the notifier's address-change guards are kept unchanged; `BannerLedger` and the notifier side are untouched.

The server's contract is `add-overview`'s spec `overview` and its design decisions 1 and 6, `add-stream-ping`, and the standing card and event specs (see proposal, Impact).

## Goals / Non-Goals

**Goals:**

- Work per read, not per event: an event costs a parse, a string comparison and a flag, and nothing in proportion to the number of cards.
- One small, pure piece of logic for "when to read" that unit tests drive on a fake clock, separate from the network.
- Keep everything the first change built around the count (states, retries, Dock, menu, window, banners' delivery) as it is.

**Non-Goals:**

- No reading of workflows, card lists, runs or comments; no use of `reasons`, `lane_entered`, `at` or the other groups.
- No cache of the overview between launches (spec `waiting-cards`, "No data kept between launches", stands).
- No change to the board window's page check or explanations, the notifier, the login item or settings.

## Decisions

### 1. The contract boundary

The app's own requests, all `GET`, with no `Origin`, no `Authorization` and no body (spec `server-connection`, "Read-only requests"):

| Request | When | What the app reads | What it ignores |
| --- | --- | --- | --- |
| `/api/v1/events/stream` | first, on every attempt | status 200 and `Content-Type: text/event-stream`; per message only whether it has its own non-empty `id` line, that id, and whether its event type is `stream.ping`; that bytes arrive | data of every message; every other event type's meaning; comment lines |
| `/api/v1/overview?group=waiting-on-me&limit=500` | after the stream's headers; then per "When to read" | `last_event` (string or `null`); in `groups`, the one object whose `group` is `waiting-on-me`: `count`, and per entry `card.id`, `card.board`, `card.title`, `card.lane`, `card.lane_revision`, `card.open_questions` (optional), `board_name`, `lane_name` | `at`; every other group; `reasons`, `lane_entered`; every other card key (`run`, `comment_count`, `revision`, …); any key added later |
| `/` | the board window's page check | unchanged | unchanged |

These three are all the app's own requests. `GET /api/v1/boards` and `GET /api/v1/boards/<key>/cards` are no longer sent: the entry carries the board's name (`board_name`, from the server's amended `add-overview`), and nothing else in the app needs the board list. The query string is fixed and written in that order, so the stand-in can match it exactly.

Decoding (`KabanDecoding.overview(from:)`, replacing `cards(from:)` and `moveEvent(from:)`): `JSONSerialization`, as today, so unknown keys cost nothing and need no model. The checks of spec `server-connection`, "What an overview answer must hold" and "What an overview entry must hold", and spec `waiting-cards`, "Open questions may be absent": a missing or mistyped required key throws `NotKabanError`, which `KabanClient.overview()` turns into `ClientError.notKaban`. `count` is read with the existing `integer(_:)` (no booleans, no fractions) and must be zero or more. Exactly one `waiting-on-me` element is required; a second one is not Kaban. Nothing checks `count` against the number of entries: a `count` above it is the cut answer of spec `waiting-cards`, "Answers that list fewer cards than they count", and a `count` below it is believed as the count while the entries are still listed.

Statuses (`KabanClient.check(_:)` unchanged, plus one case): for the overview request only, a 404 throws the new `ClientError.noOverview`. `immediateReason` maps it to the new `NotConnectedReason.tooOld` (log word `too-old`), so it enters not connected at once, like `notKaban`. Every other status keeps its classification: 5xx unreachable, 3xx and other 4xx not Kaban, 421 and 403 refused.

Event ids are compared with Swift's `String` comparison of their Unicode scalars (`a.unicodeScalars.lexicographicallyPrecedes(b.unicodeScalars)`), not `String.<`, whose ordering of grapheme clusters is not specified as code point order. For the server's ids (ASCII digits and a hyphen) both agree; the explicit form says what the spec says.

### 2. What goes away from the first change's reading code

Removed from `KabanCore`: `KabanClient.cards(board:)`, `cardsPath(board:)`, `CardSnapshot`, `MoveEvent`, `KabanDecoding.cards(from:)` and `moveEvent(from:)`; `KabanClient.boards()`, `boardsPath`, `BoardInfo` and `KabanDecoding.boards(from:)`; in `WaitingStore` the per-card records, `merge`, `recorded`, `overlayRecorded`, `beginFullRead`/`abandonFullRead`/`beginBoardRead`/`abandonBoardRead`, `applyCards`, `applyBoardList`, `readBoards`, `boards`, `EventOutcome` and `ReadRequest`; in `ConnectionSupervisor` the `Job` enum and its queue, `readingBoards`, `awaitingTitle` and the title-wait logic (`titleReadPending`, `releaseAwaiting`, `releaseAllAwaiting`), and `periodicReread` of 300 seconds; in `Lanes.swift` the set `Lane.waiting`, `isWaiting` and `waitingRank` (a `Lane` stays an opaque string; `Lane.needsInput` stays, for the ask rule). `RereadReason.newBoard` goes; `event` comes. Their unit tests go with them (`WaitingStoreTests`, parts of `SupervisorTests` and `ReviewFixTests`), replaced by the tests of tasks 2 to 4.

The title wait goes because every entry carries its card's title: a banner is never posted without one.

### 3. When to read: `ReadScheduler`

A value type in `KabanCore/Sources/KabanCore/ReadScheduler.swift`, pure, with no clock or network:

```
state:  open: Bool            an overview request is open
        lastEvent: String??   the applied answer's last_event (.none before the first answer)
        newestSeen: String?   the newest event id received while a request is open

event(id) -> Action           .read when not open and the id calls for a read; otherwise records it
answered(lastEvent) -> Action .read when newestSeen sorts after lastEvent (or lastEvent is null)
failed()                      the attempt is over; the supervisor discards the scheduler with the attempt
intervalElapsed() -> Action   .read when not open; otherwise nothing: the periodic read is dropped
```

"Calls for a read" is spec `waiting-cards`, "Which events call for a read": own id, sorting after `lastEvent`, or `lastEvent` `null`. While a request is open, an event only updates `newestSeen` (it cannot be compared with an answer not yet received); when the answer arrives, one more read follows if `newestSeen` sorts after the answer's `last_event` or that is `null` ("Events during a read"), and none otherwise. When the 60 seconds fall due while a request is open, the periodic read is dropped, not kept waiting: the open request's answer restarts the timer (decision 4), so the next periodic read comes 60 seconds after that answer (spec `waiting-cards`, "Periodic re-read", as decided after the code review). Only a read wanted because of an event waits. So at most one request is open and at most one waits, whatever the number of events: that is "One read at a time" and "Bursts of events" in one place.

The supervisor owns one scheduler per attempt, created when the stream's headers arrive, so a reconnect, `Try again`, a wake or an address change, which already cancel the attempt's task group and bump `generation`, end the open read and its scheduler together. The connect read is the scheduler's first `.read`.

Rejected: keeping the `AsyncStream<Job>` queue with deduplication. It already coalesces identical jobs, but "an event during a read leads to one more read only if it is after that read's answer" needs the answer's `last_event` at the moment of deciding, which a queue entry made earlier does not have. Rejected: debouncing events by time (for example 100 ms of quiet before a read). It adds latency to every single move and still needs the one-at-a-time rule for slow answers.

### 4. The supervisor's attempt, after this change

```
open stream (headers within 10 s)                       unchanged
scheduler = ReadScheduler(); read(.connect)   the connect read is the overview alone
task group:
  stream task:   for each message: note bytes; if ping: pingSeen = true
                 if own id: act on scheduler.event(id)
  reader task:   loop over a single-element signal: perform one read at a time
                   log `reread <reason>`; GET overview
                   apply to WaitingStore; publish; act on scheduler.answered(last_event)
                   restart the 60-second timer
                 after the connect read: markConnected (unchanged)
                 the stream task's end is handled before an answer that is ready at the same time
                 (checked again before applying an answer and before markConnected)
  timer task:    sleep 60 s from the last answered read; act on scheduler.intervalElapsed()
  silence task:  every 1 s: if pingSeen and now - lastByte >= 15 s: throw StreamSilent
```

The reader task waits on an `AsyncStream<Void>` with `bufferingPolicy: .bufferingNewest(1)`, yielded only when the scheduler says `.read`; the scheduler, not the buffer, guarantees one waiting read, and the buffer only wakes the task. The timer is a task cancelled and recreated after each answered read (on the injectable `Clock`, so unit tests run it in milliseconds). Any thrown error ends the group and goes to `lost(_:_:)` as today; `StreamSilent` logs `stream-silent <address>` there, like `StreamLineTooLong`.

`publish()` is called after each applied answer and on state changes, never per event. That, with the scheduler, is the fix for the burst defect: 2,000 events cost 2,000 parses and comparisons, and a handful of reads.

### 5. The waiting set: `WaitingStore`, rewritten small

`WaitingStore` keeps its name and its place as the pure value the supervisor feeds:

- `apply(answer: OverviewAnswer, kind: ReadKind) -> [BannerDecision]`, where `ReadKind` is `.baseline` (the first full read after launch or an address change), `.afterOutage` (the first read after a reconnect) or `.live`.
- It holds `count` (the answer's `count`), `entries` (in the answer's order, at most 500), `complete` (`count == entries.count`, or fewer), and `asks: [CardRef: Int]`, the asks it holds as asking, keyed by card with their `lane_revision`.
- `waitingCards` is computed once per `apply` and stored: a stable partition of the entries into asking and not asking, each keeping the answer's order (spec `waiting-cards`, "What the app knows about a waiting card"). With at most 500 entries this is microseconds; it is not recomputed per event, because events no longer touch the store.
- `WaitingCard` gains `laneName: String` and `asks: Bool`; `boardName` is the entry's `board_name`.
- The count logged as `count <n>` and shown everywhere is the answer's `count`, so a badge of 1234 needs only 500 entries.

**Asks and banner decisions** (spec `question-banners`, "What a question is" and the modified requirements):

- An entry asks when `card.lane == "needs-input"` or `open_questions` is not empty. Its ask key is `(CardRef, lane_revision)`.
- `.baseline`: the first overview read answered after a launch or an address change. `asks` becomes exactly the answer's asks; no decision. After a launch, the leftover-banner sweep (decision 11 of the first change) runs on this answer (spec `question-banners`, "Leftover banners at launch"): it withdraws every leftover summary, and every leftover card banner whose card the answer lists without asking or, when the answer is complete, does not list. Each other leftover card (listed as asking, or unlisted by a cut answer) is added to `asks` by card with an unknown `lane_revision`, matching any `lane_revision` once, so it is not posted again and the usual withdrawal rules end it later. A card the cut answer left out and that asks gets a banner when a later answer lists it (the known limit of spec `question-banners`, "No banner for what is already known").
- `.live` and `.afterOutage`: for every asking entry whose key is not in `asks` → `post` (and, if `asks` held that card under a lower `lane_revision`, `withdraw` first); for every key in `asks` whose card is listed but no longer asks, or is listed under another `lane_revision` → `withdraw`; for every key whose card is not listed → `withdraw` only when the answer is complete. Then `asks` is the new set (keeping unlisted cards of a cut answer).
- `.afterOutage` is the same comparison against the `asks` held at the loss, which is what the first change's `beforeOutage` did by revision. The store keeps `asks` through the outage untouched (no read changes it), so nothing extra is stored.
- On an address change, `reset()` empties everything, as today.

Decisions go to the existing `handle(_:found:)` path: posts from one read are "found together" (`batcher.addFound`), so more than three from one read make one summary; posts from successive reads within a second meet in the batcher's one-second window as today.

Rejected: identifying an ask by `lane_entered` (whole seconds; a card moved out and back within one second would look unchanged), by the card's `revision` (any edit raises it, so a title change would post a second banner), or by the newest open question's id (a card in `needs-input` that gains a first question would get a second banner for the same wait).

### 6. Board names come from the entry

Each entry's `board_name` is the board's name; the app keeps no board list and sends no `GET /api/v1/boards`. A full read, at connecting as later, is the overview request alone, and the attempt is connected once it has succeeded with the stream still open (spec `server-connection`, "Connected state"). A board renamed or created on the server shows its name in the next answer, with no rule of its own.

Rejected: keeping the board list for names (the plan before the amendment), with a read per attempt and one for each unknown key; it is no longer needed and was the only request outside the overview.

### 7. The stream reader

- `SSEParser` reports each message's own id: `SSEMessage` gains `hasOwnID: Bool` (an `id` line without a NUL was seen since the last dispatch), and `id` is that line's value. The last event ID buffer is still kept, unused, so the framing stays the standard's.
- `EventStream.run(onMessage:onBytes:)` replaces `run(onMove:)`: it calls `onBytes()` for every chunk taken and `onMessage(StreamMessage)` for each dispatched message, with `StreamMessage { ownID: String?, isPing: Bool }`. `isPing` is `event == "stream.ping"`. No message data is decoded.
- The 8 MiB unread bound and the 1,048,576-byte line limit stay as they are. A burst of 2,000 events of about 300 bytes is about 600 KB, far below the bound, and is read as fast as it arrives because per-message work is constant.
- Silence (spec `server-connection`, "Silent stream"): the supervisor records `lastByte = clock.now()` in `onBytes` and `pingSeen = true` on the first ping of the attempt; the silence task checks once a second, so the loss is seen 15 to 16 seconds after the last byte. Any byte counts, a comment or a partial line included. The stream's one-day idle timer stays.

Rejected: judging silence before the first ping, which would reconnect every 15 seconds against a server that sends none; and resetting a 15-second timer on every chunk, which is a timer per chunk in a burst.

### 8. What the app target changes

- `Texts.menuEntry(card)` becomes `<id>  <title> — <board name> · <lane name>`, still the menu item's one title and so its accessible text (spec `menu-bar-item`, "Menu contents" and "A waiting card is read out with its board"). `WaitingListView`'s second text becomes `Texts.cardPlace(card)`, `"<board name> · <lane name>"`, inside the existing combined accessibility element, so the list item's text holds all four (spec `board-window`, "Waiting list in the explanation"). In both, `and N more` uses `snapshot.count - min(10, listed)` instead of the listed count, so a cut answer reads right (spec `waiting-cards`, "Answers that list fewer cards than they count").
- `Texts.reason(.tooOld)`: `the Kaban server at <address> is too old for this app`; the status line and the menu's connection line both use it (spec `app-settings`, "Status line"; spec `menu-bar-item`, "Menu contents").
- `ExplanationChooser`: `.notConnected(.tooOld)` is handled like `.notConnected(.unreachable)`, so the board window follows its own page check (spec `board-window`, "Explanation follows the page check", unchanged).
- `DockTile`, `Notifier`, `AppModel`, `BoardWindow`'s cases, the accessibility identifiers of the first change's decision 15: unchanged. No new identifier: the lane name is inside the existing menu entries and `board.waitingList`.

### 9. Where things sit

```
KabanCore/Sources/KabanCore/
  Overview.swift          new: OverviewAnswer, OverviewEntry, decoding (decision 1), EventID ordering
  ReadScheduler.swift     new: decision 3
  WaitingStore.swift      rewritten: decision 5
  ConnectionSupervisor.swift  attempt as in decision 4; silence
  KabanClient.swift       overview(), noOverview; boards() and cards() removed
  SSEParser.swift         hasOwnID
  EventStream.swift       run(onMessage:onBytes:)
  Models.swift            BoardInfo, CardSnapshot, MoveEvent and their decoding removed
  Lanes.swift             waiting set and ranks removed
  ActivityLog.swift       RereadReason.event, NotConnectedReason.tooOld, .streamSilent(address)
  Presentation.swift      Texts.reason(.tooOld), Texts.menuEntry with the lane, Texts.cardPlace, ExplanationChooser, and-N-more count
App/
  MenuBarContent.swift, BoardWindow.swift   the lane's name and and-N-more
```

`KabanCore` still imports Foundation only. **No third-party dependency.**

### 10. Tests the builder writes

Swift Testing, in `KabanCore/Tests/KabanCoreTests/`, over the fake transport and the fake clock of the first change:

- decoding of the overview: every scenario of "What an overview answer must hold", "What an overview entry must hold", "Open questions may be absent", "What the app reads from an answer";
- `ReadScheduler`: every scenario of "Which events call for a read", "Messages without an id call for no read", "Events during a read" and "One read at a time", as sequences of calls;
- `WaitingStore`: "What waiting means", "Full read on connecting", "What the app knows about a waiting card", "Answers that list fewer cards than they count", and every `question-banners` scenario that decides a post or a withdrawal;
- the supervisor with a fake client: request order and count on connecting (the overview alone, no board list), too-old at once and its recovery, the 60-second interval restarted by reads, silence after a ping and not before;
- a burst test: a fake transport holding 3,000 cards' worth of entries (500 listed) answers each overview in 0.2 s of the fake clock, 2,000 events are fed in one chunk sequence; the test asserts at most 10 overview requests, never two open, and the final count, and, on the real clock, that the whole run takes under 2 seconds of wall time;
- the loopback integration test (`IntegrationTests`, first change's task 3.7) changed to serve the overview and pings (and no board list): it connects, counts, follows a move within 2 seconds, survives the stream closing, recounts after a restart with changed cards, and reports too-old for a server answering 404 at the overview.

### 11. Quality gates and build commands

As documented in `README.md` and the first change's design decision 18, from the repository root, each exiting 0:

```
scripts/test.sh                 the gate: swift format lint --strict, swift build -warnings-as-errors,
                                swift test, xcodebuild Release build with warnings as errors, bundle checks
swift test --package-path KabanCore
xcodebuild -project KabanMac.xcodeproj -scheme KabanMac -derivedDataPath build/DerivedData \
  -destination 'platform=macOS,arch=arm64' test
scripts/build.sh && scripts/install.sh
```

The gate's bundle checks do not change: no entitlement, `Info.plist` key or resource changes here.

### 12. Deliberately simple

The builder must not build these:

- No per-kind handling of events, no parsing of event data, no shortcut that skips a read for an event kind that "cannot change" the group.
- No reading of workflows, lane kinds, lane order, card lists, runs, comments or the other overview groups; no use of `reasons` or `lane_entered`.
- No paging past 500 entries; no second request to find the cards beyond them.
- No debouncing timer, no adaptive interval, no backoff on reads beyond the connection's retry schedule.
- No board list read for any reason.
- No new explanation case in the board window for the too-old server, and no fallback to card lists.
- No setting for the interval, the limit or the silence time.

## Risks / Trade-offs

- [Known limit: more than 500 cards waiting. The server lists the 500 that waited longest, so a new ask among the rest gets no banner, and the menu and window show the oldest] → left as it is (proposal, "Known limits"): the count stays exact, no banner is withdrawn on a cut answer, and 500 waiting is far beyond what the app is for.
- [The app depends on the server's amended entry carrying `board_name`] → an entry without it is not Kaban (spec `server-connection`, "What an overview entry must hold"), so a server built from the plan before the amendment shows "not a Kaban server"; task 1.1 confirms the archived server spec has it.
- [A card in Approve or Verify now gets a banner once a question is open on it, which it never did] → intended by the generalisation (proposal, remaining assumption 5); banners can be switched off.
- [Known limit: a workflow whose question lane is not named `needs-input` gets banners only for cards with open questions] → left as it is (proposal, "Known limits"); the entry does not say which lane a workflow's `needs-input` outcome leads to, and reading workflows to find it is out of scope.
- [During a long burst the app reads back to back, so the server computes the overview continuously] → each read is a few milliseconds for the server (its design decision 7) and one in flight at most; this is the overview design's own rule.
- [A server whose clock goes back after a restart gives event ids that sort before `last_event`] → after a restart the app has reconnected and read anyway, and a `null` `last_event` makes every event call for a read; the 60-second read bounds any remaining miss.
- [A server that answers slower than half a second breaks the 2-second bound] → the count is late but never wrong; the server's own spec bounds the overview at one second for 2,000 cards.
- [The silence rule closes a healthy stream on a server whose pings stall for 15 seconds] → a needless reconnect costs one read; the server sends pings every 5 seconds, three in the window.
- [Checks of the first change that relied on card-list reads, `reread new-board` or the five-minute read fail] → listed in the proposal's Impact for the verifier.

- [A real server delivers the overview's answer before the stream's end, both within milliseconds, so the app sees the answer first] → the spec has the stream's end handled first only when both have arrived; if the answer is applied before the end is seen, an attempt made while not connected logs `state connected <address>`, then at once `state connecting <address>` (a loss while connected), and the 10-second rule then leads to `state not-connected <address> unreachable` if the server keeps failing. The scenario "Stream opens and closes at once" holds the answer 2 seconds, so a check never sees this; on a real server it is a harmless short connection in the log.

## Migration Plan

- **Order:** the server's `add-overview` (amended: `board_name` in each entry), `add-runs`, `add-card-comments`, `add-stream-ping` and `add-actor-identity` are built and archived; then the first change of this repo is archived; then this change is built and archived.
- **Deploy:** update the server first. An app with this change against an older server shows `Not connected: the Kaban server at <address> is too old for this app` and the black Dock icon until the server is updated, then connects on its next retry, within about 10 seconds. An app without this change against the updated server keeps working as before (the endpoints it uses stay), counting three lane names.
- **Rollback:** install the previous build with `scripts/install.sh`; it keeps no data, so nothing is migrated either way.
