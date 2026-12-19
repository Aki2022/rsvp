---
id: GUIDE-rsvp-clipboard
updated_at: 2026-12-19
source_issues: [ISSUE-20260926-rsvp-clipboard-overlay, ISSUE-20260927-rsvp-japanese-light-chunking, ISSUE-20260927-rsvp-window-escape, ISSUE-20260927-raycast-speed-preference, ISSUE-20260929-rsvp-clipboard-summary, ISSUE-20261001-rsvp-html-infographic-hjkl-shortcuts-cleanup, ISSUE-20261001-rsvp-clipboard-quiz]
source_workstreams: [WS-20261213-rsvp-mac-standalone-phase1]
related_specs: [SPEC-rsvp-mac-standalone-app, SPEC-rsvp-clipboard-summary, SPEC-rsvp-html-infographic, SPEC-rsvp-clipboard-quiz]
---

# RSVP Clipboard

## Standalone macOS App (`RSVPApp/`)

`RSVPApp/RSVPClipboard.xcodeproj` builds the standalone macOS 26.4+ (Apple silicon, App Sandbox disabled, `LSUIElement = YES`) SwiftUI application **RSVP Clipboard** backed by the `RSVPCore` SwiftPM package (`RSVPCore/Package.swift`).

- **Menu bar & global hotkey**: The app stays resident in the menu bar and registers `Control+Option+R` (physical key code `15`) via Carbon `RegisterEventHotKey` with `kEventHotKeyExclusive`. If exclusive registration fails (for example, another exclusive owner returns `eventHotKeyExistsErr`), the menu bar indicates the failure while keeping the menu bar "Read Clipboard" command active.
- **Clipboard classification**: `ClipboardReader` distinguishes `.text`, `.alwaysDenied` (`NSPasteboard.AccessBehavior.alwaysDeny`), `.denied` (`.string` advertised but unreadable), `.emptyText`, and `.urlsOnly` (nothing left after URL removal), offering a System Settings link when access is denied.
- **Single Reader window**: Triggering the hotkey or menu command while a Reader window is already open brings the existing window forward without replacing the active reading session. Closing the Reader (`Esc` or window close) cleans up disposable diagram sessions while keeping the app running in the menu bar.
- **Reading history (`HistoryCoordinator`, `HistoryView`)**: Saves a numeric `ReadingSession` (date, character count, setting WPM, active reading seconds, skipped characters, and quiz attempts — never source text, titles, or excerpts) only when the original non-onboarding text finishes playing. Multiple quiz attempts attach to the same session. The History window displays Swift Charts trends (effective characters/min and quiz accuracy), exports UTF-8 CSV (`effective_characters_per_minute` column included), and supports confirmed Delete All. The effective speed is in **characters** per minute, not words, and a session stores neither its text language nor a word count, so no words-per-minute figure is derived for English readings; the summary card's tooltip says it cannot be compared directly with the WPM setting. Each table cell is exposed to VoiceOver as its column title (label) plus the cell text (value).
- **Settings, JA/EN switching, and prompts (`SettingsView`, `PromptStore`)**: Provides seven sections (Reading: WPM 30–1200, font size 24–128, theme; Launch: hotkey recorder that pauses global hotkey capture while recording, login item via `SMAppService.mainApp`; Language: System / Japanese / English switching UI locale and AI output language together via `Localizable.xcstrings`; AI: provider selector, cloud toggle, CLI paths, destination disclosure; Prompts: per-language content-only markdown under `~/Library/Application Support/RSVP Clipboard/prompts/<ja|en>/<summary|quiz|diagram>.md` with one-time migration of edited legacy prompts and explicit missing/empty errors without silent default fallback; History actions; About + uninstall instructions).
- **Japanese chunking (BudouX)**: `RSVPCore` uses `BudouXChunker` (Apache-2.0 Japanese phrase model in `RSVPCore/Sources/RSVPCore/Resources/BudouX/`, plus 32-character maximum chunk splitting) instead of `NaturalLanguage`. Chunking expectations live in the platform-neutral fixture `RSVPCore/Tests/RSVPCoreTests/Fixtures/neutral/chunking-budoux.json`.
- **AI providers & routing (`ProviderRouter`, `AppleFoundationModelsProvider`, `ClaudeCodeProvider`, `CodexProvider`)**:
  - **Apple Foundation Models (default)**: Uses `SystemLanguageModel` on-device (`tokenCount` window 4096 tokens). On macOS 27+, `LiveAFMBackend` checks for Apple's managed `com.apple.developer.private-cloud-compute` entitlement via `SecTaskCopyValueForEntitlement`. Unentitled zero-cost Phase 1 builds treat `PrivateCloudComputeLanguageModel` as `.missingEntitlement` without prompting for cloud consent: long summaries and quizzes automatically split and merge on-device, and diagrams decline with guidance to switch to Claude Code or Codex in Settings.
  - **Claude Code CLI**: Resolves bare names or absolute paths via interactive login zsh (`LoginShellResolver`, allowlisted `PATH`/`HOME`/`CLAUDE_CONFIG_DIR`/OAuth vars only), strips `ANTHROPIC_*` and alternate cloud provider credentials, runs with `--safe-mode --restricted --tools ""` in an empty temporary working directory via stdin, validates outputs cleanly before display, and maps failures to the seven shared `AIError` categories with `d`-key redacted diagnostics (no literal secrets, emails, or local paths).
  - **Codex CLI**: Resolves bare names (`codex`) or absolute paths via login zsh (`CodexLoginShellResolver`), strips `OPENAI_*` / `CODEX_API_*` / API billing credentials, isolates each run into a disposable `0700` `HOME` and `CODEX_HOME` (containing only the ChatGPT OAuth subset from `auth.json`) plus an empty temporary working directory, and invokes `--no-daemon -a never exec -s read-only -C <dir> --skip-git-repo-check --ephemeral --ignore-user-config --ignore-rules --disable hooks --disable plugins --disable shell_tool --disable unified_exec -c web_search="disabled" -c forced_login_method="chatgpt" -c cli_auth_credentials_store="file" --color never --json -`. Settings discloses the residual file-read risk alongside observed isolation behavior (`scripts/verify-codex-isolation.sh --live`).
  - **Router guarantees**: Enforces per-language prompt loading (no silent fallback on missing/unreadable files), formats the seven `AIError` categories (`contentRestricted`, `contextExceeded`, `unsupportedLanguage`, `rateLimited` with optional reset date, `networkOrTimeout`, `cliOrAuth`, `other`), and hints when another configured provider is available without ever auto-switching providers.
