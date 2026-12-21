#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
notes="${1:-RSVPApp/Distribution/INSTALL.txt}"
for term in '公開ベータ' 'public beta' 'SHA-256' 'Apple silicon' '26.4' 'GitHub' 'Claude Code' 'Codex' '90日' '90 days' 'CSV'; do
  grep -Fq "$term" "$notes" || { echo "Missing install notice: $term"; exit 1; }
done
if grep -Ei 'limited beta|限定ベータ' "$notes" README.md README.ja.md; then exit 1; fi
echo 'Beta notices present'
