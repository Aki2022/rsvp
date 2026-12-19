#!/bin/bash
# Builds the limited-beta zip: Release build signed with the self-signed beta identity
# (scripts/create-signing-cert.sh), signature and bundled-resource checks, then a zip with
# the install notes. Output: dist/RSVP-Clipboard-<version>-beta.zip and its .sha256.
#
# Env: RSVP_SIGNING_IDENTITY (default "RSVP Clipboard Beta Signing").
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
IDENTITY="${RSVP_SIGNING_IDENTITY:-RSVP Clipboard Beta Signing}"
DIST="$REPO/dist"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/rsvp-package.XXXXXX")"

fail() { echo "FAILED: $*" >&2; exit 1; }

security find-identity -p codesigning | grep -Fq "\"$IDENTITY\"" \
  || fail "signing identity \"$IDENTITY\" not found; run: mise run create-signing-cert"
xcodebuild -version >/dev/null 2>&1 || fail "Xcode is required to build the app"

echo "== Building Release (log: $WORK/build.log)"
if ! xcodebuild -project "$REPO/RSVPApp/RSVPClipboard.xcodeproj" -scheme RSVPClipboard -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath "$WORK/dd" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$IDENTITY" DEVELOPMENT_TEAM="" OTHER_CODE_SIGN_FLAGS="--timestamp=none" \
  build > "$WORK/build.log" 2>&1; then
  grep -E '\.swift:[0-9]+:[0-9]+: error:|error: |BUILD FAILED' "$WORK/build.log" | head -20 || true
  fail "build failed (log: $WORK/build.log)"
fi
APP="$WORK/dd/Build/Products/Release/RSVP Clipboard.app"
[ -d "$APP" ] || fail "built app not found: $APP"

echo "== Signing Sparkle's helpers with the beta identity"
# Xcode signs Sparkle.framework but leaves its nested helpers ad hoc. Sign inside out (helpers,
# then the framework, then the app whose seal covers the framework), keeping each one's entitlements.
SPARKLE_BUILT="$APP/Contents/Frameworks/Sparkle.framework"
if [ -d "$SPARKLE_BUILT" ]; then
  for code in "$SPARKLE_BUILT"/Versions/B/XPCServices/*.xpc "$SPARKLE_BUILT/Versions/B/Autoupdate" \
    "$SPARKLE_BUILT/Versions/B/Updater.app" "$SPARKLE_BUILT" "$APP"; do
    codesign --force --sign "$IDENTITY" --timestamp=none --preserve-metadata=entitlements,requirements,flags "$code" \
      >> "$WORK/sign.log" 2>&1 || fail "could not sign ${code#"$APP/"} (log: $WORK/sign.log)"
  done
fi

echo "== Checking the app"
codesign --verify --deep --strict "$APP" || fail "signature does not verify"
AUTHORITY="$(codesign -dvv "$APP" 2>&1 | sed -n 's/^Authority=//p' | head -1)"
[ "$AUTHORITY" = "$IDENTITY" ] || fail "signed by \"$AUTHORITY\", expected \"$IDENTITY\""
# Sparkle's helpers install the update; every one must carry the same identity as the app.
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
[ -d "$SPARKLE" ] || fail "Sparkle.framework is not embedded"
for code in "$SPARKLE"/Versions/B/XPCServices/*.xpc "$SPARKLE/Versions/B/Autoupdate" "$SPARKLE/Versions/B/Updater.app" "$SPARKLE"; do
  [ -e "$code" ] || fail "missing Sparkle component: ${code#"$APP/"}"
  signer="$(codesign -dvv "$code" 2>&1 | sed -n 's/^Authority=//p' | head -1)"
  [ "$signer" = "$IDENTITY" ] || fail "${code#"$APP/"} is signed by \"${signer:-ad hoc}\", expected \"$IDENTITY\""
done
for resource in BudouX/ja.json BudouX/LICENSE BudouX/NOTICE; do
  [ -s "$APP/Contents/Resources/RSVPCore_RSVPCore.bundle/Contents/Resources/$resource" ] || fail "missing $resource"
done
for language in en ja; do
  [ -d "$APP/Contents/Resources/$language.lproj" ] || fail "missing $language localization"
done
if otool -L "$APP/Contents/MacOS/RSVP Clipboard" | grep -q '\.debug\.dylib'; then fail "Debug build packaged"; fi
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")"

echo "== Packaging $VERSION ($BUILD)"
STAGE="$WORK/stage"
mkdir -p "$STAGE" "$DIST"
ditto "$APP" "$STAGE/RSVP Clipboard.app"
cp "$REPO/RSVPApp/Distribution/INSTALL.txt" "$STAGE/INSTALL.txt"
ZIP="$DIST/RSVP-Clipboard-$VERSION-beta.zip"
[ -f "$ZIP" ] && /bin/rm "$ZIP"
(cd "$STAGE" && ditto -c -k --sequesterRsrc . "$ZIP")
(cd "$DIST" && shasum -a 256 "$(basename "$ZIP")" > "$(basename "$ZIP").sha256")

# The zip must unpack to an app whose signature still verifies.
CHECK="$WORK/unzipped"
ditto -x -k "$ZIP" "$CHECK"
codesign --verify --deep --strict "$CHECK/RSVP Clipboard.app" || fail "signature broken after zip round trip"

echo "== OK: $ZIP"
cat "$ZIP.sha256"
echo "   Signed by \"$IDENTITY\" (self-signed, not notarized). Build files: $WORK"
