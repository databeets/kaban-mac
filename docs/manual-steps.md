# Steps that need a person

These steps are prepared as far as a command line can take them. Each needs someone at the Mac: to answer a system prompt, grant a permission, look at the Dock or the menu bar, click, or use Icon Composer. Nothing here was done by an agent. When a step is done, tick its box in the checklist below and write what you saw under "Platform notes" in `README.md`.

The "Task N.N" labels are the numbers of the task lists of the app's first two changes, which are retired (see [`design-notes.md`](design-notes.md)): plain numbers are the first change's (`add-waiting-badge-and-board-window`), and sections that name `use-overview-for-waiting` are the second change's. "Tick N.N" at the end of a section means its box below. Sections whose task has no box are done in code and are kept as steps for checking it again by hand.

## Still to do

- [ ] 1.4 Notifications, the permission prompt, the Dock badge with notifications refused, and whether permission survives a rebuild (section "Task 1.4 and task 4.6").
- [ ] 1.5 What UI tests can reach through the Dock, the menu bar and Notification Centre (section "Task 1.5").
- [ ] 1.7 Dock icon switching as the running app does it, in each icon style, and the icon after quitting (section "Task 1.7").
- [ ] 4.6 A banner from a real server: its text, its removal, clicking it, and the Dock and settings with notifications refused (section "Task 1.4 and task 4.6").
- [ ] 5.2 The app icon in Icon Composer, `Resources/AppIcon.icon` (section "Task 5.2").
- [ ] 5.3 The menu bar mark on a light and a dark menu bar (section "Task 5.3").
- [ ] 6.2 The whole app against a real server, watching the screen (section "Task 6.2").
- [ ] 8.1 Registering a login item with the ad-hoc build, where it is listed, and whether a real login sets the login flag (section "Task 8.1").
- [ ] 8.5 A real log-out and log-in with Open at Login on (section "Task 8.5").
- [ ] 9.1 The hint `Turn on Show in menu bar to see the count without the Dock badge.` with Badge application icon turned off (step 8 of "Task 1.4 and task 4.6").
- [ ] 10.4 After a reinstall, record in "Platform notes" where Kaban is listed in System Settings › General › Login Items & Extensions; whether `Open at Login` still reads on is already recorded.
- [ ] 12.4 With the settings window left open, remove Kaban in Login Items & Extensions, then click back to Kaban: the checkbox reads off and the log has one `login-item` entry.
- [ ] `use-overview-for-waiting` 6.1 Two workflows against a real server with the overview (section "6.1, two workflows").
- [ ] `use-overview-for-waiting` 6.2 Open questions on gate cards (section "6.2, open questions on gate cards").
- [ ] `use-overview-for-waiting` 6.3 A server too old for the app (section "6.3, a server too old for the app").

Commands are run from the repository root unless a step says otherwise. Where a step needs a Kaban server, start one on a scratch data directory, in a second terminal, from the server repository's root:

```
D="$(mktemp -d)"; echo "$D"
KABAN_DATA_DIR="$D" KABAN_PORT=4321 uv run --project server kaban
```

Stop it with Control-C; start it again with the same `KABAN_DATA_DIR` to keep its boards and cards.

and use these shell helpers in the first terminal:

```
B=http://127.0.0.1:4321/api/v1; H='Content-Type: application/json'
board() { curl -s -X POST $B/boards -H "$H" -d "{\"key\":\"$1\",\"name\":\"$2\",\"actor\":\"owner\"}"; echo; }
card()  { curl -s -X POST $B/boards/$1/cards -H "$H" -d "{\"title\":\"$2\",\"actor\":\"owner\"}" | cut -c1-40; }
move()  { curl -s -o /dev/null -w "%{http_code}\n" -X POST $B/boards/$1/cards/$2/move -H "$H" -d "{\"lane\":\"$3\",\"actor\":\"owner\"}"; }
```

Card ids count up from `task-0001` on a fresh data directory. To watch the app's activity log at the same time, in a third terminal:

```
log stream --style compact --predicate 'subsystem == "xyz.databeets.kaban"'
```

Install the current build first, with Kaban not running: `scripts/build.sh && scripts/install.sh`.

