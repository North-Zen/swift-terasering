#!/bin/sh
# Builds the library in Embedded Swift mode and runs a smoke program (scripts/embedded/Smoke.swift, which uses no
# Swift Testing and no Foundation). Needs a swift.org toolchain that ships the embedded standard libraries
# (usr/lib/swift/embedded); without them every step is skipped with a SKIP line and the script exits 0.
#
# 1. Compile only: the library and the smoke program for bare metal targets, 64-bit and 32-bit (no linker, no
#    C library: the library declares posix_memalign and free itself in that case, see Sources/Terasering/Block.swift).
# 2. On macOS: link and run on the host (arm64-apple-macos in Embedded mode, 64-bit): the smoke program must print
#    "embedded smoke ok", and each trap build (SMOKE_TRAP_* in Smoke.swift) must stop with a trap after printing
#    "trap expected next".
# 3. Link and run on wasm32 (32-bit) with node, the same runs, over a small C support file whose allocator fills
#    each block with 0xAB (memory from a real allocator is not zeroed). Skipped when node or wasm-ld is missing.
#
# Usage: check-embedded.sh [-Osize|-Onone|-O]     (default -Osize, the usual choice for a small target)
# With TERASERING_EMBEDDED_REQUIRED=1 (set in CI) a skipped step fails the script instead.
OPT=${1:--Osize}
REQUIRED=${TERASERING_EMBEDDED_REQUIRED:-0}
# Reports a step that cannot run here: a SKIP line, or a failure when the steps are required.
skip() { if [ "$REQUIRED" = 1 ]; then echo "FAIL  $1 (required by TERASERING_EMBEDDED_REQUIRED=1)"; FAILED=1; else echo "SKIP  $1"; fi; }
ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/scripts/use-swift-6.4.sh"
TC=$(dirname "$(command -v swiftc)")
swiftc --version 2>&1 | head -1
FAILED=0
if [ ! -e "$TC/../lib/swift/embedded/Swift.swiftmodule" ]; then
  skip "embedded checks: this toolchain has no embedded standard library ($TC/../lib/swift/embedded)"
  exit $FAILED
fi
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
TRAPS="SMOKE_TRAP_INDEX SMOKE_TRAP_RESET SMOKE_TRAP_CHAINED_RESET"
COMMON="-enable-experimental-feature Embedded -enable-experimental-feature Extern -enable-experimental-feature Lifetimes
  -swift-version 6 -wmo $OPT -strict-memory-safety -warnings-as-errors -parse-as-library"

lib() { # target extra-flags out-dir
  mkdir -p "$3"
  swiftc -target "$1" $2 $COMMON -module-name Terasering -emit-module -emit-module-path "$3/Terasering.swiftmodule" \
    -c -o "$3/Terasering.o" "$ROOT"/Sources/Terasering/*.swift
}
smoke() { # target extra-flags dir object-name [define]
  swiftc -target "$1" $2 $COMMON ${5:+-D $5} -I "$3" -module-name Smoke -c -o "$3/$4" "$ROOT/scripts/embedded/Smoke.swift"
}
# Checks one run: $1 label, $2 status, $3 output, $4 empty for the normal build or the trap condition. A trap is
# status 132 or 133 (SIGILL or SIGTRAP on the host; run-wasm.mjs exits 133 when the WebAssembly code traps).
judge() {
  if [ -z "$4" ]; then
    if [ "$2" -eq 0 ] && printf '%s' "$3" | tail -1 | grep -q 'embedded smoke ok'; then echo "PASS  run $1"
    else echo "FAIL  run $1: status $2: $3"; FAILED=1; fi
  else
    if { [ "$2" -eq 132 ] || [ "$2" -eq 133 ]; } && printf '%s' "$3" | grep -q 'trap expected next' \
       && ! printf '%s' "$3" | grep -q -e 'trap did not happen' -e 'embedded smoke ok'; then
      echo "PASS  run $1 $4 (trapped with status $2)"
    else echo "FAIL  run $1 $4: should trap after 'trap expected next'; status $2: $3"; FAILED=1; fi
  fi
}

echo "== compile only ($OPT)"
for t in arm64-apple-none-macho aarch64-none-none-elf riscv64-none-none-eabi armv7em-none-none-eabi \
         armv6m-none-none-eabi riscv32-none-none-eabi; do
  d="$WORK/$t"
  if lib "$t" "" "$d" > "$d.log" 2>&1 && smoke "$t" "" "$d" Smoke.o >> "$d.log" 2>&1; then echo "PASS  compile $t"
  else echo "FAIL  compile $t"; tail -20 "$d.log"; FAILED=1; fi
done

if [ "$(uname)" = Darwin ]; then
  echo "== run on this Mac (arm64-apple-macos, Embedded mode, $OPT)"
  d="$WORK/host"; T=arm64-apple-macos15; SDK="-sdk $(xcrun --sdk macosx --show-sdk-path)"
  if [ "$(uname -m)" != arm64 ]; then skip "run on this Mac (the embedded macOS library is arm64 only)"
  elif lib $T "$SDK" "$d" > "$d.log" 2>&1; then
    for define in "" $TRAPS; do
      exe="$d/smoke$define"
      if smoke $T "$SDK" "$d" "Smoke$define.o" "$define" >> "$d.log" 2>&1 \
         && swiftc -target $T $SDK $COMMON "$d/Smoke$define.o" "$d/Terasering.o" -o "$exe" >> "$d.log" 2>&1; then
        out=$("$exe" 2>&1); judge arm64-apple-macos $? "$out" "$define"
      else echo "FAIL  build arm64-apple-macos $define"; tail -20 "$d.log"; FAILED=1; fi
    done
  else echo "FAIL  build arm64-apple-macos"; tail -20 "$d.log"; FAILED=1; fi
else skip "run on the host: only a macOS arm64 host is linked and run here"
fi

echo "== run on wasm32 (32-bit, $OPT)"
if ! command -v node > /dev/null 2>&1; then skip "run wasm32: node is not installed"
elif [ ! -x "$TC/wasm-ld" ] || [ ! -x "$TC/clang" ]; then skip "run wasm32: the toolchain has no wasm-ld or clang"
else
  d="$WORK/wasm32"; T=wasm32-unknown-none-wasm
  if lib $T "" "$d" > "$d.log" 2>&1 && "$TC/clang" --target=wasm32-unknown-none -ffreestanding -nostdlib -O2 -c \
       -o "$d/support.o" "$ROOT/scripts/embedded/wasm-support.c" >> "$d.log" 2>&1; then
    for define in "" $TRAPS; do
      wasm="$d/smoke$define.wasm"
      if smoke $T "" "$d" "Smoke$define.o" "$define" >> "$d.log" 2>&1 \
         && "$TC/wasm-ld" --no-entry --export=__main_argc_argv --allow-undefined -o "$wasm" \
              "$d/Smoke$define.o" "$d/Terasering.o" "$d/support.o" >> "$d.log" 2>&1; then
        out=$(node "$ROOT/scripts/embedded/run-wasm.mjs" "$wasm" 2>&1); judge wasm32 $? "$out" "$define"
      else echo "FAIL  build wasm32 $define"; tail -20 "$d.log"; FAILED=1; fi
    done
  else echo "FAIL  build wasm32"; tail -20 "$d.log"; FAILED=1; fi
fi

[ $FAILED -eq 0 ] && echo "EMBEDDED: PASS" || echo "EMBEDDED: FAIL"
exit $FAILED
