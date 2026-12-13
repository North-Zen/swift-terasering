#!/bin/sh
# Optimizer watch: do the baselines still allocate, and does Terasering still not allocate, on a given Swift release?
#
#   sh scripts/optimizer-watch.sh [image ...]      default image: docker.io/library/swift:6.4.3
#
# The value claims in docs/CHOOSING.md and docs/RESULTS.md compare Terasering with baselines that allocate on every
# iteration. A newer optimizer may remove or stack-promote those allocations, and then the comparison no longer says
# what the docs say. For each image this runs only the validity step of scripts/bench-linux.sh (BENCH_VALIDITY_ONLY=1:
# the malloc counting shim, 1 and 100000 iterations, no timing) and prints one table per toolchain.
#
# Fails (exit 1) when, on any image: a baseline that must allocate stopped allocating, a variant that must not
# allocate (Terasering, the reused array, withTemporaryAllocation, the hand-written array) started allocating, a
# checksum is wrong, or the build fails. The two "class instances that stay in the loop" variants are information
# only: the optimizer is expected to remove their allocation.
#
# Runs on the host with podman (or the engine named in CONTAINER_ENGINE). Takes about one to two minutes per image,
# most of it the release build. Run it for every new Swift release (CONTRIBUTING.md, "For each new Swift release").
ROOT=$(cd "$(dirname "$0")/.." && pwd)
ENGINE=${CONTAINER_ENGINE:-podman}
[ $# -eq 0 ] && set -- docker.io/library/swift:6.4.3
LOG=$(mktemp -d)
FAIL=0
for img in "$@"; do
  safe=$(echo "$img" | tr '/:' '__')
  "$ENGINE" run --rm -e BENCH_VALIDITY_ONLY=1 -v "$ROOT":/src:ro "$img" sh /src/scripts/bench-linux.sh \
    > "$LOG/$safe.log" 2>&1
  rc=$?
  echo "== $img: $(grep -m1 -i 'swift version' "$LOG/$safe.log" || echo 'swift version unknown')"
  printf '%-30s %-13s %-22s %s\n' "variant" "allocs/iter" "role" "result"
  # Lines from bench-linux.sh: "<variant>: mallocs 1 iter=<a>, 100000 iter=<b> -> <verdict>; variant=... ok"
  awk '/ iter=.* -> / {
    v = $1; sub(":$", "", v)
    split($0, a, "1 iter="); split(a[2], b, ","); m1 = b[1] + 0
    split($0, c, "100000 iter="); split(c[2], d, " "); m2 = d[1] + 0
    per = (m2 - m1) / 99999
    role = "must not allocate"; res = "ok"
    if ($0 ~ /VALID baseline/)            { role = "must allocate" }
    else if ($0 ~ /INVALID/)              { role = "must allocate"; res = "FAIL: stopped allocating" }
    else if ($0 ~ /UNEXPECTED/)           { res = "FAIL: started allocating" }
    else if ($0 ~ /INFO: the optimizer/)  { role = "info only"; res = "allocation removed by the optimizer" }
    else if ($0 ~ /INFO: allocates/)      { role = "info only"; res = "allocates" }
    if ($0 !~ / ok$/)                     { res = res " (checksum wrong)" }
    printf "%-30s %-13.2f %-22s %s\n", v, per, role, res
  }' "$LOG/$safe.log"
  if [ $rc -eq 0 ] && grep -q '^VALIDITY PASS' "$LOG/$safe.log"; then
    echo "RESULT $img: PASS"
  else
    echo "RESULT $img: FAIL (exit $rc; last lines of the log follow)"; tail -5 "$LOG/$safe.log"; FAIL=1
  fi
  echo
done
rm -rf "$LOG"
[ $FAIL -eq 0 ] && echo "OPTIMIZER WATCH: PASS" || { echo "OPTIMIZER WATCH: FAIL"; exit 1; }