## Task 1.4 and task 4.6: notifications, the Dock badge and its setting, and permission after a rebuild

The Dock draws Kaban's badge only while Kaban's notification badge setting is on (confirmed 2026-11-28, see "Platform notes" in `README.md`). These steps check each state.

1. Start the server and create a board and two cards: `board alpha "Alpha project"`, `card alpha "Pick a database"`, `card alpha "Second"`, `move alpha task-0001 implement`, `move alpha task-0002 approve`.
2. **Before the request** (only possible where Kaban has never asked about notifications, for example in a new user account): launch Kaban with nothing listening at its address, `open ~/Applications/Kaban.app --args -serverAddress http://127.0.0.1:4999`, and open Settings (⌘,). It reads `Kaban has not asked to show banners yet` and `Kaban has not asked to show its Dock badge yet`, with no `Open System Settings` button (Kaban is not listed in System Settings yet). Quit Kaban. Where Kaban has already asked, skip this step and note that it was skipped.
3. Launch Kaban pointed at the server, banners on (the default): `open ~/Applications/Kaban.app --args -serverAddress http://127.0.0.1:4321`.
4. After it connects, the system asks whether Kaban may send notifications, unless it already has for alerts, sound and badge. Choose **Allow**. The log has `permission-request alert+sound+badge granted` (or no `permission-request` entry if it had already asked), then a `permission … badge=enabled` entry. The Dock shows the badge `1`. Settings read `Banners are allowed`, with no Dock badge line and no `Open System Settings` button.
5. `move alpha task-0001 needs-input`. A banner appears within 2 seconds: title `Needs your answer`, subtitle `Alpha project`, text `task-0001 Pick a database`. The log shows `posted alpha/task-0001` (or `post-failed alpha/task-0001 <domain> <code>` if the system refused it). The badge reads `2`.
6. Click the banner. The board window comes to the front; the log shows `load http://127.0.0.1:4321/boards/alpha/cards/task-0001` if the server serves pages, or `explain no-web-app` with the server's first slice.
7. `move alpha task-0001 implement`. The log shows `withdrawn alpha/task-0001`; open Notification Centre and check the banner is gone. The badge reads `1`.
8. **Badge turned off in System Settings**, which is also **Badge off, banners on**: move one more card to `approve` so the Dock shows `2`. In System Settings › Notifications › Kaban, turn off **Badge application icon**, then bring Kaban to the front. The log has a `permission` entry with `badge=disabled`; the Dock no longer shows the badge (the log still writes `badge` entries); Settings read `Banners are allowed` and `Dock badges are turned off for Kaban in System Settings`, with an `Open System Settings` button. With `Show in menu bar` off, Settings also show `Turn on Show in menu bar to see the count without the Dock badge.`; turning on `Show in menu bar` removes that text and shows the item with the count (task 9.1). Turn **Badge application icon** back on: the badge `2` returns.
9. Quit Kaban, rebuild and reinstall (`scripts/build.sh && scripts/install.sh`), and launch it again as in step 3. Open Settings: note whether it still reads `Banners are allowed`, or whether the system asks again (the ad-hoc signature changes with every build).
10. **Notifications refused:** in System Settings › Notifications › Kaban, turn off **Allow notifications**. Back in Kaban, `move alpha task-0001 needs-input`. Expected: the log has `skipped alpha/task-0001 not-allowed` and `badge 3`; the Dock shows the white icon with no badge; Settings read `Banners are not allowed in System Settings` and `Dock badges are turned off for Kaban in System Settings`, with an `Open System Settings` button, which opens System Settings at Notifications.
11. Quit Kaban and stop the server. Turn notifications (and the badge) back on for Kaban.

Record in "Platform notes": whether the prompt appeared, whether the banner showed, whether each step's Dock and Settings matched the expected result, and whether permission survived the rebuild. Then tick 1.4, 4.6 and 9.1.

## Task 1.5: what UI tests can reach through the Dock, the menu bar and Notification Centre

The terminal that runs the probe needs Accessibility permission, which only a person can grant.

