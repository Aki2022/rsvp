#!/bin/bash
# UI smoke test: launches a Debug copy of RSVP Clipboard with its own data folder and walks
# through onboarding, the practice Reader, reading from the menu, Reading History, Settings,
# the URL-only notice and Quit. The owner's copy, settings and history are not touched.
#
#   RSVPApp/UISmoke/run.sh [en|ja]
#
# Needs: Xcode, and Accessibility access for the app that runs this script
# (System Settings > Privacy & Security > Accessibility).
# Windows of the test copy come to the front while it runs; avoid typing until it finishes.
# The clipboard's plain text is saved first and put back at the end (other clipboard types are not).
#
# Env: RSVP_SMOKE_APP=<path to an already built Debug .app> skips the build.
#      RSVP_SMOKE_WORK=<folder> keeps the build, data and failure dumps there.
#      RSVP_SMOKE_LAUNCH_TIMEOUT=<seconds> waits this long for the app to start (default 30).
set -euo pipefail

LANGUAGE="${1:-en}"
case "$LANGUAGE" in
  en) APP_LANGUAGE=english ;;
  ja) APP_LANGUAGE=japanese ;;
  *) echo "usage: $0 [en|ja]" >&2; exit 2 ;;
esac

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="${RSVP_SMOKE_WORK:-$(mktemp -d "${TMPDIR:-/tmp}/rsvp-ui-smoke.XXXXXX")}"
mkdir -p "$WORK"
# The running app reports its resolved path (/var → /private/var); pgrep and pkill match against it.
WORK="$(cd "$WORK" && pwd -P)"
STRINGS="$REPO/RSVPApp/Sources/Resources/Localizable.xcstrings"
SUITE="com.rsvpclipboard.app.uitest"
ROOT="$WORK/data-$LANGUAGE"
HISTORY="$ROOT/Application Support/history.json"
AX="$WORK/ax"
PID=""
CLIPBOARD_BACKUP="$WORK/clipboard-backup.txt"
PASSED=0

log() { printf '%s\n' "$*"; }
pass() { PASSED=$((PASSED + 1)); log "PASS  $*"; }
fail() {
  log "FAIL  $*"
  if [ -n "$PID" ]; then "$AX" "$PID" dump > "$WORK/failure-dump.txt" 2>&1 || true; log "      window dump: $WORK/failure-dump.txt"; fi
  exit 1
}

# Localized text for a string-catalog key, in the language under test.
L() {
  python3 -I - "$STRINGS" "$1" "$LANGUAGE" <<'EOF'
import json, sys
path, key, language = sys.argv[1:]
entry = json.load(open(path, encoding="utf-8"))["strings"][key]
print(entry["localizations"][language]["stringUnit"]["value"])
EOF
}

cleanup() {
  if [ -n "$PID" ] && kill -0 "$PID" 2>/dev/null; then kill "$PID" 2>/dev/null || true; fi
  # A copy that started after the launch wait gave up has no PID yet: stop it by its own
  # executable path (the build under $WORK, never the installed app).
  if [ -n "${EXECUTABLE:-}" ]; then pkill -f "^${EXECUTABLE}\$" 2>/dev/null || true; fi
  if [ -f "$CLIPBOARD_BACKUP" ]; then pbcopy < "$CLIPBOARD_BACKUP"; fi
  defaults delete "$SUITE" >/dev/null 2>&1 || true
}
trap cleanup EXIT

