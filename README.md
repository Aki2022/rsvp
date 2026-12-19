# RSVP Clipboard

[日本語](README.ja.md)

RSVP Clipboard is a macOS menu bar app that shows the text on your clipboard one short phrase at a time, large and in one place, so your eyes stay still. Copy text, press `Control+Option+R` (or choose Read Clipboard in the menu bar), and read. Summaries, comprehension quizzes and diagrams are optional AI features.

## Features

- Phrase-by-phrase reading with live speed and seek controls; Japanese phrases split with BudouX.
- Settings for speed, font size, theme, shortcut, launch at login, language (Japanese / English) and AI provider.
- Reading history with speed and quiz-accuracy trends and CSV export (numbers only, never the text).
- A five-step welcome that includes a practice reading.
- AI: Apple Foundation Models on the device by default; Claude Code or Codex through your own subscription CLI.

See the [guide](docs/guides/GUIDE-rsvp-clipboard.md) for keyboard controls, where text is sent, and limitations.

## Requirements

- macOS 26.4 or later, Apple silicon
- To build: Xcode (the `RSVPCore` package alone builds with the Command Line Tools)

## Install the limited beta

Unzip the beta, drag **RSVP Clipboard.app** to Applications and open it. It is self-signed and not notarized, so allow it once in System Settings › Privacy & Security › Open Anyway. `INSTALL.txt` in the zip has the steps and the uninstall instructions.

## Develop

```sh
mise run verify        # RSVPCore tests, then app build + tests when Xcode is present
mise run ui-smoke -- en  # drive a Debug copy with isolated data (needs Accessibility access)
mise run package-beta  # signed beta zip in dist/ (after: mise run create-signing-cert)
```

## Project layout

- `RSVPApp/` — the SwiftUI app (Xcode project, sources, tests, UI smoke test, install notes)
- `RSVPCore/` — UI-independent Swift package: text cleaning, timing, chunking, quiz, history, prompts
- `scripts/` — verify, signing certificate, beta packaging, AI benchmarks and isolation checks
- `docs/` — specs, ADRs, workstreams and the guide

## License

This project is licensed under the [MIT License](LICENSE). The bundled BudouX model is Apache-2.0 (see its LICENSE and NOTICE in `RSVPCore`).
