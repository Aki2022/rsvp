#!/bin/bash
# Prepares a release on this Mac and stops right before publishing it (`mise run release`).
#
#   scripts/release.sh [--version X.Y.Z] [--early]
#
# 1. Preconditions: a clean tree on main equal to origin/main, gh signed in, the signing identity,
#    Sparkle's tools (resolved from Package.resolved) and the update key in the keychain matching
#    SUPublicEDKey in Info.plist.
# 2. Version and build: --version, or the last v* tag (or the project's MARKETING_VERSION when there
#    is none) with the patch number raised. The build number is the commit count of main, and must be
#    greater than every build in the published appcast (fetched from the latest GitHub Release).
# 3. Gates: mise run verify, ui-smoke en and ui-smoke ja.
# 4. package-beta with that version and build, plus an app-only zip for Sparkle.
# 5. Release notes from the PR subjects (feat and fix) since the last tag.
# 6. generate_appcast signs the zip with the update key and adds it to the previous appcast
#    (--early puts it on the early channel only), then the appcast is checked.
# 7. Stops and prints the `gh release create` command. Publishing is the owner's decision.
#
# Each step prints its name; on failure the script prints the step it stopped at.
# Output: dist/release-v<version>/. Sourcing this file only defines the functions (for tests).

GITHUB_REPO="Aki2022/rsvp"
UPDATE_KEY_ACCOUNT="rsvp-clipboard"
EARLY_CHANNEL="early"

# --- Decisions (tested by scripts/tests/release-test.sh) ---------------------------------------