# Waits up to $2 seconds (default 10) for a command to succeed.
wait_until() {
  local description="$1" timeout="$2"; shift 2
  local deadline=$((SECONDS + timeout))
  until "$@" >/dev/null 2>&1; do
    [ "$SECONDS" -lt "$deadline" ] || fail "$description (waited ${timeout}s)"
    sleep 0.3
  done
}
has_window() { "$AX" "$PID" windows | grep -Fxq "$1"; }
no_window() { ! has_window "$1"; }
window_shows() { "$AX" "$PID" text "$1" | grep -Fxq "$2"; }
# The Reader and the clipboard notice share the title "RSVP Clipboard"; the Reader has a speed readout,
# whose accessibility value is the speed spelled out (so this also checks that VoiceOver gets the value).
reader_open() { "$AX" "$PID" text "$READER" | grep -Eq "$READER_SPEED_VALUE"; }
reader_closed() { ! reader_open; }
history_count_is() {
  [ "$1" = 0 ] && [ ! -f "$HISTORY" ] && return 0
  [ -f "$HISTORY" ] && [ "$(python3 -I -c 'import json,sys; print(len(json.load(open(sys.argv[1]))))' "$HISTORY")" = "$1" ]
}
# Waits until the Reader's text stays the same for 3 seconds: playback reached the end.
wait_reader_finished() {
  local deadline=$((SECONDS + $1)) previous="" current="" stable=0
  while [ "$stable" -lt 6 ]; do
    [ "$SECONDS" -lt "$deadline" ] || fail "Reader did not finish within $1s"
    current="$("$AX" "$PID" text "$READER" 2>/dev/null || true)"
    if [ -n "$current" ] && [ "$current" = "$previous" ]; then stable=$((stable + 1)); else stable=0; fi
    previous="$current"
    sleep 0.5
  done
}
press() { "$AX" "$PID" press "$1" || fail "button not found: $1"; sleep 0.4; }
menu() { "$AX" "$PID" menu "$1" || fail "menu item not found: $1"; sleep 0.4; }

# --- Build -------------------------------------------------------------------
mkdir -p "$WORK"
swiftc -O -o "$AX" "$REPO/RSVPApp/UISmoke/ax.swift"
if "$AX" 0 windows >/dev/null 2>&1; then preflight=0; else preflight=$?; fi
case "$preflight" in
  2) log "Accessibility access is missing for this terminal app."; exit 2 ;;
  3) log "The screen is locked. Unlock it and run the smoke test again."; exit 2 ;;
esac

APP="${RSVP_SMOKE_APP:-}"
if [ -z "$APP" ]; then
  log "Building Debug app into $WORK/dd ..."
  if ! xcodebuild -project "$REPO/RSVPApp/RSVPClipboard.xcodeproj" -scheme RSVPClipboard -configuration Debug \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath "$WORK/dd" build > "$WORK/build.log" 2>&1; then
    grep -E '\.swift:[0-9]+:[0-9]+: error:|BUILD FAILED' "$WORK/build.log" || tail -20 "$WORK/build.log"
    log "build failed: $WORK/build.log"
    exit 1
  fi
  APP="$WORK/dd/Build/Products/Debug/RSVP Clipboard.app"
fi
EXECUTABLE="$APP/Contents/MacOS/RSVP Clipboard"
[ -x "$EXECUTABLE" ] || { log "app not found: $APP"; exit 2; }

# --- Launch with isolated data -----------------------------------------------
pbpaste > "$CLIPBOARD_BACKUP" || true
[ -d "$ROOT" ] && rm -r "$ROOT"
mkdir -p "$ROOT"
defaults delete "$SUITE" >/dev/null 2>&1 || true
defaults write "$SUITE" rsvp.settings.appLanguage -string "$APP_LANGUAGE"

open -n --env RSVP_DATA_ROOT="$ROOT" "$APP"
deadline=$((SECONDS + ${RSVP_SMOKE_LAUNCH_TIMEOUT:-30}))
until PID="$(pgrep -nf "^$EXECUTABLE\$")"; do
  [ "$SECONDS" -lt "$deadline" ] || { PID=""; fail "the app did not start"; }
  sleep 0.3
done
log "Testing $APP (pid $PID, language $LANGUAGE, data $ROOT)"

ONBOARDING="$(L onboarding.window.title)"
READER="RSVP Clipboard"
# The spoken speed, e.g. "300 words per minute": the catalog format with the number as a pattern.
READER_SPEED_VALUE="^$(L reader.a11y.speed.value | python3 -I -c 'import re,sys; print(re.sub(r"([.^$*+?{}\[\]\\|()])", r"\\\1", sys.stdin.read().rstrip("\n")).replace("%lld", "[0-9]+"))')\$"
NEXT="$(L onboarding.next)"
BACK="$(L onboarding.back)"

