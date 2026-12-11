#!/bin/sh
# Runs inside a swift:6.2 container, repository mounted at /src. Wall time of the HotLoop harness, 3 runs.
# Indicative only: shared VM, no CPU pinning.
set -eu
cd /src
swift --version 2>&1 | head -1
swift build -c release --product HotLoop --scratch-path /tmp/build 2>&1 | tail -1
for r in 1 2 3; do
  s=$(date +%s.%N)
  /tmp/build/release/HotLoop 300000000 > /dev/null
  e=$(date +%s.%N)
  echo "run $r: $(awk "BEGIN{print $e - $s}") s for 300000000 iterations"
done
