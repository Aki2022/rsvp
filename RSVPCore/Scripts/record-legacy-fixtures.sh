#!/bin/sh
# Records the golden fixtures from the legacy reader (assets/*.swift).
# Usable only while assets/rsvp.swift still exists (until the workstream's
# ISSUE-11 removes it); afterwards the recorded JSON files are the frozen record.
set -eu

core_directory=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
repository_root=$(CDPATH= cd -- "$core_directory/.." && pwd)
legacy_reader="$repository_root/assets/rsvp.swift"
fixtures="$core_directory/Tests/RSVPCoreTests/Fixtures"

if [ ! -f "$legacy_reader" ]; then
  echo "legacy reader not found: assets/rsvp.swift (already removed?); the recorded fixtures are frozen" >&2
  exit 2
fi

work_directory=$(mktemp -d "${TMPDIR:-/tmp}/rsvp-legacy-fixtures.XXXXXX")
trap 'rm -rf "$work_directory"' EXIT HUP INT TERM

# Extract the tokenizing, markdown and timing functions (file-private in the
# legacy reader) and make them visible to the recorder.
extracted="$work_directory/LegacyFunctions.swift"
{
  printf 'import AppKit\nimport Foundation\nimport NaturalLanguage\n'
  awk '/^private let maximumFontSize/{copy=1} /^private final class RSVPQuizTextView/{copy=0} copy' "$legacy_reader" \
    | sed 's/^private //'
} > "$extracted"

if ! grep -q 'func tokenize' "$extracted" || ! grep -q 'func pause' "$extracted"; then
  echo "could not extract tokenize/pause from assets/rsvp.swift; the markers moved" >&2
  exit 1
fi

# Top-level code is allowed only in main.swift.
cp "$core_directory/Scripts/LegacyFixtureRecorder.swift" "$work_directory/main.swift"

xcrun swiftc \
  -module-cache-path "$work_directory/module-cache" \
  "$extracted" \
  "$repository_root/assets/RSVPTextCleaner.swift" \
  "$repository_root/assets/RSVPQuiz.swift" \
  "$work_directory/main.swift" \
  -o "$work_directory/recorder"

mkdir -p "$fixtures/neutral" "$fixtures/os"
"$work_directory/recorder" \
  "$core_directory/Scripts/legacy-fixture-inputs.json" \
  "$fixtures/neutral" \
  "$fixtures/os/tokenize-macos27.json"
