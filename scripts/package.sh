#!/bin/bash
# Builds the app the way it is given to others: one Puls.app for Apple Silicon and Intel Macs, with the
# version in it, zipped with its checksum.   scripts/package.sh 1.2.3  ->  build/release/Puls-1.2.3.zip
# build/Puls.app, the one opened on this Mac, is left alone.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${1:?a version, e.g. scripts/package.sh 1.2.3}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?$ ]] || { echo "not a version: $VERSION (1.2.3 or 1.2.3-beta.1)"; exit 1; }

# The Apple Silicon build is the everyday one; the Intel one has a folder of its own beside it.
swift build -c release --arch arm64
swift build -c release --arch x86_64 --scratch-path .build/x86_64-release
ARM="$(swift build -c release --arch arm64 --show-bin-path)/Puls"
INTEL="$(swift build -c release --arch x86_64 --scratch-path .build/x86_64-release --show-bin-path)/Puls"

OUT=build/release
APP="$OUT/Puls.app"
rm -rf "$OUT"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Licenses"
lipo -create "$ARM" "$INTEL" -output "$APP/Contents/MacOS/Puls"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp LICENSE "$APP/Contents/Resources/Licenses/Puls (GPL-3.0).txt"
cp Vendor/link/LICENSE.md "$APP/Contents/Resources/Licenses/Ableton Link.md"
cp Vendor/vst3/LICENSE.txt "$APP/Contents/Resources/Licenses/VST3 SDK.txt"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# macOS takes numbers only here: 1.2.3-beta.1 is 1.2.3 in the app. The build number is the count of commits.
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${VERSION%%-*}" \
                        -c "Set :CFBundleVersion $(git rev-list --count HEAD)" "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"

# What is handed out is what was meant: both processors, a whole signature, and the version asked for.
codesign --verify --strict "$APP"
[ "$(lipo -archs "$APP/Contents/MacOS/Puls" | tr ' ' '\n' | sort | xargs)" = "arm64 x86_64" ] || { echo "not both processors"; exit 1; }
ditto -c -k --keepParent "$APP" "$OUT/Puls-$VERSION.zip"
(cd "$OUT" && shasum -a 256 "Puls-$VERSION.zip" > "Puls-$VERSION.zip.sha256")
ls -lh "$OUT" | tail -n +2
