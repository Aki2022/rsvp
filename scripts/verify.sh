#!/bin/bash
# The repository check, run by `mise run verify` (also from reinstall's post:project-restore).
# Always runs the RSVPCore tests and the release script tests (scripts/tests/release-test.sh). With Xcode, also builds the app and runs its unit tests.
# Without Xcode (Command Line Tools only) the app step is skipped, and the skip is printed.
#
# Env: RSVP_VERIFY_APP=build  build the app without running its unit tests (faster).
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"

echo "== RSVPCore tests"
"$REPO/RSVPCore/Scripts/test.sh"

echo "== release script tests"
"$REPO/scripts/tests/release-test.sh"

if ! xcodebuild -version >/dev/null 2>&1; then
  echo "== SKIPPED: app build and app tests (xcodebuild needs Xcode; only Command Line Tools found)."
  echo "   Verified: RSVPCore tests only."
  exit 0
fi

ACTION=test
[ "${RSVP_VERIFY_APP:-}" = build ] && ACTION=build
LOG="$(mktemp "${TMPDIR:-/tmp}/rsvp-verify.XXXXXX")"
echo "== RSVPClipboard app: xcodebuild $ACTION (log: $LOG)"
if xcodebuild -project "$REPO/RSVPApp/RSVPClipboard.xcodeproj" -scheme RSVPClipboard \
  -destination 'platform=macOS,arch=arm64' "$ACTION" > "$LOG" 2>&1; then
  grep -E 'Executed [0-9]+ tests' "$LOG" | tail -1 || true
  echo "== OK: RSVPCore tests and app $ACTION passed."
  [ "$ACTION" = build ] && echo "   Skipped by request: app unit tests (RSVP_VERIFY_APP=build)."
  exit 0
fi
grep -E '\.swift:[0-9]+:[0-9]+: error:|error: |Test Case .* failed|\*\* (BUILD|TEST) FAILED' "$LOG" | head -40 || true
echo "== FAILED: app $ACTION (full log: $LOG)"
exit 1
