#!/bin/sh
# Runs inside a swift:6.4.3 container, repository mounted at /src. Wall time of the HotLoop harness, 3 runs.
# Indicative only: shared VM, no CPU pinning.
set -eu
cd /src/Harness
swift --version 2>&1 | head -1
swift build -c release --scratch-path /tmp/build 2>&1 | tail -1
# Alternating, so that a change in machine state affects both modes the same way.
for r in 1 2 3 4 5; do
  for mode in unsafe safe; do
    s=$(date +%s.%N)
    /tmp/build/release/HotLoop 300000000 $mode > /dev/null
    e=$(date +%s.%N)
    echo "$mode run $r: $(awk "BEGIN{print $e - $s}") s for 300000000 iterations"
  done
done
