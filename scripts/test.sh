#!/bin/bash
# Runs every test Puls has, in the order that fails fastest:
#   1. build        the release build
#   2. self-test    the engine and the tables, offline (Puls --selftest)
#   3. smoke        the whole app starts, is put through a set's first moves and must still be standing
#   4. renders      the built-in show and tutorial still sound, sample for sample, as last accepted
#   5. stage        the three scenes are drawn, each its own picture
#   6. screen test  the real window, driven the way a hand and a MIDI pad drive it (Puls --uitest)
#   7. swift test   the self-test again inside XCTest, in a debug build
# None of them touches the performer's data (they use the Puls-Deneme folder) or sends sound out.
# Leaves with 0 when all pass.   scripts/test.sh          everything
#                                 scripts/test.sh quick    without the screen test and swift test (about a minute)
#                                 scripts/test.sh accept   take the show's and the tutorial's sound as they are now
set -uo pipefail
cd "$(dirname "$0")/.."
failed=0
step() { printf '\n== %s\n' "$1"; }

step "build"
if ! swift build -c release 2>&1 | grep -E "error|Build complete"; then echo "BUILD FAILED"; exit 1; fi
swift build -c release >/dev/null 2>&1 || { echo "BUILD FAILED"; exit 1; }
BIN=.build/release/Puls

step "self-test"
out=$("$BIN" --selftest 2>&1); code=$?
echo "$out" | grep -E "^FAIL|ALL PASS|FAILED" || true
echo "$(echo "$out" | grep -c '^PASS') checks passed"
[ $code -eq 0 ] || failed=1

step "smoke"
out=$(perl -e 'alarm 90; exec @ARGV' "$BIN" --smoke --mute 2>&1); code=$?
echo "$out" | grep -E "^SMOKE" || echo "SMOKE FAILED: the app did not stay up (no SMOKE line; look in ~/Library/Logs/DiagnosticReports)"
[ $code -eq 0 ] || failed=1

step "renders"
# The built-in show and tutorial, rendered offline, must come out sample for sample as they were last
# accepted: any change to the engine, the drums or the scripts that alters the sound shows here.
# After a change that is meant to alter them:  scripts/test.sh accept
T=$(mktemp -d)
"$BIN" --render-show "$T/show.wav" >/dev/null 2>&1
"$BIN" --render-show "$T/tutorial.wav" --tutorial >/dev/null 2>&1
now=$( (cd "$T" && shasum -a 256 show.wav tutorial.wav) 2>/dev/null )
if [ "${1:-}" = "accept" ]; then
    echo "$now" > Tests/renders.sha256; echo "accepted the renders as they are now"
elif [ "$now" = "$(cat Tests/renders.sha256 2>/dev/null)" ] && [ -n "$now" ]; then
    echo "the show and the tutorial sound as accepted"
else
    echo "RENDERS DIFFER from Tests/renders.sha256 (if the change was meant: scripts/test.sh accept)"; failed=1
fi

step "stage"
# The three scenes of the stage are drawn off screen: each must come out, and none like another.
"$BIN" --shots "$T/shots" >/dev/null 2>&1
count=$(ls "$T/shots"/*.png 2>/dev/null | wc -l | tr -d ' ')
small=$(find "$T/shots" -name '*.png' -size -200k 2>/dev/null | wc -l | tr -d ' ')
unique=$(shasum -a 256 "$T/shots"/*.png 2>/dev/null | cut -d' ' -f1 | sort -u | wc -l | tr -d ' ')
if [ "$count" = 3 ] && [ "$small" = 0 ] && [ "$unique" = 3 ]; then echo "3 scenes drawn, each its own picture"; else echo "STAGE FAILED: $count pictures, $small nearly empty, $unique different"; failed=1; fi
rm -rf "$T"

if [ "${1:-}" != "quick" ] && [ "${1:-}" != "accept" ]; then
    step "screen test"
    # A few checks listen to the sound engine through the Mac's audio and fail now and then when it is
    # busy: one failure gets one more run before it counts.
    for attempt in 1 2; do
        out=$(perl -e 'alarm 480; exec @ARGV' "$BIN" --mute --uitest 2>&1); code=$?
        echo "$out" | grep -E "^FAIL|ALL PASS|FAILED" || true
        echo "$(echo "$out" | grep -c '^PASS') checks passed"
        [ $code -eq 0 ] && echo "$out" | grep -q "ALL PASS" && break
        [ $attempt -eq 1 ] && echo "(running it once more)"
        [ $attempt -eq 2 ] && failed=1
    done
fi

if [ "${1:-}" != "quick" ] && [ "${1:-}" != "accept" ]; then
    step "swift test"
    # The same self-test inside XCTest, in a debug build: what an IDE or a CI runs.
    out=$(perl -e 'alarm 600; exec @ARGV' swift test 2>&1); code=$?
    echo "$out" | grep -E "^FAIL|Executed [0-9]+ test" | tail -3
    echo "$out" | grep -q "with 0 failures" || failed=1
fi

printf '\n'
if [ $failed -eq 0 ]; then echo "ALL TESTS PASS"; else echo "SOME TESTS FAILED"; fi
exit $failed
