# app-settings Specification

## Purpose

Lets the owner choose which Kaban server the app talks to and which extras it shows, and see at a glance whether the app is connected and how many cards wait, in the standard settings window.

## Requirements

### Requirement: Settings window
The app SHALL have a settings window, opened with `Settings…` (⌘,) in the app menu, holding: `Server address`, `Show in menu bar`, `Show banners for questions`, `Open at Login`, the notification permission state, and the status line. `Show in menu bar`, `Show banners for questions` and `Open at Login` SHALL be checkboxes, each with its title as its accessible name.

Check: automated, through the settings window's accessibility tree.

#### Scenario: Fields present
- **WHEN** the owner presses ⌘, in the app
- **THEN** a settings window opens with a text field `Server address`, checkboxes whose accessible names are exactly `Show in menu bar`, `Show banners for questions` and `Open at Login`, a notification permission line and the status line

#### Scenario: Defaults
- **GIVEN** a fresh install
- **WHEN** the settings window is opened
- **THEN** `Server address` is `http://127.0.0.1:4100`, `Show in menu bar` is off and `Show banners for questions` is on (`Open at Login` is the system's state; see "Open at Login setting")

### Requirement: Server address checks
`Server address` SHALL accept only `http://` followed by `127.0.0.1` or `localhost` (in any letter case), a colon, and a port from 1 to 65535, with at most a trailing `/`. Any other value SHALL be refused with a message under the field, and the address in use SHALL stay unchanged.

Check: automated, by typing values into the field in UI tests and reading the message and the status line.

#### Scenario: Accepted addresses
- **WHEN** the owner enters `http://localhost:4200`, then `http://127.0.0.1:65535/`, then `HTTP://LOCALHOST:80`
- **THEN** each is accepted, and the app connects to that address

#### Scenario: Refused addresses
- **WHEN** the owner enters, one at a time, `https://127.0.0.1:4100`, `http://192.168.1.5:4100`, `http://kaban.example:4100`, `http://127.0.0.1`, `http://127.0.0.1:0`, `http://127.0.0.1:65536`, `http://127.0.0.1:4100/boards` and `127.0.0.1:4100`
- **THEN** each is refused with a message under the field, and the status line still names the previous address

### Requirement: Settings kept between launches
The server address and the checkboxes `Show in menu bar` and `Show banners for questions` SHALL be kept between launches of the app.

Check: automated, by relaunching the app in UI tests.

#### Scenario: Relaunch keeps settings
- **GIVEN** the owner set the server address to `http://localhost:4999`, turned on `Show in menu bar` and turned off `Show banners for questions`
- **WHEN** the app is quit and launched again
- **THEN** the settings window shows those three values and the stand-in on port 4999 receives the app's requests

### Requirement: One-launch overrides
The command-line arguments `-serverAddress <address>`, `-showMenuBarItem YES|NO` and `-showBanners YES|NO` SHALL override the kept settings for that launch only, without changing them. An override that is not a valid value SHALL be ignored and logged.

Check: automated, since UI tests launch the app with arguments.

#### Scenario: Override the address
- **GIVEN** the kept server address is `http://127.0.0.1:4100`
- **WHEN** the app is launched with `-serverAddress http://127.0.0.1:4999`
- **THEN** the stand-in on port 4999 receives the app's requests, and after quitting and launching without arguments the settings window shows `http://127.0.0.1:4100`

#### Scenario: Invalid override
- **WHEN** the app is launched with `-serverAddress https://example.org`
- **THEN** a `connection` log entry `override-ignored serverAddress` is written and the app uses the kept address

### Requirement: Status line
The status line SHALL read `Connected to <address> · N waiting` while connected, `Connecting to <address>…` while trying, and `Not connected: ` followed by the reason (`can't reach <address>`, `<address> is not a Kaban server`, `the server at <address> refused this address`, or `the Kaban server at <address> is too old for this app`) otherwise. It SHALL change within 1 second of the state changing.

Check: automated, through the settings window's accessibility tree.

#### Scenario: Connected status
- **GIVEN** the stand-in has 3 waiting cards
- **WHEN** the app has connected
- **THEN** the status line reads `Connected to http://127.0.0.1:<port> · 3 waiting`

#### Scenario: Unreachable status
- **GIVEN** nothing listens at `http://127.0.0.1:4999`
- **WHEN** the app is launched with that address and has tried for 15 seconds
- **THEN** the status line reads `Not connected: can't reach http://127.0.0.1:4999`

#### Scenario: Too old status
- **GIVEN** the stand-in listens at `http://127.0.0.1:4999`, opens its stream normally and answers the overview request with 404
- **WHEN** the app is launched with that address
- **THEN** within 2 seconds of the 404 the status line reads `Not connected: the Kaban server at http://127.0.0.1:4999 is too old for this app`

### Requirement: Notification permission line
Settings SHALL show the system's answer, re-read on showing or activation: `Banners are allowed`, `Banners are not allowed in System Settings` or `Kaban has not asked to show banners yet`; and, unless Dock badges are on, `Kaban has not asked to show its Dock badge yet` or `Dock badges are turned off for Kaban in System Settings`. Once the system has asked, a refusal SHALL come with `Open System Settings`.

Check: automated for "After allowing" when allowed; else manual.

#### Scenario: After allowing
- **GIVEN** the owner allowed Kaban's notifications, with badges, in the system prompt
- **WHEN** the settings window is shown
- **THEN** it reads `Banners are allowed`, shows no Dock badge line and no `Open System Settings` button

#### Scenario: After refusing
- **GIVEN** the owner turned off Kaban's notifications in System Settings
- **WHEN** the settings window is shown and the owner presses `Open System Settings`
- **THEN** it read `Banners are not allowed in System Settings` and `Dock badges are turned off for Kaban in System Settings`, and System Settings opens at Notifications

#### Scenario: Badge off, banners on
- **GIVEN** Kaban's notifications are allowed but Badge application icon is off for Kaban in System Settings
- **WHEN** the settings window is shown
- **THEN** it reads `Banners are allowed` and `Dock badges are turned off for Kaban in System Settings`, with an `Open System Settings` button

#### Scenario: Changed while Kaban is in the background
- **GIVEN** the settings window is open and reads `Banners are allowed`
- **WHEN** a person turns off Kaban's notifications in System Settings and then clicks Kaban's settings window
- **THEN** without the window being closed, it reads `Banners are not allowed in System Settings` within 2 seconds, and a `permission` entry with `authorization=denied` is written

#### Scenario: Before the request
- **GIVEN** a fresh install that has not yet connected to a server
- **WHEN** the settings window is shown
- **THEN** it reads `Kaban has not asked to show banners yet` and `Kaban has not asked to show its Dock badge yet`, with no `Open System Settings` button

### Requirement: Count without the Dock badge
While Dock badges are not on for Kaban and the menu bar item is off, the settings window SHALL show, under the Dock badge line, `Turn on Show in menu bar to see the count without the Dock badge.`

Check: manual, since it needs the badge setting off, which a person sets; the text is then read through the accessibility tree.

#### Scenario: Hint shown
- **GIVEN** Dock badges are turned off for Kaban in System Settings and `Show in menu bar` is off
- **WHEN** the settings window is shown
- **THEN** it shows `Turn on Show in menu bar to see the count without the Dock badge.`, and turning on `Show in menu bar` removes the text and shows the item with the count

### Requirement: Open at Login setting
The settings window SHALL have a checkbox `Open at Login`, off on a fresh install. The app SHALL NOT make itself a login item unless the person turns it on. Turning it on SHALL register the app to open when this user logs in; turning it off SHALL remove that registration. The state is the system's, not a saved setting.

Check: automated through the checkbox and `login` log entries; Kaban's entry in System Settings is manual.

#### Scenario: Off until turned on
- **GIVEN** `Open at Login` has been turned off with its checkbox
- **WHEN** the app is quit, launched again, and runs for 30 seconds, connecting to a server, with the settings window opened and closed twice
- **THEN** `Open at Login` is still off and no `login-item enabled` entry has been written since the launch

#### Scenario: Turning it on
- **GIVEN** `Open at Login` is off
- **WHEN** the owner turns it on
- **THEN** within 2 seconds a log entry `login-item enabled` is written, no file is added to `~/Library/LaunchAgents`, and after quitting and launching again the checkbox is still on

#### Scenario: Turning it off
- **GIVEN** `Open at Login` is on
- **WHEN** the owner turns it off
- **THEN** within 2 seconds a log entry `login-item not-registered` is written and the checkbox is off

### Requirement: Open at Login shows the system's state
`Open at Login` SHALL show the system's current registration, read again each time the settings window is shown and each time Kaban becomes the active app while the settings window is open: on only while macOS reports Kaban as enabled to open at login.

Check: manual, since removing or revoking Kaban in System Settings is a person's action; the checkbox and `login` entries are then read as above.

#### Scenario: Removed in System Settings
- **GIVEN** `Open at Login` is on
- **WHEN** a person removes Kaban from the Open at Login list in System Settings › General › Login Items & Extensions, and then opens Kaban's settings window
- **THEN** `Open at Login` is off and a log entry `login-item not-registered` is written

#### Scenario: Removed while the settings window is open
- **GIVEN** `Open at Login` is on and Kaban's settings window is open and shows it on
- **WHEN** a person, without closing that window, removes Kaban from the Open at Login list in System Settings › General › Login Items & Extensions, and then clicks the title bar of Kaban's settings window
- **THEN** within 2 seconds, without the window being closed, `Open at Login` is off and a log entry `login-item not-registered` is written

#### Scenario: Never registered
- **GIVEN** a fresh install in a new macOS user account
- **WHEN** the app is launched and the settings window is shown
- **THEN** `Open at Login` is off and the log's first `login-item` entry is `login-item not-found` or `login-item not-registered`

### Requirement: Open at Login needs approval
When macOS reports that the person's approval is needed, `Open at Login` SHALL be off and say `Kaban needs your approval in Login Items & Extensions.` with an `Open Login Items Settings` button that opens that pane.

Check: manual, since revoking Kaban in System Settings is a person's action; then read as above.

#### Scenario: Approval needed
- **GIVEN** `Open at Login` was turned on and a person then turned Kaban off in Login Items & Extensions, so macOS reports that approval is needed
- **WHEN** the settings window is shown
- **THEN** `Open at Login` is off, the text `Kaban needs your approval in Login Items & Extensions.` is shown, a log entry `login-item requires-approval` is written, and `Open Login Items Settings` opens that pane

### Requirement: Open at Login switched against a stale state
When the person switches `Open at Login`, the app SHALL first read the registration again, and SHALL ask macOS for no change when that read already shows the state asked for. Switching it off when macOS no longer has Kaban registered SHALL count as success: the checkbox ends off, with no refusal text and no `login-item refused` entry.

Check: manual, since removing Kaban in System Settings is a person's action; then read as above.

#### Scenario: Turned off after removal elsewhere
- **GIVEN** `Open at Login` is on, the settings window is open and shows it on, and a person has then removed Kaban from the Open at Login list in System Settings, with another app in front
- **WHEN** the owner clicks the `Open at Login` checkbox in Kaban's settings window
- **THEN** the checkbox is off, no text is shown under it, no `login-item refused` entry is written, and the log has one `login-item not-registered` or `login-item not-found` entry since the removal and no `login-item enabled` entry after it

### Requirement: Open at Login refused
When macOS refuses to register the app, `Open at Login` SHALL stay off and show `macOS did not allow Kaban to open at login.`; when the refusal is for the app's signature, it SHALL be disabled with `Open at Login needs a copy of Kaban signed for distribution.` The app SHALL NOT use any other way of starting at login.

Check: manual, and not producible on the owner's Mac: macOS registered this ad-hoc signed build on 2026-11-27 (design decision 12).

#### Scenario: Refused for the signature
- **GIVEN** a build that macOS refuses to register because of its signature
- **WHEN** the owner turns on `Open at Login`
- **THEN** a `login-item refused <code>` entry is written, the checkbox is off and disabled, the text `Open at Login needs a copy of Kaban signed for distribution.` is shown, and no file is added to `~/Library/LaunchAgents`

#### Scenario: Refused for another reason
- **GIVEN** a build that macOS refuses to register for a reason other than its signature
- **WHEN** the owner turns on `Open at Login`
- **THEN** a `login-item refused <code>` entry is written, the checkbox is off and still enabled, and the text `macOS did not allow Kaban to open at login.` is shown