# --- Onboarding --------------------------------------------------------------
wait_until "onboarding opens on first launch" 15 has_window "$ONBOARDING"
pass "onboarding opens on first launch"
[ -d "$ROOT/Application Support/prompts" ] || fail "prompts were not created under the test data folder"
pass "settings, prompts and history go to the test data folder"
window_shows "$ONBOARDING" "$(L onboarding.location.title)" || fail "move-to-Applications banner missing outside /Applications"
pass "move-to-Applications banner shows outside /Applications"
window_shows "$ONBOARDING" "1 / 5" || fail "step 1 / 5 not shown"
for step in 2 3 4 5; do
  press "$NEXT"
  wait_until "step $step / 5" 5 window_shows "$ONBOARDING" "$step / 5"
done
pass "Next walks through steps 1 to 5"
press "$BACK"; press "$BACK"
wait_until "Back returns to step 3" 5 window_shows "$ONBOARDING" "3 / 5"
pass "Back returns to step 3"

press "$(L onboarding.sample.openReader)"
wait_until "practice Reader opens" 10 reader_open
wait_reader_finished 60
sleep 1
"$AX" "$PID" close "$READER" || fail "could not close the practice Reader"
wait_until "practice Reader closes" 5 reader_closed
history_count_is 0 || fail "practice reading was saved to history"
pass "practice Reader plays to the end and is not saved to history"

press "$NEXT"; press "$NEXT"
press "$(L onboarding.finish)"
wait_until "onboarding closes after Finish" 5 no_window "$ONBOARDING"
[ "$(defaults read "$SUITE" rsvp.settings.onboardingCompleted 2>/dev/null)" = 1 ] || fail "onboarding was not marked complete"
pass "Finish closes onboarding and marks it complete"

# --- Reading from the menu ---------------------------------------------------
SAMPLE_LAST_WORD="papa."
echo "Alpha bravo charlie delta echo foxtrot golf hotel india juliet kilo lima mike november oscar ${SAMPLE_LAST_WORD}" | pbcopy
menu "$(L menu.readClipboard)"
wait_until "Reader opens from the menu" 10 reader_open
wait_until "Reader reaches the last word" 30 window_shows "$READER" "$SAMPLE_LAST_WORD"
wait_until "finished reading is saved to history" 10 history_count_is 1
pass "Read Clipboard plays to the end and saves one history entry"
"$AX" "$PID" close "$READER" || fail "could not close the Reader"
wait_until "Reader closes" 5 reader_closed
kill -0 "$PID" || fail "the app quit when the Reader closed"
pass "closing the Reader keeps the app in the menu bar"

# --- Reading History and Settings --------------------------------------------
HISTORY_TITLE="$(L history.window.title)"
menu "$(L menu.history)"
wait_until "Reading History opens" 10 has_window "$HISTORY_TITLE"
# Table cells carry their column header as the accessibility label, with the cell text as the value.
[ -n "$("$AX" "$PID" value "$(L history.table.wpm)")" ] || fail "History table cells have no column title for VoiceOver"
pass "Reading History opens, and its table cells are labelled with their column title"
"$AX" "$PID" close "$HISTORY_TITLE"

SETTINGS_TITLE="$(L settings.window.title)"
menu "$(L menu.settings)"
wait_until "Settings opens" 10 has_window "$SETTINGS_TITLE"
"$AX" "$PID" value "$(L settings.reading.fontSize)" | grep -Eq '^[0-9]+ pt$' || fail "font size slider has no label and a value in pt"
pass "Settings opens, and the font size slider has a label and a value in pt"
"$AX" "$PID" close "$SETTINGS_TITLE"

# --- Clipboard with only a URL -----------------------------------------------
printf 'https://example.com/only-a-link' | pbcopy
menu "$(L menu.readClipboard)"
sleep 2
reader_open && fail "Reader opened for a URL-only clipboard"
"$AX" "$PID" text | grep -Fxq "$(L notice.urlsOnly.title)" || fail "URL-only notice not shown"
pass "URL-only clipboard shows a notice instead of the Reader"
press "$(L notice.close)"

# --- Reading a note file (synthetic vault under the test data folder) --------------
VAULT="$ROOT/Notes Vault"
mkdir -p "$VAULT/record"
printf -- '---\ntitle: smoke\ntags: [x]\n---\n# Heading\nAlpha [[other|bravo]] charlie ![[pic.png]] delta %%%%hidden%%%% #notetagone\n' > "$VAULT/record/note one.md"
printf -- 'Echo foxtrot golf #notetagtwo\n' > "$VAULT/record/note two.md"
VAULT_JSON_PATH="$(python3 -I -c 'import json,sys; print(json.dumps(sys.argv[1]))' "$VAULT")"
printf '{"vaults":{"0123456789abcdef":{"path":%s,"ts":1}}}\n' "$VAULT_JSON_PATH" > "$ROOT/obsidian.json"

