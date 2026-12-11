#!/bin/sh
# Runs inside the arcgc-prof container (Swift 6.2.4 and perf), repository mounted at /src.
# Samples the HotLoop harness with the cpu-clock software event and prints the share per symbol.
set -eu
cd /src
swift --version 2>&1 | head -1
swift build -c release --product HotLoop --scratch-path /tmp/build 2>&1 | tail -1
cd /tmp
/usr/lib/linux-tools-6.8.0-155/perf record -e cpu-clock -F 499 -o /tmp/perf.data /tmp/build/release/HotLoop 300000000 2>&1 | tail -3
/usr/lib/linux-tools-6.8.0-155/perf report -i /tmp/perf.data --stdio --no-children --sort symbol 2>/dev/null | grep -v '^#' | grep -v '^$' | head -15
