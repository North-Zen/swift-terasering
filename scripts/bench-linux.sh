#!/bin/sh
# Runs inside a Linux swift container, repository mounted at /src. Baseline benchmark, see docs/RESULTS.md section 9.
# Usage: bench-linux.sh [iterations for timing] [runs per variant]
# Step 1 (validity): with the malloc counting shim (tools/malloc-count), a variant that claims to allocate per iteration must show allocation
#   malloc counts that grow with the iteration count (at least 1 per iteration). A variant that does not is reported
#   INVALID, because the compiler may have removed or stack-promoted the allocation. Terasering and the hand-written
#   array must show counts that do not grow (a difference below 100 is start-up noise). So must the reused arrays and
#   withTemporaryAllocation (SE-0524), which claim no allocation per iteration.
# Step 2 (time): every variant, interleaved, release build. Indicative only: shared VM, no CPU pinning.
# BENCH_VALIDITY_ONLY=1 runs step 1 only (used by scripts/optimizer-watch.sh) and ends with VALIDITY PASS or VALIDITY FAIL.
set -u
N=${1:-100000000}; RUNS=${2:-3}
cd /src/Bench
swift --version 2>&1 | head -1
swift build -c release --scratch-path /tmp/bench-build > /tmp/bench-build.log 2>&1 || { cat /tmp/bench-build.log; exit 1; }
BIN=/tmp/bench-build/release/Bench
clang -shared -fPIC -O2 /src/tools/malloc-count/malloc-count.c -o /tmp/bench-malloc.so
VARIANTS="scratch-terasering-safe scratch-terasering-unsafe scratch-terasering-chained scratch-terasering-chained-every-iteration scratch-malloc scratch-array scratch-array-reuse scratch-temporary-allocation scratch-class-escaping scratch-class-nonescaping handles-terasering-pool handles-hand-written-array handles-class-escaping handles-class-nonescaping"
MUST_ALLOCATE="scratch-malloc scratch-array scratch-class-escaping handles-class-escaping"
INFO_ONLY="scratch-class-nonescaping handles-class-nonescaping"

echo "== validity: malloc-family calls at 1 and 100000 iterations (counting shim, covers the libraries too)"
BAD=0
for v in $VARIANTS; do
  m1=$(LD_PRELOAD=/tmp/bench-malloc.so $BIN $v 1 2>&1 | sed -n 's/^MALLOCS //p')
  out=$(LD_PRELOAD=/tmp/bench-malloc.so $BIN $v 100000 2>&1)
  m2=$(echo "$out" | sed -n 's/^MALLOCS //p'); chk=$(echo "$out" | grep '^variant=')
  case " $MUST_ALLOCATE " in
    *" $v "*) if [ $((m2 - m1)) -ge 100000 ]; then verdict="VALID baseline (allocates every iteration)"; else verdict="INVALID (allocation did not scale)"; BAD=1; fi ;;
    *) case " $INFO_ONLY " in
         *" $v "*) if [ $((m2 - m1)) -lt 100 ]; then verdict="INFO: the optimizer removed the allocation (not a valid baseline)"; else verdict="INFO: allocates"; fi ;;
         *) if [ $((m2 - m1)) -lt 100 ]; then verdict="VALID (no allocation per iteration; the difference is start-up noise)"; else verdict="UNEXPECTED (allocation grows)"; BAD=1; fi ;;
       esac ;;
  esac
  echo "$v: mallocs 1 iter=$m1, 100000 iter=$m2 -> $verdict; $chk"
  echo "$chk" | grep -q ' ok$' || BAD=1
done
if [ "${BENCH_VALIDITY_ONLY:-0}" = 1 ]; then
  [ $BAD -eq 0 ] && { echo "VALIDITY PASS"; exit 0; } || { echo "VALIDITY FAIL"; exit 1; }
fi

echo "== time ($N iterations, $RUNS runs, interleaved)"
r=1
while [ $r -le $RUNS ]; do
  for v in $VARIANTS; do
    s=$(date +%s.%N); $BIN $v $N > /dev/null; e=$(date +%s.%N)
    echo "$v run $r: $(awk "BEGIN{print $e - $s}") s"
  done
  r=$((r+1))
done
[ $BAD -eq 0 ] && echo "BENCH VALID" || { echo "BENCH INVALID"; exit 1; }
