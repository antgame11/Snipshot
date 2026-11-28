#!/bin/bash
# Runs the tests with full Xcode or with Apple's Command Line Tools alone.
set -euo pipefail
cd "$(dirname "$0")/.."

TOOLS="$(xcode-select -p)"
# The Command Line Tools keep the testing macros' plug-in where SwiftPM does not look.
if [[ "$TOOLS" == */CommandLineTools && -d "$TOOLS/usr/lib/swift/host/plugins/testing" ]]; then
    exec swift test -Xswiftc -plugin-path -Xswiftc "$TOOLS/usr/lib/swift/host/plugins/testing" "$@"
fi
exec swift test "$@"
