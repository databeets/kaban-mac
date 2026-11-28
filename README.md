# Kaban for Mac

A macOS app for Kaban, the kanban board that is the system of record for a personal "AI factory". Cards move through seven lanes (Inbox, Propose, Approve, Implement, Verify, Needs input, Archive). The owner must act in three of them: Approve and Verify are his gates, and Needs input means an agent is waiting for his answer.

The app:

- shows, as one number on its Dock icon, how many cards across all boards are waiting for the owner (in Approve, Verify or Needs input);
- posts a notification banner when a card newly enters Needs input;
- optionally shows a small menu bar item with the count, the waiting cards and the connection state;
- opens the board itself, the Kaban web app, in a window.

Status: planned, nothing built (2026-11-27). The first change is in `openspec/changes/`.

## What it needs from the Kaban server

The Kaban server is a separate project. This app is only a client of its HTTP API, on the same machine:

- `GET /api/v1/boards`, `GET /api/v1/boards/<board>/cards` and the event stream `GET /api/v1/events/stream` (`card.moved` events), from the server's first slice. The badge, the banners and the menu bar item need nothing more.
- The web app served from `/` on the same address, from two later server changes. Until then the board window explains that the board is not served yet.

The server listens on `127.0.0.1`, port 4100 by default, and accepts only a `Host` of `127.0.0.1` or `localhost`. The app reads; it never writes to the server itself (the web app in its window does).

## Building

Not possible yet: there is no Xcode project. The planned build is command-line only, with `xcodebuild`; see the change's `design.md`.

## How work is done here

- Requirements live as OpenSpec changes in `openspec/`. A change is approved before any code is written.
- Acceptance checks are written from the scenarios, kept apart from the implementation, before it is built.

## Setup

- Install the OpenSpec CLI, for example with Homebrew: `brew install openspec`.
- Turn off its usage telemetry before first use: `openspec config set telemetry.enabled false`, or set `OPENSPEC_TELEMETRY=0` (and `DO_NOT_TRACK=1`) when running it.

## Licence

Not chosen yet. Not released.
