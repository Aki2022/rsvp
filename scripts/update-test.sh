#!/bin/bash
# Proves that an installed copy updates itself through Sparkle, without GitHub.
#
# Builds an old and a new Debug copy under a separate bundle ID (so Sparkle's settings are not the
# owner's) with a feed on 127.0.0.1, signs both like the beta, lists the new one in a local appcast
# signed with the real update key, starts the old copy with its own data folder, lets Sparkle download
# the update automatically, asks the app to quit normally and checks that the bundle on disk is now the
# new build. The owner's app, data, update settings and the network outside this Mac are not touched.
#
# Env: RSVP_SIGNING_IDENTITY (default "RSVP Clipboard Beta Signing");
#      RSVP_UPDATE_TEST_WORK=<folder> keeps the builds, feed and logs there.
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
IDENTITY="${RSVP_SIGNING_IDENTITY:-RSVP Clipboard Beta Signing}"
BUNDLE_ID="com.rsvpclipboard.app.updatetest"
OLD_VERSION="0.0.1"; OLD_BUILD="9001"
NEW_VERSION="0.0.2"; NEW_BUILD="9002"
KEEP_WORK="${RSVP_UPDATE_TEST_WORK:-}"
WORK="${RSVP_UPDATE_TEST_WORK:-$(mktemp -d "${TMPDIR:-/tmp}/rsvp-update-test.XXXXXX")}"
mkdir -p "$WORK"
WORK="$(cd "$WORK" && pwd -P)"
FEED_DIR="$WORK/feed"
INSTALLED="$WORK/install/RSVP Clipboard.app"
EXECUTABLE="$INSTALLED/Contents/MacOS/RSVP Clipboard"
SERVER_PID=""

log() { echo "$*"; }
fail() { echo "FAIL  $*" >&2; exit 1; }

cleanup() {
  [ -n "$SERVER_PID" ] && kill "$SERVER_PID" 2>/dev/null || true
  pkill -f "^${EXECUTABLE}\$" 2>/dev/null || true
  pkill -f "$WORK/install/" 2>/dev/null || true
  defaults delete "$BUNDLE_ID" >/dev/null 2>&1 || true
  [ -d "$HOME/Library/Caches/$BUNDLE_ID" ] && /bin/rm -r "$HOME/Library/Caches/$BUNDLE_ID" || true
  [ -d "$HOME/Library/HTTPStorages/$BUNDLE_ID" ] && /bin/rm -r "$HOME/Library/HTTPStorages/$BUNDLE_ID" || true
  # Keep the builds and logs after a failure, or when the caller chose the folder.
  if [ "$1" -eq 0 ] && [ -z "$KEEP_WORK" ]; then /bin/rm -r "$WORK"; fi
}
trap 'cleanup $?' EXIT

security find-identity -p codesigning | grep -Fq "\"$IDENTITY\"" \
  || fail "signing identity \"$IDENTITY\" not found; run: mise run create-signing-cert"

PORT="$(python3 -I -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')"
FEED_URL="http://127.0.0.1:$PORT/appcast.xml"

build() { # <name> <version> <build>
  log "Building $1 ($2, build $3) ..."
  if ! xcodebuild -project "$REPO/RSVPApp/RSVPClipboard.xcodeproj" -scheme RSVPClipboard -configuration Debug \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath "$WORK/dd-$1" \
    PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID" MARKETING_VERSION="$2" CURRENT_PROJECT_VERSION="$3" \
    RSVP_UPDATE_FEED_URL="$FEED_URL" \
    CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$IDENTITY" DEVELOPMENT_TEAM="" OTHER_CODE_SIGN_FLAGS="--timestamp=none" \
    build > "$WORK/build-$1.log" 2>&1; then
    grep -E '\.swift:[0-9]+:[0-9]+: error:|BUILD FAILED' "$WORK/build-$1.log" | head -20 || true
    fail "build failed: $WORK/build-$1.log"
  fi
  "$REPO/scripts/sign-app.sh" "$WORK/dd-$1/Build/Products/Debug/RSVP Clipboard.app" "$IDENTITY"
}

