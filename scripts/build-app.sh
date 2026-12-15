#!/bin/bash
# Builds a release binary and wraps it as build/Solen.app.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
APP="build/Solen.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Solen "$APP/Contents/MacOS/Solen"
cp scripts/Info.plist "$APP/Contents/Info.plist"
if [ -f scripts/AppIcon.icns ]; then cp scripts/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"; fi
codesign --force --sign - "$APP" >/dev/null 2>&1
echo "$APP"