printf '%s' "$VAULT/record/note one.md" | pbcopy
menu "$(L menu.readClipboard)"
wait_until "Reader opens for a copied note path" 10 reader_open
# The last word is a tag: it is shown without its '#', which proves the note was cleaned.
wait_until "note Reader reaches the tag word" 30 window_shows "$READER" "notetagone"
wait_until "finished note is saved to history" 10 history_count_is 2
pass "a copied .md path reads the cleaned note, not the path"
"$AX" "$PID" close "$READER" || fail "could not close the Reader"
wait_until "Reader closes" 5 reader_closed

printf 'obsidian://open?vault=Notes%%20Vault&file=record%%2Fnote%%20two' | pbcopy
menu "$(L menu.readClipboard)"
wait_until "Reader opens for an Obsidian link" 10 reader_open
wait_until "Obsidian Reader reaches the tag word" 30 window_shows "$READER" "notetagtwo"
pass "an obsidian:// link is resolved through obsidian.json and read"
"$AX" "$PID" close "$READER" || fail "could not close the Reader"
wait_until "Reader closes" 5 reader_closed

printf 'obsidian://open?vault=No%%20Such%%20Vault&file=a' | pbcopy
menu "$(L menu.readClipboard)"
sleep 2
reader_open && fail "Reader opened for an unknown vault"
"$AX" "$PID" text | grep -Fxq "$(L notice.note.failed.title)" || fail "note failure notice not shown"
"$AX" "$PID" text | grep -Fxq "$(L notice.note.vaultNotFound.message)" || fail "unknown-vault reason not shown"
pass "an unknown vault shows its own reason instead of the Reader"
press "$(L notice.close)"

# --- rsvp-clipboard://read (what a Raycast Quicklink sends) --------------------
# Raycast resolves the link through Launch Services, which needs the scheme in Info.plist;
# `open -a` below delivers it even without that, so check the declaration on its own.
declares_read_scheme() {
  /usr/libexec/PlistBuddy -c "Print :CFBundleURLTypes" "$1/Contents/Info.plist" 2>/dev/null | grep -Eq "^[[:space:]]*rsvp-clipboard$"
}
declares_read_scheme "$APP" || fail "Info.plist does not declare the rsvp-clipboard scheme"
# `open -a` sends the link to this build, never to an installed copy of the app.
printf 'Hotel india juliet linkwordend' | pbcopy
open -a "$APP" "rsvp-clipboard://read"
wait_until "Reader opens for the read link" 10 reader_open
wait_until "link Reader reaches the last word" 30 window_shows "$READER" "linkwordend"
[ "$(pgrep -f "^$EXECUTABLE\$" | wc -l | tr -d ' ')" = 1 ] || fail "the read link started a second copy of the app"
pass "rsvp-clipboard://read reads the clipboard in the running app"
"$AX" "$PID" close "$READER" || fail "could not close the Reader"
wait_until "Reader closes" 5 reader_closed

printf 'November oscar reopenwordend' | pbcopy
open "$APP"
wait_until "Reopen starts the Reader" 10 reader_open
wait_until "Reopen reads the new clipboard" 30 window_shows "$READER" "reopenwordend"
pass "Opening the running app reads the clipboard"
press "$(L reader.help.hint)"
wait_until "Shortcut list opens" 5 window_shows "$READER" "$(L reader.help.speech)"
press "$(L reader.help.hint)"
wait_until "Shortcut list closes" 5 bash -c "! '$AX' $PID text '$READER' | grep -Fxq '$(L reader.help.speech)'"
pass "The Reader shows and hides its shortcut list"
"$AX" "$PID" close "$READER" || fail "could not close the Reader"
wait_until "Reader closes" 5 reader_closed

# --- Quit ----------------------------------------------------------------------
menu "$(L menu.quit)"
wait_until "Quit ends the app" 10 bash -c "! kill -0 $PID"
PID=""
pass "Quit ends the app"

log "OK: $PASSED checks passed ($LANGUAGE)"