bundle_build() { /usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$1/Contents/Info.plist"; }

build old "$OLD_VERSION" "$OLD_BUILD"
build new "$NEW_VERSION" "$NEW_BUILD"

# --- Local feed: the new build, signed with the real update key ------------------------------
SPARKLE_BIN="$(ls -d "$WORK"/dd-new/SourcePackages/artifacts/sparkle/Sparkle/bin)"
mkdir -p "$FEED_DIR"
(cd "$WORK/dd-new/Build/Products/Debug" && ditto -c -k --sequesterRsrc --keepParent "RSVP Clipboard.app" "$FEED_DIR/RSVP-Clipboard-$NEW_VERSION.zip")
"$SPARKLE_BIN/generate_appcast" --account rsvp-clipboard --download-url-prefix "http://127.0.0.1:$PORT/" \
  "$FEED_DIR" > "$WORK/appcast.log" 2>&1 || fail "generate_appcast failed: $WORK/appcast.log"
grep -Fq "<sparkle:version>$NEW_BUILD</sparkle:version>" "$FEED_DIR/appcast.xml" || fail "appcast does not list build $NEW_BUILD"
grep -Fq 'sparkle:edSignature=' "$FEED_DIR/appcast.xml" || fail "appcast item has no EdDSA signature"

python3 -I -m http.server "$PORT" --bind 127.0.0.1 --directory "$FEED_DIR" > "$WORK/server.log" 2>&1 &
SERVER_PID=$!

# --- Install the old build and let Sparkle find the new one ----------------------------------
mkdir -p "$WORK/install"
ditto "$WORK/dd-old/Build/Products/Debug/RSVP Clipboard.app" "$INSTALLED"
[ "$(bundle_build "$INSTALLED")" = "$OLD_BUILD" ] || fail "installed copy is not build $OLD_BUILD"
defaults delete "$BUNDLE_ID" >/dev/null 2>&1 || true
defaults write "$BUNDLE_ID" SUEnableAutomaticChecks -bool YES
defaults write "$BUNDLE_ID" SUAutomaticallyUpdate -bool YES
defaults write "$BUNDLE_ID" SUHasLaunchedBefore -bool YES
defaults write "$BUNDLE_ID" SULastCheckTime -date "2000-01-01 00:00:00 +0000"

open -n --env RSVP_DATA_ROOT="$WORK/data" "$INSTALLED"
deadline=$((SECONDS + 60))
until grep -q "GET /RSVP-Clipboard-$NEW_VERSION.zip" "$WORK/server.log" 2>/dev/null; do
  [ "$SECONDS" -lt "$deadline" ] || fail "Sparkle did not download the update within 60 s (server log: $WORK/server.log)"
  sleep 1
done
log "PASS  Sparkle found build $NEW_BUILD in the local appcast and downloaded it"

# Sparkle extracts the archive and starts its installer, which waits for the app to quit.
deadline=$((SECONDS + 60))
until pgrep -f "Sparkle.framework/Versions/B/Autoupdate|$BUNDLE_ID.*Installer" >/dev/null 2>&1; do
  [ "$SECONDS" -lt "$deadline" ] || fail "Sparkle's installer did not start within 60 s"
  sleep 1
done
sleep 2

# A normal quit, as from the menu: Sparkle installs the waiting update on termination.
swift -e "import AppKit; for app in NSRunningApplication.runningApplications(withBundleIdentifier: \"$BUNDLE_ID\") { app.terminate() }" >/dev/null 2>&1
deadline=$((SECONDS + 90))
until [ "$(bundle_build "$INSTALLED" 2>/dev/null || true)" = "$NEW_BUILD" ]; do
  [ "$SECONDS" -lt "$deadline" ] || fail "the installed copy is still build $(bundle_build "$INSTALLED" 2>/dev/null || echo '?') after 90 s"
  sleep 1
done
codesign --verify --deep --strict "$INSTALLED" || fail "the updated copy's signature does not verify"
log "PASS  the installed copy was replaced: build $OLD_BUILD -> $NEW_BUILD, signature verifies"
log "OK: Sparkle update from $OLD_VERSION ($OLD_BUILD) to $NEW_VERSION ($NEW_BUILD)"
