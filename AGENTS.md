# AGENTS.md

Instructions for AI coding agents working in this repo.

- No code, assets or text from any earlier implementation of Kaban, or of a Kaban Mac app, may be used.
- This repo is local only. Never add a remote, push, or create a GitHub repo. Commit only when the owner asks.
- Specs first: an OpenSpec change with scenarios is approved before any code is written.
- Checks are written from the scenarios before the implementation, and kept outside this repo. Whoever implements does not see or edit the checks.
- The Kaban server is a separate project and this app is only a client of its HTTP API. Do not depend on anything about the server beyond its specs; never change the server from here.
- Nothing personal or employer-related goes into the repo: no names, addresses, account ids, signing team ids, or absolute local paths. The repo may become public.
- No third-party dependencies unless the change's design justifies one.
- Build and test from the command line (`xcodebuild`, `swift test`); never rely on someone opening the Xcode window, except for steps a task marks as needing a person.
- OpenSpec telemetry stays off. Run `openspec` with `DO_NOT_TRACK=1 OPENSPEC_TELEMETRY=0 OPENSPEC_NO_UPDATE_CHECK=1` set.
