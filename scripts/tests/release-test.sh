#!/bin/bash
# Tests for the decisions in scripts/release.sh: version and build numbers, the clean-main
# precondition, the update-key check, the release notes and the appcast check. Sources release.sh
# (which does nothing when sourced) and runs each function against throwaway git repositories and
# sample files. Needs only git and bash; no network, no keychain, no Xcode.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=../release.sh
source "$REPO/scripts/release.sh"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/rsvp-release-test.XXXXXX")"
trap '/bin/rm -r "$TMP"' EXIT
PASSED=0; FAILED=0

ok()  { if ( "$@" ) >"$TMP/out" 2>&1; then PASSED=$((PASSED + 1)); else FAILED=$((FAILED + 1)); echo "FAIL  expected success: $*"; sed 's/^/      /' "$TMP/out"; fi; }
bad() { if ( "$@" ) >"$TMP/out" 2>&1; then FAILED=$((FAILED + 1)); echo "FAIL  expected failure: $*"; else PASSED=$((PASSED + 1)); fi; }
eq()  { # <expected> <command...>
  local expected="$1"; shift
  local actual; actual="$( "$@" 2>"$TMP/err" )" || true
  if [ "$actual" = "$expected" ]; then PASSED=$((PASSED + 1)); else FAILED=$((FAILED + 1)); echo "FAIL  $*: expected [$expected], got [$actual]"; sed 's/^/      /' "$TMP/err"; fi
}
has() { # <needle> <file>
  if grep -Fq -- "$1" "$2"; then PASSED=$((PASSED + 1)); else FAILED=$((FAILED + 1)); echo "FAIL  $2 does not contain [$1]"; fi
}

# --- next_version <requested> <last tag> <project version> ------------------------------------
eq "0.1.1" next_version "" "" "0.1.0"
eq "0.1.4" next_version "" "v0.1.3" "0.1.0"
eq "0.2.0" next_version "0.2.0" "v0.1.3" "0.1.0"
eq "0.1.1" next_version "0.1.1" "" "0.1.0"
bad next_version "0.1.3" "v0.1.3" "0.1.0"   # not newer than the last release
bad next_version "0.1.2" "v0.1.3" "0.1.0"
bad next_version "0.1.0" "" "0.1.0"         # not newer than the version already installed
bad next_version "1.2" "" "0.1.0"           # not X.Y.Z
bad next_version "v1.2.3" "" "0.1.0"
eq "0.1.10" next_version "" "v0.1.9" "0.1.0"
bad next_version "0.1.9" "v0.1.10" "0.1.0"  # numeric, not text, comparison

# --- appcast_max_build <appcast> and check_build <new> <previous max> --------------------------
cat > "$TMP/appcast.xml" <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <item><title>0.1.2</title><sparkle:version>31</sparkle:version><sparkle:channel>early</sparkle:channel>
      <enclosure url="https://example.invalid/v0.1.2/RSVP-Clipboard-0.1.2.zip" sparkle:edSignature="abc=" length="1" type="application/octet-stream"/></item>
    <item><title>0.1.1</title><sparkle:version>9</sparkle:version>
      <enclosure url="https://example.invalid/v0.1.1/RSVP-Clipboard-0.1.1.zip" sparkle:edSignature="def=" length="1" type="application/octet-stream"/></item>
  </channel>
</rss>
XML
eq "31" appcast_max_build "$TMP/appcast.xml"
eq "0" appcast_max_build "$TMP/missing.xml"
eq "2" appcast_item_count "$TMP/appcast.xml"
eq "0" appcast_item_count "$TMP/missing.xml"
ok check_build 32 31
bad check_build 31 31
bad check_build 30 31
bad check_build "" 0
bad check_build 12a 0

# --- check_appcast <appcast> <build> <url prefix> <channel> <items before> --------------------
ok  check_appcast "$TMP/appcast.xml" 31 "https://example.invalid/v0.1.2/" early 1
bad check_appcast "$TMP/appcast.xml" 32 "https://example.invalid/v0.1.2/" early 1   # build not listed
bad check_appcast "$TMP/appcast.xml" 31 "https://example.invalid/v9.9.9/" early 1   # wrong download URL
bad check_appcast "$TMP/appcast.xml" 31 "https://example.invalid/v0.1.2/" "" 1      # early item, normal release
bad check_appcast "$TMP/appcast.xml" 9 "https://example.invalid/v0.1.1/" early 1    # normal item, early release
ok  check_appcast "$TMP/appcast.xml" 9 "https://example.invalid/v0.1.1/" "" 1
bad check_appcast "$TMP/appcast.xml" 31 "https://example.invalid/v0.1.2/" early 2   # an older item was dropped
sed 's/ sparkle:edSignature="abc="//' "$TMP/appcast.xml" > "$TMP/unsigned.xml"
bad check_appcast "$TMP/unsigned.xml" 31 "https://example.invalid/v0.1.2/" early 1  # new item not signed