1. In System Settings › Privacy & Security › Accessibility, add and enable the terminal app you use.
2. Start the server, `board alpha "Alpha project"`, `card alpha "A"`, `move alpha task-0001 approve`.
3. Launch Kaban with its menu bar item on: `open ~/Applications/Kaban.app --args -serverAddress http://127.0.0.1:4321 -showMenuBarItem YES`.
4. Run `swift scripts/probes/ax-probe.swift`. It prints what it finds: the Dock item and its badge (`AXStatusLabel`), the menu bar item and its label, and any banner text in Notification Centre.
5. Close the board window, then run `swift scripts/probes/ax-probe.swift --press-dock`: it presses the Dock item, and the board window should open.
6. For a banner: `move alpha task-0001 implement`, then `move alpha task-0001 needs-input` (after allowing notifications, as in task 1.4), and run the probe while the banner is on screen.
7. Quit Kaban, stop the server, and remove the terminal from the Accessibility list if you do not want it there.

The probe uses the same accessibility tree as Xcode UI tests, but the verifier's UI test runner needs its own permission, granted the same way the first time its tests run. Record which of the four (reading the badge, pressing the Dock item, finding the menu bar item, reading a banner) work in "Platform notes", hand the note to the verifier, and tick 1.5.

## Task 5.2: the app icon in Icon Composer (before task 1.7)

1. Open Icon Composer: `open "/Applications/Xcode.app/Contents/Applications/Icon Composer.app"`, and create a new icon.
2. Add the three layers from `Design/logo/icon-composer/`, back to front: `1-note.svg`, `2-fold.svg`, `3-k.svg`. Keep them square and unmasked, with no extra effects.
3. Set the background fill to solid `#FFFFFF` for the Default appearance. Switch the preview to the Dark appearance and set the background fill to `#FFFFFF` there too, so the Dark variant is the white tile as well.
4. Save it as `Resources/AppIcon.icon` in this repository.
5. Delete the fallback icon set, `Resources/Assets.xcassets/AppIcon.appiconset` (keep `MenuBarMark.imageset`), so that `AppIcon` names only the new file.
6. Run `scripts/test.sh`; it must pass. Then `scripts/install.sh`.
7. With Kaban not running and kept in the Dock, set System Settings › Appearance › icon style to Default, then Dark: take a screenshot of the Dock each time. Kaban's icon should be the white tile in both.

If Icon Composer will not take the same background for both appearances, keep the fallback icon set and note it. Tick 5.2.

## Task 1.7: Dock icon switching, as the running app does it

Needs the icon from task 5.2 (or the fallback) installed.

1. Start the server, `board alpha "Alpha project"`, `card alpha "A"`, `move alpha task-0001 verify`. Keep Kaban in the Dock.
2. Set the icon style to Default. Launch Kaban: `open ~/Applications/Kaban.app --args -serverAddress http://127.0.0.1:4321`. The Dock shows the white tile with badge `1`. Screenshot.
3. Stop the server (Control-C) and wait 12 seconds: the Dock shows the black tile with no badge; the log shows `icon not-connected` and `badge none`. Screenshot. Check that it is the same size and corner shape as the icons beside it.
4. Start the server again with the same `KABAN_DATA_DIR` and port: within a few seconds the white tile returns with badge `1`. Screenshot.
5. Stop the server again, wait for the black tile, then quit Kaban (⌘Q): the Dock item should show the white tile without a badge. Screenshot.
6. Repeat steps 2 and 3 with the icon style set to Dark, then Tinted. The running app's tiles should look exactly as in Default; the bundle icon of step 5 is white in Default and Dark (Tinted is the system's own rendering).

Record the results in "Platform notes" and tick 1.7.

## Task 4.1: the settings window, with Accessibility Inspector

