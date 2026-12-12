#!/bin/sh
# Runs the core package tests.
# With Command Line Tools only (Swift 6.4), the build intermittently omits the
# swift-testing macro plugin ("plugin for module 'TestingMacros' not found"),
# even from a clean build. Passing the toolchain's testing plugin directory
# explicitly made 5/5 clean and 3/3 incremental runs pass (2026-12-13).
set -eu

core_directory=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
toolchain_usr=$(dirname "$(dirname "$(xcrun --find swift)")")
testing_plugins="$toolchain_usr/lib/swift/host/plugins/testing"

if [ -d "$testing_plugins" ]; then
  swift test --package-path "$core_directory" -Xswiftc -plugin-path -Xswiftc "$testing_plugins" "$@"
else
  swift test --package-path "$core_directory" "$@"
fi