# --- check_public_key <generate_keys> <Info.plist> ---------------------------------------------
cat > "$TMP/Info.plist" <<'XML'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>SUPublicEDKey</key><string>PUBLICKEY=</string></dict></plist>
XML
printf '#!/bin/sh\n[ "$1 $2 $3" = "--account rsvp-clipboard -p" ] && echo PUBLICKEY=\n' > "$TMP/keys-match"
printf '#!/bin/sh\necho OTHERKEY=\n' > "$TMP/keys-other"
printf '#!/bin/sh\nexit 1\n' > "$TMP/keys-missing"
chmod +x "$TMP"/keys-*
ok  check_public_key "$TMP/keys-match" "$TMP/Info.plist"
bad check_public_key "$TMP/keys-other" "$TMP/Info.plist"
bad check_public_key "$TMP/keys-missing" "$TMP/Info.plist"

# --- check_clean_main <repo> (clean, on main, equal to origin/main) ---------------------------
git_q() { git -C "$1" "${@:2}" >/dev/null 2>&1; }
# Commits what is staged with plumbing (no commit hooks run in these throwaway repositories).
commit() { # <repo> <message>
  local tree parent c
  tree="$(git -C "$1" write-tree)"
  parent="$(git -C "$1" rev-parse -q --verify HEAD || true)"
  c="$(GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=test GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=test \
    git -C "$1" commit-tree "$tree" ${parent:+-p "$parent"} -m "$2")"
  git -C "$1" update-ref HEAD "$c"
}
git init -q --bare -b main "$TMP/origin.git"
git clone -q "$TMP/origin.git" "$TMP/work" 2>/dev/null
git_q "$TMP/work" switch -q -c main
echo a > "$TMP/work/a"; git_q "$TMP/work" add a; commit "$TMP/work" "feat: first"
git_q "$TMP/work" push -q origin main
ok  check_clean_main "$TMP/work"
echo b > "$TMP/work/a"
bad check_clean_main "$TMP/work"                      # uncommitted change
git_q "$TMP/work" checkout -- a
echo u > "$TMP/work/untracked"
bad check_clean_main "$TMP/work"                      # untracked file
/bin/rm "$TMP/work/untracked"
commit "$TMP/work" "fix: local only"
bad check_clean_main "$TMP/work"                      # ahead of origin/main
git_q "$TMP/work" push -q origin main
ok  check_clean_main "$TMP/work"
git_q "$TMP/work" switch -q -c topic
bad check_clean_main "$TMP/work"                      # not on main
git_q "$TMP/work" switch -q main

# --- release_notes <repo> <last tag> ------------------------------------------------------------
eq "- First version with automatic updates." release_notes "$TMP/work" ""
dist="$TMP/work/RSVPApp/Distribution"
mkdir -p "$dist"
first_notes="$dist/RELEASE-NOTES-FIRST.md"
: > "$first_notes"
eq "- First version with automatic updates." release_notes "$TMP/work" ""
printf '%s\n' '公開ベータ' 'Public beta' > "$first_notes"
eq "$(cat "$first_notes")" release_notes "$TMP/work" ""
rm "$first_notes"
rmdir "$dist"
git_q "$TMP/work" tag v0.1.1
commit "$TMP/work" "feat(reader): faster start (#30)"
commit "$TMP/work" "docs(ws): record progress (#31)"
commit "$TMP/work" "fix: keep the speed after a restart (#32)"
commit "$TMP/work" "test: more cases (#33)"
commit "$TMP/work" "chore: tidy (#34)"
release_notes "$TMP/work" "v0.1.1" > "$TMP/notes.md"
eq "2" grep -c '^- ' "$TMP/notes.md"
has "- fix: keep the speed after a restart (#32)" "$TMP/notes.md"
has "- feat(reader): faster start (#30)" "$TMP/notes.md"
git_q "$TMP/work" tag v0.1.2
eq "- Maintenance release." release_notes "$TMP/work" "v0.1.2"

echo "release-test: $PASSED passed, $FAILED failed"
[ "$FAILED" -eq 0 ]
