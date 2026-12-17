#!/bin/bash
# How much of Puls the tests run: builds a copy that records every line it executes, runs the self-test
# and the screen test in it, and prints the share of lines and functions run, file by file, least first.
# It takes a few minutes and builds into .build-cov. The debug build is slow: a few timing checks of the
# screen test may fail here without meaning anything; what counts is which code ran.
set -uo pipefail
cd "$(dirname "$0")/.."
C=$(mktemp -d)
swift build -c debug --build-path .build-cov -Xswiftc -profile-generate -Xswiftc -profile-coverage-mapping 2>&1 | grep -E "error|Build complete"
BIN=.build-cov/debug/Puls
LLVM_PROFILE_FILE="$C/self-%p.profraw" "$BIN" --selftest > "$C/self.log" 2>&1
echo "self-test: $(grep -c '^PASS' "$C/self.log") passed, $(grep -c '^FAIL' "$C/self.log") failed"
LLVM_PROFILE_FILE="$C/ui-%p.profraw" perl -e 'alarm 900; exec @ARGV' "$BIN" --mute --uitest > "$C/ui.log" 2>&1
echo "screen test: $(grep -c '^PASS' "$C/ui.log") passed, $(grep -c '^FAIL' "$C/ui.log") failed"
# The checks that run as processes of their own: the smoke test, the show and the tutorial rendered, the stage drawn.
LLVM_PROFILE_FILE="$C/smoke.profraw" perl -e 'alarm 120; exec @ARGV' "$BIN" --smoke --mute 2>&1 | grep -E "^SMOKE" || echo "smoke: no line"
LLVM_PROFILE_FILE="$C/show.profraw" "$BIN" --render-show "$C/show.wav" >/dev/null 2>&1
LLVM_PROFILE_FILE="$C/tut.profraw" "$BIN" --render-show "$C/tut.wav" --tutorial >/dev/null 2>&1
LLVM_PROFILE_FILE="$C/shots.profraw" "$BIN" --shots "$C/shots" >/dev/null 2>&1
# The command-line tools, each once (the same ones scripts/test.sh runs), a record to each process.
export LLVM_PROFILE_FILE="$C/tool-%p.profraw"
"$BIN" --write-demo "$C" >/dev/null 2>&1
"$BIN" --analyze "$C/Puls - Demo A.wav" >/dev/null 2>&1
"$BIN" --onsets "$C/Puls - Demo A.wav" >/dev/null 2>&1
"$BIN" --drum-levels >/dev/null 2>&1; "$BIN" --drum-levels --variants >/dev/null 2>&1; "$BIN" --drum-levels --timbre >/dev/null 2>&1
[ -d build/vst3/PulsTest.vst3 ] && "$BIN" --vst3-scan build/vst3/PulsTest.vst3 >/dev/null 2>&1
printf "synth.arp(false); synth.seq('a3 c4 e4', { cycle: 2 });\n" > "$C/piece.js"
perl -e 'alarm 300; exec @ARGV' "$BIN" --render-file "$C/piece.js" "$C/piece.wav" >/dev/null 2>&1; rm -f "$C/piece.wav"
perl -e 'alarm 30; exec @ARGV' "$BIN" --link-probe >/dev/null 2>&1
mkdir -p "$C/c"
printf '#!/bin/sh\nprintf %%s '"'"'{"result":"{\\"options\\":[{\\"title\\":\\"Darker\\",\\"code\\":\\"synth.arp(true)\\"}]}","is_error":false}'"'"'\n' > "$C/c/claude"; chmod +x "$C/c/claude"
PULS_CLAUDE="$C/c/claude" perl -e 'alarm 120; exec @ARGV' "$BIN" --sandbox --suggest "x" >/dev/null 2>&1
printf '#!/bin/sh\nprintf %%s '"'"'{"result":"synth.arp(true)","is_error":false}'"'"'\n' > "$C/c/claude"
PULS_CLAUDE="$C/c/claude" perl -e 'alarm 120; exec @ARGV' "$BIN" --sandbox --ask "coverage run request" >/dev/null 2>&1
rm -f "$HOME/Library/Application Support/Puls-Deneme/Performanslar/ai/coverage-run-request"*.js
unset LLVM_PROFILE_FILE
echo "renders and stage: $(ls "$C"/*.wav 2>/dev/null | wc -l | tr -d ' ') renders, $(ls "$C/shots"/*.png 2>/dev/null | wc -l | tr -d ' ') scenes"
grep -E "^FAIL" "$C/ui.log" | cut -c1-120
xcrun llvm-profdata merge -sparse "$C"/*.profraw -o "$C/all.profdata"
xcrun llvm-cov export "$BIN" -instr-profile="$C/all.profdata" -summary-only 2>/dev/null > "$C/cov.json"
python3 - "$C/cov.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
rows = []
for f in d['data'][0]['files']:
    n = f['filename']
    if '/Sources/Puls/' not in n or 'SelfTest' in n or 'UITest' in n: continue
    s = f['summary']
    rows.append((n.split('/Sources/Puls/')[1], s['lines']['count'], s['lines']['covered'], s['functions']['count'], s['functions']['covered']))
rows.sort(key=lambda r: r[2] / max(1, r[1]))
print("%-30s %6s %6s  %s" % ("file", "lines", "run", "functions"))
for r in rows: print("%-30s %6d %5.0f%%  %d/%d" % (r[0], r[1], 100 * r[2] / max(1, r[1]), r[4], r[3]))
tl = sum(r[1] for r in rows); tc = sum(r[2] for r in rows); tf = sum(r[3] for r in rows); tfc = sum(r[4] for r in rows)
print("TOTAL: %.1f%% of %d lines, %.1f%% of %d functions" % (100 * tc / tl, tl, 100 * tfc / tf, tf))
PY
rm -rf "$C"
