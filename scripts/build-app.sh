#!/bin/bash
# Builds Snipshot.app into the package's dist folder and signs it ad hoc, for use on this Mac.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
BIN="$(swift build -c release --show-bin-path)/Snipshot"
APP="dist/Snipshot.app"
CONTENTS="$APP/Contents"

rm -rf "$APP"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"
cp "$BIN" "$CONTENTS/MacOS/Snipshot"
# Debug symbols name the folders the app was built in, so they are removed. Signed again below.
codesign --remove-signature "$CONTENTS/MacOS/Snipshot"
strip -S "$CONTENTS/MacOS/Snipshot"
cp -R Resources/Icons "$CONTENTS/Resources/Icons"
cp Resources/CaptureSound.wav Resources/TaskCompletedSound.wav Resources/ErrorSound.wav Resources/ActionCompletedSound.wav Resources/AppMark.png Resources/MenuBarIcon.png Resources/Assets.car LICENSE.txt "$CONTENTS/Resources/"

ICONSET="$(mktemp -d)/Snipshot.iconset"
mkdir -p "$ICONSET"
# The pictures come from scripts/make-icon.swift; the smallest sizes have heavier lines.
for size in 16 32 128 256 512; do
    for scale in 1 2; do
        pixels=$((size * scale))
        source=Resources/AppIcon.png
        if [ "$pixels" -le 64 ]; then source=Resources/AppIconSmall.png; fi
        suffix=""
        if [ "$scale" = 2 ]; then suffix="@2x"; fi
        sips -z "$pixels" "$pixels" "$source" --out "$ICONSET/icon_${size}x${size}${suffix}.png" >/dev/null
    done
done
iconutil -c icns "$ICONSET" -o "$CONTENTS/Resources/Snipshot.icns"
rm -rf "$(dirname "$ICONSET")"

cat > "$CONTENTS/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleExecutable</key><string>Snipshot</string>
    <key>CFBundleIconFile</key><string>Snipshot</string>
    <key>CFBundleIdentifier</key><string>local.snipshot</string>
    <key>CFBundleName</key><string>Snipshot</string>
    <!-- The app's own gray accent, used while the Mac's is Multicolor. -->
    <key>NSAccentColorName</key><string>AccentColor</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.17</string>
    <key>CFBundleVersion</key><string>17</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSMicrophoneUsageDescription</key><string>Snipshot records the microphone when you turn on microphone recording.</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSHumanReadableCopyright</key><string>Based on ShareX © 2007-2026 ShareX Team. Unofficial, GNU GPL v3.</string>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP"
echo "Built $APP"
