# AGENTS.md

Instructions for AI coding agents working in this repo.

- No code, assets or text from any earlier implementation of Kaban, or of a Kaban Mac app, may be used.
- Public repository on `github.com/databeets`. Commit and push only when the owner asks.
- Contract truth for Kaban lives in `kaban`'s OpenAPI snapshots and test suites, and app behavior is verified by this repo's `swift test` and `xcodebuild` suites.
- This repo does not use OpenSpec. Design decisions and their reasons are in `docs/design-notes.md`; keep it current when a change alters one of them, and keep its decision numbers, which code comments cite.
- The Kaban server is a separate project and this app is only a client of its HTTP API and SSE event stream. Do not depend on anything about the server beyond its documented HTTP API and SSE event contract; never change the server from here.
- Nothing personal or employer-related goes into the repo: no names, addresses, account ids, signing team ids, or absolute local paths.
- No third-party dependencies unless a recorded design decision justifies one.
- Build and test from the command line (`xcodebuild`, `swift test`); never rely on someone opening the Xcode window, except for the steps in `docs/manual-steps.md` that need a person.
