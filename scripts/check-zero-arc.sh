#!/bin/sh
# Pass/fail version of the zero-ARC check. Runs on Linux in a container with Swift, from a checkout whose root is
# given as the first argument (default /src). Exit 0 only if all of these hold:
#  Three modes are checked (the unsafe offsets and pointers, the safe spans, and the safe spans of a ChainedArena whose
#  second request chains a block in the first iteration only). For each, all of these hold:
#  1. retain, release, bridge retain/release, allocObject and slowAlloc counts are equal for 1 and 100000 iterations
#  2. the checksums are the expected ones (so the loop did its work and no error path ran)
#  3. the disassembly of the hot function does not mention retain, release or allocation entry points
# The loop is the one in Harness/Sources/HotLoop/main.swift. See docs/RESULTS.md for what this does and does not show.
set -eu
ROOT=${1:-/src}
cd "$ROOT/Harness"
swift build -c release --scratch-path /tmp/zc-build > /tmp/zc-build.log 2>&1 || { cat /tmp/zc-build.log; exit 1; }
BIN=/tmp/zc-build/release/HotLoop
clang -shared -fPIC -O2 "$ROOT/tools/arc-shim/shim.c" -o /tmp/zc-shim.so -ldl

fail=0
check_mode() {   # $1 = mode (unsafe|safe), $2 = pattern of the hot function's mangled name
  MODE=$1
  run() { LD_PRELOAD=/tmp/zc-shim.so "$BIN" "$1" "$MODE" 2>&1; }
  OUT1=$(run 1);      OUT2=$(run 100000)
  C1=$(echo "$OUT1" | grep '^COUNTS'); C2=$(echo "$OUT2" | grep '^COUNTS')
  echo "[$MODE] 1 iteration:      $C1"; echo "[$MODE] 100000 iterations: $C2"
  [ "$C1" = "$C2" ] || { echo "FAIL [$MODE]: counts differ between 1 and 100000 iterations"; fail=1; }
  echo "$OUT1" | grep -q 'checksum=2 '            || { echo "FAIL [$MODE]: checksum for 1 iteration"; fail=1; }
  echo "$OUT2" | grep -q 'checksum=24999950000 '  || { echo "FAIL [$MODE]: checksum for 100000 iterations"; fail=1; }
  SYM=$(nm "$BIN" | grep -E " [Tt] .*$2" | head -1 | awk '{print $3}')
  [ -n "$SYM" ] || { echo "FAIL [$MODE]: hot function symbol not found"; exit 1; }
  objdump -d --no-show-raw-insn "$BIN" | awk -v s="<$SYM>:" '$2==s{p=1} p{print} p&&/^$/{exit}' > /tmp/zc-hot-$MODE.s
  LINES=$(wc -l < /tmp/zc-hot-$MODE.s)
  [ "$LINES" -gt 20 ] || { echo "FAIL [$MODE]: hot function disassembly too short ($LINES lines), extraction failed"; fail=1; }
  if grep -E 'swift_retain|swift_release|swift_allocObject|swift_bridgeObject|swift_slowAlloc|swift_beginAccess|malloc|posix_memalign' /tmp/zc-hot-$MODE.s; then
    echo "FAIL [$MODE]: hot function mentions a reference counting or allocation entry point"; fail=1
  fi
  echo "[$MODE] hot function: $LINES disassembly lines"
}
check_mode unsafe '7HotLoop3hot'
check_mode safe   '7HotLoop7hotSafe'
check_mode chained '7HotLoop10hotChained'
[ "$fail" -eq 0 ] && echo "PASS" || { echo "FAILED"; exit 1; }