is_semver() { [[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; }

# Succeeds when version $1 is greater than version $2 (X.Y.Z, numeric per part).
version_gt() {
  local a b i
  IFS=. read -r -a a <<< "$1"; IFS=. read -r -a b <<< "$2"
  for i in 0 1 2; do
    [ "${a[$i]}" -gt "${b[$i]}" ] && return 0
    [ "${a[$i]}" -lt "${b[$i]}" ] && return 1
  done
  return 1
}

# next_version <requested or ""> <last tag or ""> <project version>
next_version() {
  local requested="$1" last_tag="$2" project="$3" base major minor patch
  base="${last_tag#v}"; [ -n "$base" ] || base="$project"
  is_semver "$base" || { echo "cannot read the version \"$base\"" >&2; return 1; }
  if [ -n "$requested" ]; then
    is_semver "$requested" || { echo "--version must be X.Y.Z, got \"$requested\"" >&2; return 1; }
    version_gt "$requested" "$base" || { echo "version $requested is not newer than $base" >&2; return 1; }
    echo "$requested"; return 0
  fi
  IFS=. read -r major minor patch <<< "$base"
  echo "$major.$minor.$((patch + 1))"
}

appcast_max_build() {
  [ -f "$1" ] || { echo 0; return 0; }
  sed -n 's:.*<sparkle\:version>\([0-9][0-9]*\)</sparkle\:version>.*:\1:p' "$1" | sort -n | tail -1 | grep . || echo 0
}

appcast_item_count() {
  [ -f "$1" ] || { echo 0; return 0; }
  grep -c '<item>' "$1" || true
}

# check_build <new build> <highest published build>
check_build() {
  [[ "$1" =~ ^[0-9]+$ ]] || { echo "build number \"$1\" is not a number" >&2; return 1; }
  [ "$1" -gt "$2" ] || { echo "build $1 is not greater than the published build $2" >&2; return 1; }
}

# The <item> block that lists build $2, on one line.
appcast_item() {
  tr '\n' ' ' < "$1" | sed 's:</item>:</item>\n:g' | grep -F "<sparkle:version>$2</sparkle:version>"
}

# check_appcast <appcast> <build> <download URL prefix> <channel or ""> <items before>
check_appcast() {
  local appcast="$1" build="$2" prefix="$3" channel="$4" before="$5" item
  item="$(appcast_item "$appcast" "$build")" || { echo "appcast does not list build $build" >&2; return 1; }
  [[ "$item" == *"url=\"$prefix"* ]] || { echo "build $build is not downloaded from $prefix" >&2; return 1; }
  [[ "$item" == *'sparkle:edSignature="'* ]] || { echo "build $build has no EdDSA signature" >&2; return 1; }
  if [ -n "$channel" ]; then
    [[ "$item" == *"<sparkle:channel>$channel</sparkle:channel>"* ]] || { echo "build $build is not on the $channel channel" >&2; return 1; }
  else
    [[ "$item" != *"<sparkle:channel>"* ]] || { echo "build $build is on a channel, expected none" >&2; return 1; }
  fi
  [ "$(appcast_item_count "$appcast")" -gt "$before" ] || { echo "appcast lost earlier items (had $before)" >&2; return 1; }
}

# check_public_key <generate_keys> <Info.plist>
check_public_key() {
  local keychain plist
  keychain="$("$1" --account "$UPDATE_KEY_ACCOUNT" -p 2>/dev/null | tail -1)" \
    || { echo "no update key \"$UPDATE_KEY_ACCOUNT\" in the keychain" >&2; return 1; }
  plist="$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$2")"
  [ -n "$keychain" ] && [ "$keychain" = "$plist" ] \
    || { echo "the keychain's update key does not match SUPublicEDKey in Info.plist" >&2; return 1; }
}

# check_clean_main <repo>: no changes or untracked files, on main, equal to origin/main (fetched).
check_clean_main() {
  local repo="$1"
  [ -z "$(git -C "$repo" status --porcelain)" ] || { echo "the working tree has changes" >&2; return 1; }
  [ "$(git -C "$repo" symbolic-ref --short -q HEAD)" = main ] || { echo "not on main" >&2; return 1; }
  git -C "$repo" fetch -q origin main || { echo "cannot fetch origin/main" >&2; return 1; }
  [ "$(git -C "$repo" rev-parse HEAD)" = "$(git -C "$repo" rev-parse origin/main)" ] \
    || { echo "main is not equal to origin/main" >&2; return 1; }
}

# release_notes <repo> <last tag or "">: feat and fix subjects since the tag, as a Markdown list.
release_notes() {
  local repo="$1" tag="$2" notes
  if [ -z "$tag" ]; then
    local first="$repo/RSVPApp/Distribution/RELEASE-NOTES-FIRST.md"
    if [ -s "$first" ]; then
      cat "$first"
    else
      echo "- First version with automatic updates."
    fi
    return
  fi
  notes="$(git -C "$repo" log --first-parent --format='%s' "$tag..HEAD" | grep -E '^(feat|fix)(\(|:|!)' | sed 's/^/- /' || true)"
  if [ -n "$notes" ]; then echo "$notes"; else echo "- Maintenance release."; fi
}

# --- The release --------------------------------------------------------------------------------

main() {
  local requested="" channel=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --version) requested="${2:-}"; shift 2 ;;
      --early) channel="$EARLY_CHANNEL"; shift ;;
      *) echo "usage: scripts/release.sh [--version X.Y.Z] [--early]" >&2; exit 2 ;;
    esac
  done

  local repo identity
  repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  identity="${RSVP_SIGNING_IDENTITY:-RSVP Clipboard Beta Signing}"
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/rsvp-release.XXXXXX")"
  local work="$WORK"
  trap 'rc=$?; [ "$rc" -eq 0 ] || echo "STOPPED at step $STEP_NUMBER: $STEP (work files: $WORK)" >&2' EXIT

  begin "preconditions"
  check_clean_main "$repo"
  gh auth status >/dev/null 2>&1 || { echo "gh is not signed in" >&2; return 1; }
  xcodebuild -version >/dev/null 2>&1 || { echo "Xcode is required" >&2; return 1; }
  security find-identity -p codesigning | grep -Fq "\"$identity\"" \
    || { echo "signing identity \"$identity\" not found; run: mise run create-signing-cert" >&2; return 1; }
  echo "   resolving Sparkle's tools from Package.resolved"
  xcodebuild -resolvePackageDependencies -project "$repo/RSVPApp/RSVPClipboard.xcodeproj" \
    -clonedSourcePackagesDirPath "$work/spm" > "$work/resolve.log" 2>&1 \
    || { echo "cannot resolve the Swift packages ($work/resolve.log)" >&2; return 1; }
  local bin="$work/spm/artifacts/sparkle/Sparkle/bin"
  [ -x "$bin/generate_appcast" ] || { echo "Sparkle's generate_appcast not found in $bin" >&2; return 1; }
  check_public_key "$bin/generate_keys" "$repo/RSVPApp/Sources/Resources/Info.plist"

  begin "version and build number"
  git -C "$repo" fetch -q --tags origin
  local last_tag project version build out
  last_tag="$(git -C "$repo" describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null || true)"
  project="$(sed -n 's/.*MARKETING_VERSION = \([0-9.]*\);/\1/p' "$repo/RSVPApp/RSVPClipboard.xcodeproj/project.pbxproj" | sort -u)"
  [ "$(echo "$project" | wc -l | tr -d ' ')" = 1 ] || { echo "MARKETING_VERSION differs between configurations" >&2; return 1; }
  version="$(next_version "$requested" "$last_tag" "$project")"
  [ -z "$(git -C "$repo" ls-remote --tags origin "refs/tags/v$version")" ] || { echo "tag v$version already exists" >&2; return 1; }
  build="$(git -C "$repo" rev-list --count HEAD)"
  out="$repo/dist/release-v$version"
  [ ! -e "$out" ] || { echo "$out already exists; remove it to prepare this release again" >&2; return 1; }
  mkdir -p "$work/feed"
  if gh release download --repo "$GITHUB_REPO" --pattern appcast.xml --dir "$work/feed" > "$work/download.log" 2>&1; then
    echo "   previous appcast: $(appcast_item_count "$work/feed/appcast.xml") item(s), highest build $(appcast_max_build "$work/feed/appcast.xml")"
  elif grep -qi 'release not found' "$work/download.log"; then
    echo "   no published release yet: this is the first appcast"
  else
    echo "cannot download the previous appcast ($work/download.log)" >&2; return 1
  fi
  local before; before="$(appcast_item_count "$work/feed/appcast.xml")"
  check_build "$build" "$(appcast_max_build "$work/feed/appcast.xml")"
  echo "   $version (build $build)${channel:+, $channel channel}${last_tag:+, after $last_tag}"

  begin "gates: verify, ui-smoke en, ui-smoke ja"
  (cd "$repo" && mise run verify) > "$work/verify.log" 2>&1 || { tail -20 "$work/verify.log" >&2; echo "verify failed ($work/verify.log)" >&2; return 1; }
  for language in en ja; do
    (cd "$repo" && mise run ui-smoke -- "$language") > "$work/ui-$language.log" 2>&1 \
      || { tail -20 "$work/ui-$language.log" >&2; echo "ui-smoke $language failed ($work/ui-$language.log)" >&2; return 1; }
    grep -E '^OK:' "$work/ui-$language.log" | sed 's/^/   /'
  done

  begin "package $version ($build)"
  RSVP_VERSION="$version" RSVP_BUILD="$build" RSVP_SPARKLE_ZIP_DIR="$work/feed" \
    "$repo/scripts/package-beta.sh" > "$work/package.log" 2>&1 \
    || { tail -20 "$work/package.log" >&2; echo "package-beta failed ($work/package.log)" >&2; return 1; }
  local zip="$work/feed/RSVP-Clipboard-$version.zip"
  [ -f "$zip" ] || { echo "Sparkle zip not found: $zip" >&2; return 1; }

  begin "release notes"
  release_notes "$repo" "$last_tag" > "$work/feed/RSVP-Clipboard-$version.md"
  sed 's/^/   /' "$work/feed/RSVP-Clipboard-$version.md"

  begin "appcast"
  local prefix="https://github.com/$GITHUB_REPO/releases/download/v$version/"
  "$bin/generate_appcast" --account "$UPDATE_KEY_ACCOUNT" --download-url-prefix "$prefix" --embed-release-notes --maximum-versions 0 \
    ${channel:+--channel "$channel"} "$work/feed" > "$work/appcast.log" 2>&1 \
    || { cat "$work/appcast.log" >&2; echo "generate_appcast failed" >&2; return 1; }
  check_appcast "$work/feed/appcast.xml" "$build" "$prefix" "$channel" "$before"

  begin "stop before publishing"
  mkdir -p "$out"
  cp "$zip" "$work/feed/appcast.xml" "$work/feed/RSVP-Clipboard-$version.md" "$out/"
  cp "$repo/dist/RSVP-Clipboard-$version-beta.zip" "$repo/dist/RSVP-Clipboard-$version-beta.zip.sha256" "$out/"
  local commit; commit="$(git -C "$repo" rev-parse HEAD)"
  cat <<EOF
   Ready: $out
   Nothing has been published. After the owner approves, run:

   gh release create v$version --repo $GITHUB_REPO --target $commit --latest \\
     --title "RSVP Clipboard $version" --notes-file "$out/RSVP-Clipboard-$version.md" \\
     "$out/RSVP-Clipboard-$version.zip" "$out/appcast.xml" \\
     "$out/RSVP-Clipboard-$version-beta.zip" "$out/RSVP-Clipboard-$version-beta.zip.sha256"
EOF
  STEP="done"
}

STEP=""; STEP_NUMBER=0; WORK=""
begin() { STEP_NUMBER=$((STEP_NUMBER + 1)); STEP="$1"; echo "== [$STEP_NUMBER/7] $1"; }

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -euo pipefail
  main "$@"
fi
