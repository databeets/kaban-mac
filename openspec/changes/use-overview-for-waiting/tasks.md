# Tasks

Start only after the server's `add-overview`, `add-runs`, `add-card-comments`, `add-stream-ping` and `add-actor-identity` are built and archived, and this repo's `add-waiting-badge-and-board-window` is archived. A separate verifier writes the black-box checks from the scenarios in `specs/`, in its own repo; they are not part of these tasks, and the builder does not see, write or edit them. "The quality gate" means `scripts/test.sh`, exiting 0. Tasks marked **(person)** need someone at the Mac's screen; every other task is done from the command line. Do not launch the app while another on-screen test uses the display.

## 1. Before building

- [ ] 1.1 Re-read the archived specs `waiting-cards`, `server-connection`, `question-banners`, `dock-badge`, `menu-bar-item`, `board-window`, `app-settings` and `activity-log` under `openspec/specs/`, and the server's archived `overview`, `card-events` (with the ping) and `card-comments` specs; verify every MODIFIED requirement here still matches its archived text apart from this change's own edits, and that the overview entry still has exactly `card`, `lane_name`, `lane_entered` and `reasons`, noting any difference in this change before going on
- [ ] 1.2 Run the quality gate on the unchanged repo; verify it exits 0, so later failures belong to this change

## 2. Core: stream messages and the overview

- [ ] 2.1 Give `SSEMessage` its own id (`hasOwnID`, design decision 7) and change `EventStream` to `run(onMessage:onBytes:)` yielding `StreamMessage { ownID, isPing }` without decoding data; verify unit tests: a ping after an event has no own id, an `id:` line with a NUL is ignored, an empty `id:` line is not an own id, comments and unknown types are passed on or skipped as the design says, `onBytes` is called for every chunk, and the line limit and 8 MiB tests still pass
- [ ] 2.2 Add `Overview.swift`: `OverviewAnswer`, `OverviewEntry`, `KabanDecoding.overview(from:)` and the event id ordering by Unicode scalars (design decision 1); verify unit tests for every scenario of `server-connection` "What an overview answer must hold" and "What an overview entry must hold" and `waiting-cards` "What the app reads from an answer" and "Open questions may be absent", plus ids `1764324000000-000009` before `1764324000000-000010` and a second `waiting-on-me` group refused
- [ ] 2.3 Add `KabanClient.overview()` sending exactly `GET /api/v1/overview?group=waiting-on-me&limit=500`, with `ClientError.noOverview` for a 404 to it, and remove `cards(board:)`, `cardsPath`, `CardSnapshot`, `MoveEvent` and their decoding (design decision 2); verify unit tests over the fake transport: the exact URL and query, no `Origin`, no `Authorization`, no body, 404 as `noOverview`, 503 as a server error, 302 and 400 as not Kaban, and that nothing in the package still names `/cards`
- [ ] 2.4 Add `RereadReason.event` (removing `newBoard`), `NotConnectedReason.tooOld` (`too-old`) and `ActivityEntry.streamSilent(address)` to `ActivityLog.swift`; verify unit tests show `reread event`, `state not-connected http://127.0.0.1:4100 too-old` and `stream-silent http://127.0.0.1:4100` exactly, and that no entry type takes a lane name

## 3. Core: when to read, and the waiting set

- [ ] 3.1 Add `ReadScheduler` (design decision 3); verify unit tests as call sequences for every scenario of `waiting-cards` "Which events call for a read", "Messages without an id call for no read", "Events during a read" and "One read at a time", including `null` `last_event`, events equal to and older than `last_event`, and an interval falling due while a request is open
- [ ] 3.2 Rewrite `WaitingStore` over overview answers (count, entries in order, `complete`, asks keyed by card and `lane_revision`, the asking-first order, board names with the key as fallback; design decision 5), and remove `Lane.waiting`, `isWaiting` and `waitingRank`; verify unit tests for `waiting-cards` "What waiting means", "Full read on connecting", "What the app knows about a waiting card" and "Answers that list fewer cards than they count"
- [ ] 3.3 Add the banner decisions to `WaitingStore` (baseline, live, after an outage, withdraw-then-post on a higher `lane_revision`, no withdrawal on a cut answer); verify unit tests for every scenario of `question-banners` "What a question is", "Banner for a new question", "No banner for what is already known", "Questions that arrived during an outage", "Banner removed when the question is answered", "Leftover banners at launch" (the set handed to the sweep) and "Summary banner withdrawn", and that four new asks from one read reach `BannerBatcher.addFound` together

