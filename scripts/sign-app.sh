#!/bin/bash
# Signs a built RSVP Clipboard.app with one code identity, inside out, and checks the result.
# Xcode signs Sparkle.framework but leaves its nested helpers ad hoc; Sparkle installs updates
# through those helpers, so every one of them must carry the same identity as the app.
#
# Usage: scripts/sign-app.sh <path to RSVP Clipboard.app> [identity]
# Env:   RSVP_SIGNING_IDENTITY (default "RSVP Clipboard Beta Signing").
set -euo pipefail

APP="${1:?usage: sign-app.sh <app> [identity]}"
IDENTITY="${2:-${RSVP_SIGNING_IDENTITY:-RSVP Clipboard Beta Signing}}"
fail() { echo "FAILED: $*" >&2; exit 1; }

[ -d "$APP" ] || fail "app not found: $APP"
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
[ -d "$SPARKLE" ] || fail "Sparkle.framework is not embedded"
COMPONENTS=("$SPARKLE"/Versions/B/XPCServices/*.xpc "$SPARKLE/Versions/B/Autoupdate" "$SPARKLE/Versions/B/Updater.app" "$SPARKLE")

for code in "${COMPONENTS[@]}" "$APP"; do
  [ -e "$code" ] || fail "missing component: ${code#"$APP/"}"
  out="$(codesign --force --sign "$IDENTITY" --timestamp=none --preserve-metadata=entitlements,requirements,flags "$code" 2>&1)" \
    || fail "could not sign ${code#"$APP/"}: $out"
done

codesign --verify --deep --strict "$APP" || fail "signature does not verify"
for code in "${COMPONENTS[@]}" "$APP"; do
  signer="$(codesign -dvv "$code" 2>&1 | sed -n 's/^Authority=//p' | head -1)"
  [ "$signer" = "$IDENTITY" ] || fail "${code#"$APP/"} is signed by \"${signer:-ad hoc}\", expected \"$IDENTITY\""
done
