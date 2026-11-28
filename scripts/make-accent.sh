#!/bin/bash
# Compiles Accent/Assets.xcassets, the app's own accent color, into Resources/Assets.car. Run it
# after changing the color. It needs Xcode for actool; building the app does not.
set -euo pipefail
cd "$(dirname "$0")/.."

OUT="$(mktemp -d)"
DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}" xcrun actool Accent/Assets.xcassets \
    --compile "$OUT" --platform macosx --minimum-deployment-target 14.0 --accent-color AccentColor \
    --output-partial-info-plist "$OUT/partial.plist" >/dev/null
cp "$OUT/Assets.car" Resources/Assets.car
rm -rf "$OUT"
echo "Wrote Resources/Assets.car"