- **Onboarding & App Translocation (`OnboardingView`, `OnboardingWindowController`, `AppLocationChecker`)**:
  - Automatically opens on launch when onboarding has not finished or when running outside `/Applications` / `~/Applications` (including `/AppTranslocation/`), and is always reachable from the menu bar ("Open Onboarding…").
  - Guides first-time users through five steps (overview, shortcut check/customize, copy-and-read practice with explicit macOS clipboard-permission preview right before invoking the hotkey, live AFM availability check, and login-item opt-in) with an actionable Applications-move banner when translocated or outside Applications. When the global shortcut failed to register, step 3 does not tell the user to press it; it points to the "Open this text instead of using the shortcut" button and the menu bar "Read Clipboard" item instead. Onboarding sample readings triggered either by button or via hotkey while onboarding is active/visible are flagged `isOnboardingSample` and excluded from Reading History.
- **Verification**: `mise run verify` (`scripts/verify.sh`) runs the `RSVPCore` tests, then `xcodebuild test` for the app when Xcode is present; with Command Line Tools only it runs the core tests and prints that the app build and tests were skipped (`RSVP_VERIFY_APP=build` builds without the app tests). The app tests are also reachable directly with `xcodebuild -project RSVPApp/RSVPClipboard.xcodeproj -scheme RSVPClipboard -destination 'platform=macOS,arch=arm64' test` (default runs execute 0 live AI calls; opt-in live checks are `scripts/run-afm-benchmark.sh`, `TEST_RUNNER_RSVP_RUN_CLAUDE_LIVE_TEST=1`, and `scripts/verify-codex-isolation.sh --live`). Interactive GUI behavior (onboarding ≤ 3-minute user trial, pasteboard permission prompt timing, live language switching across windows, `SMAppService` approval UI, and menu bar visuals) must still be verified in a signed/GUI run (`onboarding-trial`).
- **UI smoke test (`mise run ui-smoke -- en|ja`, `RSVPApp/UISmoke/run.sh`)**: Builds a Debug copy and drives it through the Accessibility API by PID: onboarding steps 1–5 and the move-to-Applications banner, the practice Reader (must not reach history), Read Clipboard to the end (one history entry), closing the Reader without quitting, Reading History (its table cells must carry their column title for VoiceOver), Settings (the font-size slider must have a label and a value in pt), the URL-only notice, and Quit. The Reader is recognised by its speed readout's accessibility value (for example "300 words per minute"). Debug builds honor `RSVP_DATA_ROOT` (absolute path) so the copy uses its own folder and the `com.rsvpclipboard.app.uitest` defaults suite; Release builds ignore it, and the owner's copy can keep running. Requires Accessibility access for the terminal app. Test windows come to the front, so typing during the run can reach the Reader. Only the clipboard's plain text is restored. It does not cover the global hotkey, the macOS paste-permission prompt, login items, AI output quality, or visual layout.

