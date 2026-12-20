#!/bin/bash
# Builds the limited-beta zip: Release build signed with the self-signed beta identity
# (scripts/create-signing-cert.sh), signature and bundled-resource checks, then a zip with
# the install notes. Output: dist/RSVP-Clipboard-<version>-beta.zip and its .sha256.
#
# Env: RSVP_SIGNING_IDENTITY (default "RSVP Clipboard Beta Signing");
#      RSVP_VERSION and RSVP_BUILD override the version and build number (mise run release sets them);
#      RSVP_SPARKLE_ZIP_DIR=<folder> also writes <folder>/RSVP-Clipboard-<version>.zip, the app alone,
#      for Sparkle (mise run release sets it).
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
  ${RSVP_VERSION:+MARKETING_VERSION="$RSVP_VERSION"} ${RSVP_BUILD:+CURRENT_PROJECT_VERSION="$RSVP_BUILD"} \
  build > "$WORK/build.log" 2>&1; then
  grep -E '\.swift:[0-9]+:[0-9]+: error:|error: |BUILD FAILED' "$WORK/build.log" | head -20 || true
  fail "build failed (log: $WORK/build.log)"
fi
APP="$WORK/dd/Build/Products/Release/RSVP Clipboard.app"
[ -d "$APP" ] || fail "built app not found: $APP"

# Both archives carry the same terms inside the signed bundle.
RESOURCES="$APP/Contents/Resources"
cp "$REPO/LICENSE" "$RESOURCES/RSVP-LICENSE.txt"
cp "$REPO/licenses/RSVP-MIT.txt" "$RESOURCES/RSVP-MIT.txt"
cp "$WORK/dd/SourcePackages/artifacts/sparkle/Sparkle/LICENSE" "$RESOURCES/Sparkle-LICENSE.txt"

echo "== Signing the app and Sparkle's helpers with the beta identity"
"$REPO/scripts/sign-app.sh" "$APP" "$IDENTITY"

echo "== Checking the app"
codesign --verify --deep --strict "$APP" || fail "signature does not verify"
AUTHORITY="$(codesign -dvv "$APP" 2>&1 | sed -n 's/^Authority=//p' | head -1)"
[ "$AUTHORITY" = "$IDENTITY" ] || fail "signed by \"$AUTHORITY\", expected \"$IDENTITY\""
for resource in BudouX/ja.json BudouX/LICENSE BudouX/NOTICE; do
  [ -s "$APP/Contents/Resources/RSVPCore_RSVPCore.bundle/Contents/Resources/$resource" ] || fail "missing $resource"
done
for language in en ja; do
  [ -d "$APP/Contents/Resources/$language.lproj" ] || fail "missing $language localization"
done
if otool -L "$APP/Contents/MacOS/RSVP Clipboard" | grep -q '\.debug\.dylib'; then fail "Debug build packaged"; fi
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")"
[ -z "${RSVP_VERSION:-}" ] || [ "$VERSION" = "$RSVP_VERSION" ] || fail "built version $VERSION, expected $RSVP_VERSION"
[ -z "${RSVP_BUILD:-}" ] || [ "$BUILD" = "$RSVP_BUILD" ] || fail "built build number $BUILD, expected $RSVP_BUILD"

echo "== Packaging $VERSION ($BUILD)"
STAGE="$WORK/stage"
mkdir -p "$STAGE" "$DIST"
ditto "$APP" "$STAGE/RSVP Clipboard.app"
cp "$REPO/LICENSE" "$STAGE/RSVP-LICENSE.txt"
cp "$REPO/RSVPApp/Distribution/INSTALL.txt" "$STAGE/INSTALL.txt"
ZIP="$DIST/RSVP-Clipboard-$VERSION-beta.zip"
[ -f "$ZIP" ] && /bin/rm "$ZIP"
(cd "$STAGE" && ditto -c -k --sequesterRsrc . "$ZIP")
(cd "$DIST" && shasum -a 256 "$(basename "$ZIP")" > "$(basename "$ZIP").sha256")

# The zip must unpack to an app whose signature still verifies.
CHECK="$WORK/unzipped"
ditto -x -k "$ZIP" "$CHECK"
cmp "$REPO/RSVPApp/Distribution/INSTALL.txt" "$CHECK/INSTALL.txt"
bash "$REPO/scripts/tests/beta-notice.sh" "$CHECK/INSTALL.txt"
cmp "$REPO/LICENSE" "$CHECK/RSVP-LICENSE.txt"
cmp "$REPO/LICENSE" "$CHECK/RSVP Clipboard.app/Contents/Resources/RSVP-LICENSE.txt"
codesign --verify --deep --strict "$CHECK/RSVP Clipboard.app" || fail "signature broken after zip round trip"

if [ -n "${RSVP_SPARKLE_ZIP_DIR:-}" ]; then
  mkdir -p "$RSVP_SPARKLE_ZIP_DIR"
  SPARKLE_ZIP="$RSVP_SPARKLE_ZIP_DIR/RSVP-Clipboard-$VERSION.zip"
  (cd "$(dirname "$APP")" && ditto -c -k --sequesterRsrc --keepParent "$(basename "$APP")" "$SPARKLE_ZIP")
  ditto -x -k "$SPARKLE_ZIP" "$WORK/sparkle-unzipped"
  [ "$(ls "$WORK/sparkle-unzipped")" = "RSVP Clipboard.app" ] || fail "Sparkle zip must hold only the app"
  codesign --verify --deep --strict "$WORK/sparkle-unzipped/RSVP Clipboard.app" || fail "Sparkle zip signature broken after round trip"
  echo "== Sparkle zip: $SPARKLE_ZIP"
fi

echo "== OK: $ZIP"
cat "$ZIP.sha256"
echo "   Signed by \"$IDENTITY\" (self-signed, not notarized). Build files: $WORK"
