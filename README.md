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

## Read along

Turn on **Settings → Reading → Read aloud with synchronized text** to hear new readings and summaries with a Mac system voice. This is off by default. While reading, press `V` to switch the voice for that reading only, or `?` to list every key. Text opened from a link can also play aloud. Press Space to pause or resume and use the up and down arrows to adjust speed. Resuming or changing speed restarts the displayed chunk.

## Text handling and network access

Optional usage statistics in Settings → History start off. Enabling them counts completed readings, speech use and quiz results on this Mac for the last 90 UTC days, starting with the next reading. Turning them off removes the counts without deleting reading history. No statistics are sent.

- After setup, opening or reopening the app from Finder or Raycast reads the clipboard locally by default. Turn this off in Settings → Launch. Opening the app never sends text to AI.
- Open File checks the clipboard for a note reference. Opening `rsvp-clipboard://read` also starts reading. Check which note is displayed before using AI.
- Reading runs locally without an AI subscription. Reading history excludes the source text. Diagrams open in your browser as temporary HTML files.
- To keep text on your Mac, leave the AI provider set to Apple Foundation Models, the default. Apple cloud processing is unavailable in this beta.
- If you select Claude Code or Codex and request a summary, quiz, or diagram, the CLI sends the text and prompt to Anthropic or OpenAI, respectively. Your account’s terms and usage limits apply. Avoid these providers for confidential text.
- Update checks contact GitHub. You can turn off automatic checks in Settings.

## Requirements

- macOS 26.4 or later, Apple silicon
- To build: Xcode (the `RSVPCore` package alone builds with the Command Line Tools)

## Install the public beta

Verify the source and published SHA-256 first. Stop if they do not match. Unzip the beta, drag **RSVP Clipboard.app** to Applications and open it. It is self-signed and not notarized, so allow it once in System Settings › Privacy & Security › Open Anyway. `INSTALL.txt` in the zip has the steps and the uninstall instructions.

Issues and contact: https://github.com/Aki2022/rsvp/issues (include version and error details, without clipboard text).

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

[Personal use only](LICENSE). Free for individuals outside work. No business or organizational use, resale or redistribution of this version. [Previously released MIT material](licenses/RSVP-MIT.txt) and third-party components retain their own terms.
