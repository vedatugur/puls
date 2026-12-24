#!/bin/zsh
# Builds the test plug-ins of Tests/VST3Fixtures into build/vst3, for the self-test and the screen test to load:
# PulsTest.vst3 (an effect and an instrument, each one object) and PulsTestSplit.vst3 (an effect in two
# parts with a panel of its own).
set -e
cd "$(dirname "$0")/.."
DIR=build/vst3
rm -rf $DIR
mkdir -p $DIR/obj
FLAGS=(-std=c++17 -arch arm64 -arch x86_64 -O1 -DRELEASE=1 -DNDEBUG -I Vendor/vst3 -Wno-everything -fvisibility=hidden)
clang++ $FLAGS -c Tests/VST3Fixtures/sdk.cpp -o $DIR/obj/sdk.o
clang++ $FLAGS -c Tests/VST3Fixtures/single.cpp -o $DIR/obj/single.o
clang++ $FLAGS -c Tests/VST3Fixtures/fixture.cpp -o $DIR/obj/fixture.o
clang++ $FLAGS -c Tests/VST3Fixtures/split_sdk.cpp -o $DIR/obj/split_sdk.o
clang++ $FLAGS -fobjc-arc -c Tests/VST3Fixtures/split.mm -o $DIR/obj/split.o

bundle() {  # name, objects…
  local name=$1; shift
  local out=$DIR/$name.vst3
  mkdir -p "$out/Contents/MacOS"
  clang++ -arch arm64 -arch x86_64 -bundle $DIR/obj/sdk.o "$@" -framework CoreFoundation -framework Cocoa \
    -exported_symbols_list Vendor/vst3/public.sdk/source/main/macexport.exp -o "$out/Contents/MacOS/$name"
  cat > "$out/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>$name</string>
<key>CFBundleIdentifier</key><string>local.puls.test.$name</string>
<key>CFBundleName</key><string>$name</string>
<key>CFBundlePackageType</key><string>BNDL</string>
<key>CFBundleVersion</key><string>1.0.0</string>
</dict></plist>
PLIST
  printf 'BNDL????' > "$out/Contents/PkgInfo"
  codesign --force -s - "$out" >/dev/null 2>&1
  echo "$out"
}
bundle PulsTest $DIR/obj/single.o $DIR/obj/fixture.o
bundle PulsTestSplit $DIR/obj/split_sdk.o $DIR/obj/split.o
rm -rf $DIR/obj
