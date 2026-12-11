#!/bin/sh
# Runs inside a Linux swift:6.2 container, repository mounted at /src.
# Runs the whole test suite under AddressSanitizer.
#  - allocator_may_return_null=1: the tests ask for absurd sizes on purpose, to check `outOfMemory`. By default the
#    sanitizer aborts on such a request instead of letting the allocator return null.
#  - Leak detection is reported but not fatal here: the toolchain's own XCTest runner leaks a few hundred bytes at
#    exit, and no leak stack contains Terasering code (checked below).
set -u
cd /src
swift --version 2>&1 | head -1
export ASAN_OPTIONS=allocator_may_return_null=1
swift test --sanitize=address --scratch-path /tmp/b-asan > /tmp/asan.log 2>&1
echo "exit with leak detection on: $?"
grep -E 'Test run with|✘' /tmp/asan.log | head -3
echo "leak stack frames from Terasering code:"
grep -E '^\s+#[0-9]+ ' /tmp/asan.log | grep -E 's10Terasering' || echo "(none)"
ASAN_OPTIONS=allocator_may_return_null=1:detect_leaks=0 swift test --sanitize=address --scratch-path /tmp/b-asan 2>&1 | grep -E 'Test run with|✘|ERROR'
