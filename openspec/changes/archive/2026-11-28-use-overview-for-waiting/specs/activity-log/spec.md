# Spec Delta

## MODIFIED Requirements

### Requirement: Connection entries
In category `connection` the app SHALL write `state connecting <address>`, `state connected <address>` and `state not-connected <address> <reason>`, with reason `unreachable`, `not-kaban`, `refused` or `too-old`, at each change of state or reason; `stream-line-too-long <address>` for a stream line over the limit; `stream-silent <address>` for a stream that fell silent; and `override-ignored <name>` for an ignored override.

Check: automated, by reading the log.

#### Scenario: Lost and found
- **GIVEN** the app is connected to the stand-in at `<address>`
- **WHEN** the stand-in stops for 15 seconds and then answers again
- **THEN** the log has, in order, `state connecting <address>`, `state not-connected <address> unreachable` and `state connected <address>`, with no other `state` entry between them

#### Scenario: Too old logged once
- **GIVEN** the stand-in opens its stream normally and answers every overview request with 404
- **WHEN** the app is launched pointed at it and runs for 40 seconds
- **THEN** the log has exactly one `state not-connected <address> too-old` entry and no `state not-connected <address> not-kaban` entry

#### Scenario: Silent stream logged
- **GIVEN** the app is connected and the stand-in has sent `stream.ping` messages
- **WHEN** the stand-in sends nothing more for 20 seconds, keeping the connection open
- **THEN** the log has exactly one `stream-silent <address>` entry, before the next `state` entry

### Requirement: Waiting entries
In category `waiting` the app SHALL write `count <n>` each time the count changes, and `reread <reason>` at the start of each full read, with reason `connect` (the first read of a connection attempt), `event` (a read an event called for) or `periodic` (the read 60 seconds after the last).

Check: automated, by reading the log.

#### Scenario: Count entries
- **GIVEN** the app is connected with 0 waiting
- **WHEN** a card is moved to `approve` and then, after the count has changed, to `implement`
- **THEN** the log has `count 1` followed by `count 0`

#### Scenario: Reread reasons
- **GIVEN** the stand-in has one board and no events have been sent
- **WHEN** the app connects, the stand-in then sends one event, and 65 seconds pass without another
- **THEN** the log has, in order, `reread connect`, `reread event` and `reread periodic`, and no `reread new-board` entry
