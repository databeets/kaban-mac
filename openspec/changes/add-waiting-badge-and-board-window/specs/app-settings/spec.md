# Spec Delta

## Purpose

Lets the owner choose which Kaban server the app talks to and which extras it shows, and see at a glance whether the app is connected and how many cards wait, in the standard settings window.

## ADDED Requirements

### Requirement: Settings window
The app SHALL have a settings window, opened with `Settings…` (⌘,) in the app menu, holding: `Server address`, `Show in menu bar`, `Show banners for questions`, the notification permission state, and the status line.

Check: automated, through the settings window's accessibility tree.

#### Scenario: Fields present
- **WHEN** the owner presses ⌘, in the app
- **THEN** a settings window opens with a text field `Server address`, checkboxes `Show in menu bar` and `Show banners for questions`, a notification permission line and the status line

#### Scenario: Defaults
- **GIVEN** a fresh install
- **WHEN** the settings window is opened
- **THEN** `Server address` is `http://127.0.0.1:4100`, `Show in menu bar` is off and `Show banners for questions` is on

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
The server address and both switches SHALL be kept between launches of the app.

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
The status line SHALL read `Connected to <address> · N waiting` while connected, `Connecting to <address>…` while trying, and `Not connected: ` followed by the reason (`can't reach <address>`, `<address> is not a Kaban server`, or `the server at <address> refused this address`) otherwise. It SHALL change within 1 second of the state changing.

Check: automated, through the settings window's accessibility tree.

#### Scenario: Connected status
- **GIVEN** the stand-in has 3 waiting cards
- **WHEN** the app has connected
- **THEN** the status line reads `Connected to http://127.0.0.1:<port> · 3 waiting`

#### Scenario: Unreachable status
- **GIVEN** nothing listens at `http://127.0.0.1:4999`
- **WHEN** the app is launched with that address and has tried for 15 seconds
- **THEN** the status line reads `Not connected: can't reach http://127.0.0.1:4999`

### Requirement: Notification permission line
The settings window SHALL show the system's current answer for Kaban's notifications: `Banners are allowed`, `Banners are not allowed in System Settings` with an `Open System Settings` button that opens the system's notification settings, or `Kaban has not asked to show banners yet`. It SHALL update when the window is shown.

Check: manual, since each state depends on a person's answer in the system prompt or System Settings.

#### Scenario: After allowing
- **GIVEN** the owner allowed Kaban's notifications in the system prompt
- **WHEN** the settings window is shown
- **THEN** it reads `Banners are allowed`

#### Scenario: After refusing
- **GIVEN** the owner turned off Kaban's notifications in System Settings
- **WHEN** the settings window is shown and the owner presses `Open System Settings`
- **THEN** it read `Banners are not allowed in System Settings`, and System Settings opens at notifications
