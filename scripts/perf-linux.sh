#!/bin/sh
# Runs inside a Linux container that has both Swift 6.4 or newer and perf, repository mounted at /src. The measurements in
# docs/RESULTS.md used a local image of that kind; the perf path below is the one in that image, adjust it for yours.
# The container needs --privileged for perf to open the cpu-clock event.
# Samples the HotLoop harness with the cpu-clock software event and prints the share per symbol.
set -eu
cd /src/Harness
swift --version 2>&1 | head -1
swift build -c release --scratch-path /tmp/build 2>&1 | tail -1
cd /tmp
/usr/lib/linux-tools-6.8.0-155/perf record -e cpu-clock -F 499 -o /tmp/perf.data /tmp/build/release/HotLoop 300000000 2>&1 | tail -3
/usr/lib/linux-tools-6.8.0-155/perf report -i /tmp/perf.data --stdio --no-children --sort symbol 2>/dev/null | grep -v '^#' | grep -v '^$' | head -15
