#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/.build/Notch Studio.app"
mkdir -p "$app/Contents/MacOS"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
    <key>CFBundleIdentifier</key><string>dev.flint.NotchStudio</string>
    <key>CFBundleExecutable</key><string>NotchStudio</string>
    <key>CFBundleName</key><string>Notch Studio</string>
    <key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
swiftc -target arm64-apple-macos14.0 Sources/Flint/OverlayWindow.swift \
    Scripts/NotchStudio/Studio.swift -o "$app/Contents/MacOS/NotchStudio"
codesign --force --sign - "$app"
open "$app"