1. Open Accessibility Inspector: `open "/Applications/Xcode.app/Contents/Applications/Accessibility Inspector.app"`.
2. Launch `open ~/Applications/Kaban.app --args -serverAddress http://127.0.0.1:4999 -showMenuBarItem YES -showBanners NO` (nothing needs to listen on 4999) and press ⌘,. Inspect: `settings.serverAddress` shows `http://127.0.0.1:4999`, `settings.showMenuBarItem` is on, `settings.showBanners` is off, `settings.status` reads `Connecting to http://127.0.0.1:4999…` and, after 10 seconds, `Not connected: can't reach http://127.0.0.1:4999`.
3. Quit, and launch with no arguments. Settings should show `http://127.0.0.1:4180`, `Show in menu bar` off and `Show banners for questions` on: the overrides were not kept.
4. In the address field, enter each of `https://127.0.0.1:4180`, `http://192.168.1.5:4180`, `http://127.0.0.1`, `http://127.0.0.1:4180/boards` and `127.0.0.1:4180`, pressing Return after each: each shows the message `settings.serverAddress.error` under the field, and the status line still names `http://127.0.0.1:4180`. Then enter `http://localhost:4200`: it is accepted and the status line names it.
5. Launch with `-serverAddress https://example.org` and check the log for `override-ignored serverAddress`.
6. Put the address back to `http://127.0.0.1:4180` and quit. Tick 4.1.

## Task 4.3: clicking the Dock icon, and seeing the badge and icon

1. Start the server, create `alpha` with two cards, and move them to `approve` and `verify`. Launch Kaban pointed at the server; the Dock shows the badge `2`.
2. Close the board window (⌘W). Click Kaban's Dock icon: the window opens again (the server's log shows `GET /`).
3. With the window open, bring another app to the front, then click Kaban's Dock icon: the window comes to the front, and the server logs no new `GET /`.
4. Move one card to `archive`: the badge reads `1` within 2 seconds.
5. Stop the server for 15 seconds: the black tile, no badge; start it again: the white tile with `1`. Stop and restart it within 5 seconds: the icon and badge do not change.
6. Quit Kaban, stop the server. Tick 4.3.

## Task 4.5: the menu bar item

1. Start the server and create 12 waiting cards over two boards, for example:

   ```
   board alpha "Alpha project"; board beta "Beta"
   for i in $(seq 1 6); do card alpha "Alpha $i"; done; for i in $(seq 1 6); do card beta "Beta $i"; done
   for i in 01 02 03 04; do move alpha task-00$i needs-input; done
   for i in 05 06; do move alpha task-00$i approve; done
   for i in 07 08 09 10 11 12; do move beta task-00$i verify; done
   ```

2. Launch Kaban pointed at the server. No Kaban item is in the menu bar. Open Settings and turn on `Show in menu bar`: the Kaban mark with `12` appears within a second; turn it off and on again.
3. With Accessibility Inspector, check the item's label: `Kaban, 12 waiting`.
4. Open the item's menu: `12 waiting for you`, ten cards, `and 2 more`, `Connected to http://127.0.0.1:4321`, `Open Board`, `Settings…`, `Quit Kaban`. Since `use-overview-for-waiting` the cards that ask for an answer come first (`task-0001` to `task-0004`, in Needs input), then the others in the server's order, longest waiting first (`task-0005`, `task-0006`, then `task-0007` to `task-0010`). Each card is one line, `<id>  <title> — <board name> · <lane name>`, for example `task-0001  Alpha 1 — Alpha project · Needs input` and `task-0007  Beta 1 — Beta · Verify`.
   With VoiceOver on (⌘F5), move through the open menu: each card entry is read with its id, its title, its board's name and its lane's name, in one item (spec `menu-bar-item`, "A waiting card is read out with its board"). Turn VoiceOver off again.
5. Choose a `beta` card: the board window comes to the front (the server logs `GET /boards/beta` if it serves pages). Choose `and 2 more` and `Open Board`: the window at `/`. Choose `Settings…`: the settings window opens.
6. Move every card to `archive`: the label reads `Kaban, nothing waiting` and the menu `Nothing waiting`. Stop the server and wait 10 seconds: `Kaban, not connected`, and the menu shows the connection state with `Try again`; start the server and choose `Try again`: the app connects at once.
7. Choose `Quit Kaban`: the app quits. Stop the server. Tick 4.5.

## Task 4.7: accessibility identifiers