## 4. Core: the supervisor

- [ ] 4.1 Rebuild `ConnectionSupervisor`'s attempt as in design decision 4 (stream, connect read of overview and board list, reader task driven by the scheduler, 60-second timer restarted by every answered read), removing the `Job` queue, `readingBoards`, the title wait and the five-minute read; publish after reads and state changes only; verify unit tests with a fake client on a fake clock: request order and counts on connecting, one more read per event, `reread connect`, `reread event` and `reread periodic` at the right moments, no `reread periodic` while events come every 30 seconds, and the existing state, retry, `Try again`, wake and address-change tests still pass
- [ ] 4.2 Add the board names rule (design decision 6); verify unit tests for every scenario of `waiting-cards` "Board names", and that a failing board list loses the attempt like any request
- [ ] 4.3 Add the too-old reason: `noOverview` enters `notConnected(.tooOld)` at once through `immediateReason`, retries continue, and `ExplanationChooser` treats it like unreachable (design decisions 1 and 8); verify unit tests for `server-connection` "Server without the overview" (all three scenarios), `activity-log` "Too old logged once" and `dock-badge` "Server too old" (the Dock state and its entries)
- [ ] 4.4 Add the silence task (design decision 7); verify unit tests on a fake clock for every scenario of `server-connection` "Silent stream" and `activity-log` "Silent stream logged": loss between 15 and 16 seconds after the last byte once a ping was seen, none without a ping, none while pings or events flow
- [ ] 4.5 Add the burst test of design decision 10 (2,000 events against a fake server holding 3,000 cards, 500 listed, answering in 0.2 s); verify it asserts at most 10 overview requests, never two open at once, the final count and no state change, and that its wall time is under 2 seconds
- [ ] 4.6 Change the loopback integration test to serve the overview, the board list and pings; verify it connects, counts, follows a move within 2 seconds, survives the stream closing, recounts after a restart with changed cards, and reports `too-old` for a server answering 404 at the overview

## 5. The app

- [ ] 5.1 Show `<board name> · <lane name>` under each card in `MenuBarContent` and `WaitingListView`, take `and N more` from the count, and add `Texts.reason(.tooOld)` and `Texts.cardPlace` (design decision 8); verify unit tests for the texts, the status line and the menu connection line of every reason, and the and-N-more number for a count of 620 with 500 listed
- [ ] 5.2 Update `README.md`: "What it needs from the Kaban server" (the four requests, the overview's `waiting-on-me` group, pings), "Using the app" (what the badge counts, banners for open questions, the lane name, the too-old message, the 60-second read instead of five minutes), and the activity log's new entries; verify `grep -n "five minutes\|Approve, Verify or Needs input\|boards/<board>/cards" README.md` prints nothing that describes this app's current behaviour
- [ ] 5.3 Update `docs/manual-steps.md` for the steps whose expected results change (banner text for an open question on another workflow's gate; the menu's second line); verify by reading it against the `question-banners` and `menu-bar-item` scenarios marked manual
- [ ] 5.4 Run the quality gate on the whole repo; verify it exits 0
- [ ] 5.5 Check the repo for personal data and absolute local paths (`git grep` for the home directory prefix, e-mail addresses and team ids); verify nothing is found

## 6. Against a real server

- [ ] 6.1 Install the Release build (`scripts/build.sh && scripts/install.sh`), run it against a real Kaban server with the overview on an empty data directory, create board `alpha` without a workflow and board `docs` with the `document-review` example, and move cards through every lane of both with `curl`; verify that the status line, the menu bar item and the board window's list agree with `GET /api/v1/overview?group=waiting-on-me` at each step, and that the activity log has one `reread event` per read and no `reread new-board` **(person, to watch the screen)**
- [ ] 6.2 With the same server, add a question to a card in `approve` and to one in `awaiting-decision`, then answer both; verify by eye that each banner shows `Needs your answer`, the board's name and the card's id and title, and that both are removed from Notification Centre after the answers **(person)**
- [ ] 6.3 Point the installed app at a server without the overview (the server's build before `add-overview`, on another port, through `-serverAddress`); verify by eye the status line, the menu's connection line, the black Dock icon without a badge, and that the log has `state not-connected <address> too-old` **(person, to look at the Dock)**

## Workflow follow-up

- Hand the installed app to the verifier; failures are fixed in this repo, never in the checks.
- Archive this change after `add-waiting-badge-and-board-window`, once the owner has accepted the checks' results.
- If the server's overview entry later carries the board's name, a follow-up change drops the board list read (design decision 6).
