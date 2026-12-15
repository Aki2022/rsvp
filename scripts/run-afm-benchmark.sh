#!/usr/bin/env bash
# Opt-in live benchmark of the Apple Foundation Models adapter (RSVPApp/Tests/AFMProviderTests.swift,
# AFMLiveBenchmarkTests). It makes REAL on-device and cloud model calls; cloud calls are capped inside the
# test (hard ceiling 38, against the workstream limit of 50). Run it once per integration, not in CI.
#
# Usage: scripts/run-afm-benchmark.sh [report-path]
#   report-path  where to write the JSON report (default: build/afm-benchmark/report.json, git-ignored).
#                The report holds only aggregate counts, pass rates, lengths, call counts and redacted excerpts.
# Environment:
#   RSVP_AFM_BENCHMARK_ENFORCE=1  fail the test run when a pass-rate threshold is missed (default: measure only).
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
report="${1:-${repo_root}/build/afm-benchmark/report.json}"
mkdir -p "$(dirname "${report}")"
rm -f "${report}"

# xcodebuild forwards only TEST_RUNNER_-prefixed variables into the test process, with the prefix removed.
export TEST_RUNNER_RSVP_RUN_AFM_BENCHMARK=1
export TEST_RUNNER_RSVP_AFM_BENCHMARK_REPORT="${report}"
if [[ "${RSVP_AFM_BENCHMARK_ENFORCE:-}" == "1" ]]; then
  export TEST_RUNNER_RSVP_AFM_BENCHMARK_ENFORCE=1
fi

xcodebuild test \
  -project "${repo_root}/RSVPApp/RSVPClipboard.xcodeproj" \
  -scheme RSVPClipboard \
  -destination 'platform=macOS,arch=arm64' \
  -only-testing:RSVPAppTests/AFMLiveBenchmarkTests

# A skipped test exits 0 too, so a missing report means the benchmark did not actually run.
if [[ ! -s "${report}" ]]; then
  echo "error: the benchmark produced no report; the test was skipped or failed before reporting." >&2
  exit 1
fi
echo "AFM benchmark report: ${report}"
