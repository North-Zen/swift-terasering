#!/bin/sh
# Runs inside a Linux swift:6.2 container, from the repository root (mounted at /src).
# Builds the HotLoop harness in release mode, counts runtime calls with an LD_PRELOAD shim for 1 and
# 100000 iterations, and prints the disassembly of the hot function.
set -eu
cd /src
swift --version 2>&1
uname -srm
# Build in a scratch directory inside the container so the Mac's .build is not touched.
swift build -c release --product HotLoop --scratch-path /tmp/build 2>&1 | tail -3
BIN=/tmp/build/release/HotLoop
clang -shared -fPIC -O2 tools/arc-shim/shim.c -o /tmp/shim.so -ldl
for n in 1 100000; do
  echo "== iterations=$n"
  LD_PRELOAD=/tmp/shim.so $BIN $n
done
echo "== hot function symbol"
nm "$BIN" | grep -E " [Tt] .*3hot" || true
SYM=$(nm "$BIN" | grep -E " [Tt] .*3hot" | head -1 | awk '{print $3}')
echo "== disassembly of $SYM"
objdump -d --no-show-raw-insn "$BIN" | awk -v s="<$SYM>:" '$2==s{p=1} p{print} p&&/^$/{exit}' > /tmp/hot.s
wc -l < /tmp/hot.s | sed 's/^/instruction lines: /'
echo "-- call instructions in the hot function (aarch64: bl, blr; x86_64: call), and branches to named symbols (tail calls):"
grep -E "[[:space:]](call|callq|bl|blr)[[:space:]]" /tmp/hot.s || echo "(no call instructions)"
grep -E "[[:space:]](b|jmp)[[:space:]].*<[^+>]+>" /tmp/hot.s || echo "(no branches to named symbols)"
echo "-- last 6 lines of the function:"
tail -6 /tmp/hot.s
echo "-- any retain/release/alloc mention:"
grep -E "swift_retain|swift_release|swift_allocObject|swift_bridgeObject|swift_slowAlloc|swift_beginAccess" /tmp/hot.s || echo "(none)"
echo "== static scan of every Terasering function in the binary (callees of the hot function included)"
objdump -d --no-show-raw-insn "$BIN" | awk '
  /^[0-9a-f]+ <.*>:$/ { name=$2; inT = (name ~ /Terasering/) ; if (inT) fns++ ; next }
  inT && /(bl|blr|call|b|jmp)[[:space:]].*<.*>/ { print name "  " $0 }' > /tmp/tera-calls.txt
echo "Terasering functions in the binary:"
objdump -d --no-show-raw-insn "$BIN" | grep -cE '^[0-9a-f]+ <.*Terasering.*>:$'
echo "-- branch/call targets from Terasering functions (unique):"
sed -E 's/.*<([^>+]+)[^>]*>.*/\1/' /tmp/tera-calls.txt | sort | uniq -c
echo "-- retain/release/alloc targets among them:"
grep -E "swift_retain|swift_release|swift_allocObject|swift_bridgeObject|swift_slowAlloc|swift_beginAccess|malloc|posix_memalign" /tmp/tera-calls.txt || echo "(none)"
echo "== perf available?"
command -v perf || echo "perf: not installed in this image"