With Accessibility Inspector, check that each identifier is present in its state: `board.window`; `board.webView` (with a server that serves pages at `/`); `board.explanation`, `board.explanation.case`, `board.waitingList`, `board.tryAgain`, `board.openSettings` (with the server's first slice, or no server); `settings.serverAddress`, `settings.serverAddress.error` (after a refused address), `settings.showMenuBarItem`, `settings.showBanners`, `settings.permission`, `settings.status`; and `menubar.item` (the label of the menu bar item, if the menu bar exposes it). Tick 4.7.

## Task 5.3: the menu bar mark on a light and a dark menu bar

Turn on `Show in menu bar`, then take a screenshot of the menu bar with the appearance set to Light and again with Dark. The mark should be visible on both, tinted by the system. Tick 5.3.

## Task 6.2: the whole app against a real server, watching the screen

With notifications allowed (task 1.4), the menu bar item on and Settings open:

1. Fresh server; `board factory "Factory"`; create six cards; move them through every lane (`propose`, `approve`, `implement`, `verify`, `needs-input`, `archive`, `inbox`). At each step the badge, the menu bar item and the status line show the number of cards in `approve`, `verify` and `needs-input` (since `use-overview-for-waiting`: the `count` of `GET /api/v1/overview?group=waiting-on-me`, which on this default-workflow board is the same number).
2. Restart the server within 5 seconds: nothing changes on screen.
3. Stop it for 15 seconds: the black tile and no badge, the menu bar item reads not connected; start it again: the white tile and the badge return.
4. Create a second board with a card and move it to `approve`: the count rises by one.
5. Move four cards to `needs-input` at once (`for c in task-0003 task-0004 task-0005 task-0006; do move factory $c needs-input & done; wait`): one summary banner, `4 cards need your answer`.
6. Quit Kaban and stop the server. Tick 6.2.

The same sequence was run by the builder without watching the screen, with banners off; the log entries agreed with the server's card lists at every step.

## `use-overview-for-waiting`, tasks 6.1 to 6.3: against a real server with the overview

These need a Kaban server built with `add-overview` (with `board_name` in each entry), `add-card-comments`, `add-stream-ping` and the `document-review` workflow example, and, for 6.3, a build from before `add-overview`. How to create a board with a workflow and how to open and answer a question are in the server's README; the shell helpers above cover boards without a workflow, cards and moves. To read what the server says waits, at any step:

```
curl -s "$B/overview?group=waiting-on-me&limit=500"
```

Install the current build first, with Kaban not running: `scripts/build.sh && scripts/install.sh`. Banners on and allowed, the menu bar item on, Settings open.

**6.1, two workflows.**

1. On a fresh data directory: `board alpha "Alpha project"` (default workflow), and board `docs` named `Document review` with the `document-review` example. Create a few cards on each.
2. Move cards through every lane of both boards (`alpha`: `propose`, `approve`, `implement`, `verify`, `needs-input`, `archive`; `docs`: `drafted`, `open-for-comment`, `revising`, `awaiting-decision`, `decided`). At each step the status line, the badge, the menu bar item's menu and the board window's list (with the server's first slice of pages, or none) agree with the overview's `count` and entries: an `alpha` card counts in Approve, Verify and Needs input; a `docs` card only in `awaiting-decision`, shown as `Document review · Awaiting decision`.
3. With VoiceOver on, move through the menu: each card entry is read with its id, title, board name and lane name (`… Alpha project · Approve`, `… Document review · Awaiting decision`). In the board window's list, each card is one element read the same way.
4. The log has one `reread event` per read the moves called for, `reread periodic` about once a minute when nothing moves, and no `reread new-board`. Tick 6.1.

**6.2, open questions on gate cards.**

1. Move an `alpha` card to `approve` and a `docs` card to `awaiting-decision`: no banner for either.
2. Open a question on each. Within 2 seconds of each, a banner: title `Needs your answer`, subtitle `Alpha project` (or `Document review`), text `<id> <title>`. The log has `posted alpha/<id>` and `posted docs/<id>`.
3. Answer both questions. The log has `withdrawn alpha/<id>` and `withdrawn docs/<id>`, and Notification Centre no longer lists the two banners; the count does not change. Tick 6.2.

**6.3, a server too old for the app.**

1. Start the server's build from before `add-overview` on another port (for example 4322), and point Kaban at it for one launch: `open ~/Applications/Kaban.app --args -serverAddress http://127.0.0.1:4322`.
2. Within 2 seconds: the status line reads `Not connected: the Kaban server at http://127.0.0.1:4322 is too old for this app`, the menu's connection line the same with `Try again`, the menu heading `Not connected`, and the Dock shows the black tile without a badge. The log has `state not-connected http://127.0.0.1:4322 too-old`, `icon not-connected` and `badge none`, once, and the old server logs no `GET /api/v1/boards`.
3. Quit Kaban and stop the old server. Tick 6.3.

## A real click on a link to another site (after task 7.7)

The app now hands another site to the default browser only when you clicked the link yourself (a script's click is blocked). Check that a real click still works: start any page server that serves a page at `/` with a link to another port, for example `http://127.0.0.1:4999/`, point Kaban at it with `-serverAddress`, click the link in the board window, and check that the default browser opens it and the log has `external http://127.0.0.1:4999/`. Then try a link with `target="_blank"` to the same address: the same result, and still one Kaban window.

## The Dock badge (2026-11-28): done

After the build that asks for the badge was installed, the owner opened Kaban; it asked again for alerts, sound and badge, the system granted it without a prompt, and the Dock showed the badge. If the badge is ever missing again, check System Settings › Notifications › Kaban › Badge application icon, and Kaban's Settings window, which says when Dock badges are off.

## The badge probe (kept for a future macOS; not needed on 27.2.1; two system prompts)

Each case is a separate small app whose Dock badge text is its case number.

1. `scripts/probes/badge-probe/build.sh` installs `Badge Probe 1.app`, `2.app` and `3.app` in `~/Applications`.
2. Case 1, never asks for notifications: `open ~/Applications/"Badge Probe 1.app"`. Is a badge `1` on its Dock icon? Quit it.
3. Case 2, asks for alerts and sound like Kaban's first build: `open ~/Applications/"Badge Probe 2.app"`, choose **Allow** in the prompt. Is there a badge `2`? Quit it.
4. Case 3, asks for alerts, sound and badge: `open ~/Applications/"Badge Probe 3.app"`, choose **Allow**. Is there a badge `3`? Quit it.
5. Case 4, as case 3 with Kaban's black Dock image set as the running icon: `open ~/Applications/"Badge Probe 3.app" --args --custom-icon "$PWD/Resources/DockIcon-not-connected.png"` (from the repository root). Is there a badge `4` on the black tile? Quit it.
6. What each probe read from the system: `log show --last 15m --predicate 'subsystem BEGINSWITH "xyz.databeets.kaban.badgeprobe"' --style compact`.
7. Remove them: `scripts/probes/badge-probe/build.sh --remove`. Their entries in System Settings › Notifications may stay listed until macOS drops them.

Expected while the badge still follows the notification badge setting: no badge for case 2 and badges for cases 3 and 4 (case 1, which never registered, is the open question). On macOS 27.2.1 this was confirmed without the probe, by the fixed Kaban itself (README, "Platform notes").

## Task 7.8: last known cards while not connected

1. Start the server; `board alpha "Alpha project"`; create two cards and move them to `approve` and `verify`. Turn on the menu bar item.
2. Launch Kaban pointed at the server. Open the menu: `2 waiting for you` and the two cards. The board window (with the server's first slice) lists them under `Waiting for you`.
3. Stop the server and wait 12 seconds. The menu reads `Last known: 2 waiting (not connected)` and still lists both cards, which still open the board window; the window reads `Can't reach the Kaban server at <address>.` with the same heading and cards. With Accessibility Inspector, the menu bar item's label is `Kaban, not connected`.
4. Quit Kaban. With the server still stopped, launch it again: the menu's heading is `Not connected` with no cards, and the window shows no list.
5. Quit Kaban. Tick 7.8.

## Task 7.10: settings toggled in the running app

1. Launch Kaban and find its process id: `pgrep -x Kaban`.
2. Open Settings and click `Show in menu bar` ten times, then `Show banners for questions` ten times (leave both as they were).
3. Wait a few seconds, then run `top -l 5 -pid <pid> -stats pid,cpu,command`: Kaban's CPU should stay below 5 % in the last samples.
4. The unit test half of the task (`SettingsModelTests`) passes in the gate. Quit Kaban and tick 7.10.

## Task 8.1: can this build be a login item, and does macOS say it opened it at login?

Registering a login item changes your account, so it is done with a throwaway probe app under its own bundle identifier, `xyz.databeets.kaban.loginprobe`, signed like Kaban (ad hoc, sandboxed, hardened runtime). macOS may show a "Background item added" notice; that is expected.

1. Build and install it: `scripts/probes/login-item-probe/build.sh` (installs `~/Applications/KabanLoginProbe.app`).
2. Register it: `open -W ~/Applications/KabanLoginProbe.app --args --register`.
3. Read what it reported: `log show --last 5m --predicate 'subsystem == "xyz.databeets.kaban.loginprobe"' --style compact`. Note `status before=…`, `register succeeded` or `call failed … code=<n>` (3 means the ad-hoc signature is refused), and `status after=…`.
4. Open System Settings › General › Login Items & Extensions. Note whether `KabanLoginProbe` is listed under Open at Login or under Allow in the Background.
5. If it registered: log out and log in again. Then run the `log show` of step 3 with `--last 10m`. A line `oapp handler event=6f617070 lgit=true` means macOS opened it at login and set the flag; `lgit=false` means it opened it but without the flag; no new lines mean it was not opened.
6. In Login Items & Extensions, turn the probe off (in Allow in the Background), then run `open -W ~/Applications/KabanLoginProbe.app --args --status` and note the status (expected `requiresApproval`). Then remove it from the Open at Login list with the minus button (if it is listed there) and read the status again.
7. Clean up: `open -W ~/Applications/KabanLoginProbe.app --args --unregister`, then `scripts/probes/login-item-probe/build.sh --remove`. Its empty sandbox container in `~/Library/Containers` cannot be removed by a script; it is harmless.

Record the results under "Platform notes" in `README.md` and tick 8.1. If step 3 reported code 3, Kaban's own checkbox will show the signature text when turned on (task 8.2 already handles it), and 8.5 is moot.

## Task 8.2 (in the app) and task 8.4

1. Launch Kaban and open Settings (⌘,): `Open at Login` is off. The log (`log stream --predicate 'subsystem == "xyz.databeets.kaban"'`) shows `login-item not-found` or `login-item not-registered`.
2. Turn it on: within 2 seconds the log has `login-item enabled` (or `login-item refused <code>`, see task 8.1). Quit and launch Kaban again and open Settings: still on.
3. Turn it off: `login-item not-registered`, and the checkbox is off.
4. Check that the "Open at Login" paragraph of `README.md` ("Using the app") matches what you saw. Tick 8.2 and 8.4.

## Task 8.5: a real login with Open at Login on

1. Have a Kaban server start at login on port 4999 (for example your own background service pointed at a scratch data directory with two waiting cards), set Kaban's server address to `http://127.0.0.1:4999`, and turn on `Open at Login`.
2. Log out and log in. Kaban runs with the white Dock icon and the badge `2`, no Kaban window is open, and the log has `launched at-login` (if task 8.1 found no flag, it has `launched by-person` and the window opens; that is the spec's fallback).
3. For "Server starts after login", delay the server's start by 20 seconds: Kaban shows the black icon until it answers, then the white icon and the count within 11 seconds, and still no window.
4. Open Kaban from the Applications folder: the board window opens, `pgrep -x Kaban` lists one process, and the server logs no second `GET /api/v1/events/stream`.
5. In Login Items & Extensions, turn Kaban off (approval needed): Kaban's settings show `Kaban needs your approval in Login Items & Extensions.` and `Open Login Items Settings` opens the pane. Remove Kaban from the list: its settings show the checkbox off and the log `login-item not-registered`.
6. Turn `Open at Login` off again if you do not want it. Tick 8.5.

## Not tasks, but manual checks the specs name

The verifier's manual scenarios (sleeping and waking the Mac, ending the web content process in Activity Monitor, clicking a banner) are theirs; nothing here replaces them.
