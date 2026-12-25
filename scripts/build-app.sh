#!/bin/bash
# Builds a release binary and wraps it as build/Puls.app (or build/<name>.app with a name given).
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
# Replacing the bundle of a Puls that is running closes it. With a name given, the app is built beside
# it instead (scripts/build-app.sh Puls-next -> build/Puls-next.app), to be moved into place once the
# running one has quit.
APP="build/${1:-Puls}.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Puls "$APP/Contents/MacOS/Puls"
cp Resources/Info.plist "$APP/Contents/Info.plist"
if [ -f Resources/AppIcon.icns ]; then cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"; fi
# macOS remembers what Puls may open (microphone, Documents) by its signature. A plain ad-hoc signature is new
# with every build, so it would ask again each time; this one says "the app named local.puls.app", which stays.
# Only for builds on this Mac: any program here that takes that name would count as Puls. The package that is
# published (scripts/package.sh) keeps the plain signature.
codesign --force --sign - -r='designated => identifier "local.puls.app"' "$APP" >/dev/null 2>&1
echo "$APP"
