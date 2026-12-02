# AGENTS.md

Instructions for AI coding agents working in this repo.

- No code, assets or text from any earlier implementation of Kaban, or of a Kaban Mac app, may be used.
- Public repository on `github.com/databeets`. Commit and push only when the owner asks.
- Contract truth for Kaban lives in `kaban`'s OpenAPI snapshots and test suites, and app behavior is verified by this repo's `swift test` and `xcodebuild` suites. OpenSpec is not required for every change; use it only when explicitly requested for larger changes.
- The Kaban server is a separate project and this app is only a client of its HTTP API and SSE event stream. Do not depend on anything about the server beyond its documented HTTP API and SSE event contract; never change the server from here.
- Nothing personal or employer-related goes into the repo: no names, addresses, account ids, signing team ids, or absolute local paths.
- No third-party dependencies unless the change's design justifies one.
- Build and test from the command line (`xcodebuild`, `swift test`); never rely on someone opening the Xcode window, except for steps a task marks as needing a person.
- OpenSpec telemetry stays off. Run `openspec` with `DO_NOT_TRACK=1 OPENSPEC_TELEMETRY=0 OPENSPEC_NO_UPDATE_CHECK=1` set.