## Reader Keyboard Controls

| Key | Action |
| --- | --- |
| `Space` | Pause or resume; advance through quiz feedback |
| `↑` / `↓`, `k` / `j` | Raise / lower the session speed by 25 WPM (30–1200) |
| `←` / `→`, `h` / `l` | Seek about 10 seconds backward / forward |
| `s` | Summary of the captured text, read in the same window (not counted in history) |
| `q` | Comprehension quiz; answer with `a` / `b` / `c` |
| `f` | Static HTML diagram opened in the default browser (Claude Code or Codex only) |
| `d` | Redacted error excerpt after an AI failure |
| `Esc` | Close the Reader and cancel AI work; the app stays in the menu bar |

## Where Text Goes

- Reading, chunking, history and settings stay on the Mac. History stores numbers only (no text).
- Apple Foundation Models (default) runs on the device. Phase 1 builds lack Apple's Private Cloud Compute entitlement, so nothing is sent to Apple's cloud.
- Claude Code or Codex, when chosen in Settings › AI, receive the captured text (URLs removed) only when `s`, `q` or `f` is pressed, through the user's own subscription CLI; that service's policies then apply. Settings names the destination before use.

## Limited Beta: Install, Update, Uninstall

- **Build the zip (maintainer)**: once per Mac, `mise run create-signing-cert` creates the self-signed identity "RSVP Clipboard Beta Signing" in the login keychain (codesign asks once for the key; choose Always Allow). Then `mise run package-beta` builds Release, signs it with that identity (no timestamp), checks the signature, the BudouX resources and both localizations, rejects a Debug build, and writes `dist/RSVP-Clipboard-<version>-beta.zip` with `INSTALL.txt` (`RSVPApp/Distribution/INSTALL.txt`, Japanese and English) and a `.sha256`. It re-verifies the signature after unzipping.
- **Install (tester)**: unzip, drag the app to Applications, open it. The app is self-signed and not notarized, so macOS blocks the first open; the tester allows it once in System Settings › Privacy & Security › Open Anyway. `INSTALL.txt` gives these steps.
- **Update**: replace the app in Applications with a newer zip signed by the same identity. Whether macOS keeps the clipboard "Always Allow" choice and the login item across such updates is checked at the `beta-distribution-check` gate.
- **Uninstall**: menu bar icon › Quit, delete the app; delete `~/Library/Application Support/RSVP Clipboard` and the `com.rsvpclipboard.app` defaults to remove settings, prompts and history.

## Known Limitations

- macOS 26.4 or later on Apple silicon; Xcode is needed to build the app.
- Beta builds are self-signed and not notarized.
- Japanese phrase grouping uses the BudouX model plus a 32-character cap; it is not a full parser.
- Diagrams are static pages without scripts, links or remote resources.
- The Raycast extension and its pnpm/Node tooling were removed in ISSUE-11 ([ADR-20261213-rsvp-retire-raycast-standalone-app](../adrs/ADR-20261213-rsvp-retire-raycast-standalone-app.md)); its history is in git.

Update this guide when the launch flow, keyboard controls, data destinations, packaging or verification change.
