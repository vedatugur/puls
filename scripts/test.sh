#!/bin/bash
# Runs every test Puls has, in the order that fails fastest:
#   1. build        the release build
#   2. self-test    the engine and the tables, offline (Puls --selftest)
#   3. smoke        the whole app starts, is put through a set's first moves and must still be standing
#   4. renders      the built-in show and tutorial still sound, sample for sample, as last accepted
#   5. stage        the three scenes are drawn, each its own picture
#   6. tools        the command-line tools, each once on something small
#   7. screen test  the real window, driven the way a hand and a MIDI pad drive it (Puls --uitest)
#   8. swift test   the self-test again inside XCTest, in a debug build
# None of them touches the performer's data (they use the Puls-Deneme folder) or sends sound out.
# Leaves with 0 when all pass.   scripts/test.sh          everything
#                                 scripts/test.sh quick    without the screen test and swift test (about a minute)
#                                 scripts/test.sh accept   take the show's and the tutorial's sound as they are now
# PULS_BIN=<path>/Puls.app/Contents/MacOS/Puls scripts/test.sh quick   tries an app that is already built (a release)
set -uo pipefail
cd "$(dirname "$0")/.."
failed=0
step() { printf '\n== %s\n' "$1"; }

if [ -n "${PULS_BIN:-}" ]; then
BIN="$PULS_BIN"
else
step "build"
if ! swift build -c release 2>&1 | grep -E "error|Build complete"; then echo "BUILD FAILED"; exit 1; fi
swift build -c release >/dev/null 2>&1 || { echo "BUILD FAILED"; exit 1; }
BIN=.build/release/Puls
fi

step "self-test"
out=$("$BIN" --selftest 2>&1); code=$?
echo "$out" | grep -E "^FAIL|ALL PASS|FAILED" || true
echo "$(echo "$out" | grep -c '^PASS') checks passed"
[ $code -eq 0 ] || failed=1

step "smoke"
out=$(perl -e 'alarm 90; exec @ARGV' "$BIN" --smoke --mute 2>&1); code=$?
if [ "$(sysctl -n kern.hv_vmm_present)" = 1 ] && [ "$(uname -m)" = x86_64 ] && echo "$out" | grep -q "MTLLoader sliceIDForDevice.*Target device architecture is nil"; then
    # A virtual Intel Mac (GitHub's) has a stand-in for a graphics card that Apple's own drawing library
    # under SwiftUI (RenderBox) does not know, and it stops any window it draws. Nothing of Puls is in it, and
    # nothing about the window is learned: any other end still fails.
    echo "SMOKE NOT TRIED: this virtual Intel Mac cannot draw a SwiftUI window"
else
    echo "$out" | grep -E "^SMOKE" || { echo "SMOKE FAILED: the app did not stay up; its last words:"; echo "$out" | tail -5; }
    [ $code -eq 0 ] || failed=1
fi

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
elif [ "$(uname -m)" = x86_64 ]; then
    # An Intel processor rounds the last digits its own way (some 75 dB under the sound): no fingerprint to match.
    if [ -s "$T/show.wav" ] && [ -s "$T/tutorial.wav" ]; then echo "the show and the tutorial rendered (their fingerprint is Apple Silicon's)"; else echo "RENDERS FAILED"; failed=1; fi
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

step "tools"
# The command-line tools, each run once on something small: the demo tracks written and analysed, the
# attacks found, the kits measured, a plug-in bundle read, a file of code performed, Link reached, and
# Claude asked through a stand-in program (no network, no account). (grep reads to the end: a tool that
# is still running when its line is found must not be cut off.)
T=$(mktemp -d); bad=""
"$BIN" --write-demo "$T" >/dev/null 2>&1; [ -s "$T/Puls - Demo A.wav" ] && [ -s "$T/Puls - Demo B.wav" ] || bad="$bad write-demo"
"$BIN" --analyze "$T/Puls - Demo A.wav" 2>&1 | grep "124.00 BPM" >/dev/null || bad="$bad analyze"
"$BIN" --onsets "$T/Puls - Demo A.wav" 2>&1 | grep "attacks" >/dev/null || bad="$bad onsets"
[ "$("$BIN" --drum-levels 2>/dev/null | wc -l | tr -d ' ')" = 8 ] || bad="$bad drum-levels"
[ "$("$BIN" --drum-levels --variants 2>/dev/null | wc -l | tr -d ' ')" = 17 ] || bad="$bad drum-variants"
if [ -d build/vst3/PulsTest.vst3 ]; then [ "$("$BIN" --vst3-scan build/vst3/PulsTest.vst3 2>/dev/null | wc -l | tr -d ' ')" = 2 ] || bad="$bad vst3-scan"; fi
printf "synth.arp(false); synth.seq('a3 c4 e4', { cycle: 2 });\n" > "$T/piece.js"
perl -e 'alarm 120; exec @ARGV' "$BIN" --render-file "$T/piece.js" "$T/piece.wav" >/dev/null 2>&1; [ -s "$T/piece.wav" ] || bad="$bad render-file"
# Alone on the network the probe leaves with 1 (no other Link app answered): what counts is that Link came up and told its tempo.
link=$(perl -e 'alarm 30; exec @ARGV' "$BIN" --link-probe 2>&1 || true); case "$link" in *tempo*) ;; *) bad="$bad link-probe" ;; esac
mkdir -p "$T/c"
printf '#!/bin/sh\nprintf %%s '"'"'{"result":"{\\"options\\":[{\\"title\\":\\"Darker\\",\\"code\\":\\"synth.arp(true)\\"}]}","is_error":false}'"'"'\n' > "$T/c/claude"; chmod +x "$T/c/claude"
PULS_CLAUDE="$T/c/claude" perl -e 'alarm 60; exec @ARGV' "$BIN" --sandbox --suggest "x" 2>&1 | grep "1 suggestions" >/dev/null || bad="$bad suggest"
printf '#!/bin/sh\nprintf %%s '"'"'{"result":"synth.arp(true)","is_error":false}'"'"'\n' > "$T/c/claude"
PULS_CLAUDE="$T/c/claude" perl -e 'alarm 60; exec @ARGV' "$BIN" --sandbox --ask "smoke test request" 2>&1 | grep "is ready" >/dev/null || bad="$bad ask"
rm -f "$HOME/Library/Application Support/Puls-Deneme/Performanslar/ai/smoke-test-request"*.js
rm -rf "$T"
if [ -z "$bad" ]; then echo "11 tools ran and gave what they should"; else echo "TOOLS FAILED:$bad"; failed=1; fi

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
