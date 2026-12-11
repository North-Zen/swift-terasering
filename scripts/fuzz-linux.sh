#!/bin/sh
# Runs inside a Linux swift container, repository mounted at /src (read-only is fine).
# Builds Fuzz/Fuzz.swift with libFuzzer and AddressSanitizer and runs it for a fixed time. Usage: fuzz-linux.sh [seconds]
# Pass/fail: libFuzzer exits 0 when no input made the target crash or fail the model comparison.
set -u
SECONDS_TO_RUN=${1:-60}
rm -rf /tmp/fuzz && mkdir -p /tmp/fuzz/corpus
swift --version 2>&1 | head -1
export ASAN_OPTIONS=allocator_may_return_null=1
# The library sources and the fuzz file are compiled together in one module. This exercises the same code as the
# package build, but without module boundaries.
swiftc -O -sanitize=fuzzer,address -parse-as-library -swift-version 6 -enable-experimental-feature Lifetimes -module-name TeraseringFuzz \
    /src/Sources/Terasering/*.swift /src/Fuzz/Fuzz.swift -o /tmp/fuzz/target > /tmp/fuzz/build.log 2>&1 \
    || { tail -30 /tmp/fuzz/build.log; echo "BUILD FAILED"; exit 2; }
BIN=/tmp/fuzz/target
cd /tmp/fuzz
"$BIN" -max_total_time="$SECONDS_TO_RUN" -max_len=512 corpus > /tmp/fuzz/run.log 2>&1
STATUS=$?
# libFuzzer picks a random seed; print it so that a failing run can be repeated with -seed=<n>.
grep -m1 "Seed:" /tmp/fuzz/run.log
tail -25 /tmp/fuzz/run.log
echo "fuzz exit: $STATUS"
exit $STATUS
