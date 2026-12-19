---
id: ADR-20261213-rsvp-retire-raycast-standalone-app
status: accepted
scope: spec
created_at: 2026-12-13
updated_at: 2026-12-19
source_workstreams: [WS-20261213-rsvp-mac-standalone-phase1]
source_issues: []
related_specs: [SPEC-rsvp-mac-standalone-app]
related_guides: [GUIDE-rsvp-clipboard]
supersedes: "ADR-20260927-raycast-extension-speed-preferences, ADR-20260930-rsvp-launch-reader-app-bundle, ADR-20261201-rsvp-pnpm"
superseded_by: ""
---

# Decision: Retire the Raycast extension and ship the reader as a standalone app

## Context

The reader started as a Raycast extension (JavaScript) that reads the clipboard, keeps the WPM and CLI settings in Raycast Preferences, writes the text to a temporary file and launches a signed Swift reader through Launch Services. pnpm managed the JavaScript side. The Phase 1 spec turns the product into a standalone macOS app for general knowledge workers, most of whom do not use Raycast.

## Decision

- Remove the Raycast extension and everything that exists only for it: `src/`, `package.json`, the pnpm lockfile and workspace file, `scripts/build-reader-app.mjs`, the Node and Python tests, and pnpm in `mise.toml`.
- The standalone app is the only entry: a menu bar item and a global hotkey read the clipboard in-process. Settings move to the app's own settings screen; the reader no longer receives text through a temporary file or launch arguments.
- Keep `mise run verify` (called by an external restore procedure) under the same name, rebuilt on Swift tooling.
- A thin Raycast launcher may be added later if users ask for it; it is not planned.

## Alternatives Considered

- Keep the extension as a thin launcher: little value once a global hotkey exists, and it keeps a second toolchain alive.
- Maintain both entries in parallel: doubles the work during the rewrite.

## Consequences

### Positive

- One toolchain (Swift) and one entry to test.
- No temporary-file hand-off of clipboard text between processes.

### Negative or Follow-up

- Raycast users lose their current entry; the global hotkey replaces it.
- The app now reads the clipboard itself, so macOS's pasteboard access confirmation applies (Raycast used to absorb it).
- Superseded: [ADR-20260927-raycast-extension-speed-preferences](ADR-20260927-raycast-extension-speed-preferences.md), [ADR-20260930-rsvp-launch-reader-app-bundle](ADR-20260930-rsvp-launch-reader-app-bundle.md), [ADR-20261201-rsvp-pnpm](ADR-20261201-rsvp-pnpm.md). ISSUE-11 of the workstream removed that code on 2026-12-19 (together with `assets/`, the AppKit reader only the Raycast build used); it remains in git history.

2026-12-19 follow-up: at the owner's request the app gained the thin entry point this decision allowed — the `rsvp-clipboard://read` link, which a Raycast Quicklink can open. The extension is not restored, and links cannot start AI features (see SPEC-rsvp-mac-standalone-app).

## Links

- Source: [WS-20261213-rsvp-mac-standalone-phase1](../workstreams/WS-20261213-rsvp-mac-standalone-phase1.md) (ISSUE-01); policy in [SPEC-rsvp-mac-standalone-app](../specs/SPEC-rsvp-mac-standalone-app.md).
