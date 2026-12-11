#!/bin/sh
# Runs inside a Linux swift container, repository mounted at /src.
# Runs the whole test suite under AddressSanitizer, with leak detection on and fatal.
#  - allocator_may_return_null=1: the tests ask for absurd sizes on purpose, to check `outOfMemory`. By default the
#    sanitizer aborts on such a request instead of letting the allocator return null.
#  - tools/lsan/suppressions.txt names only the toolchain's XCTest runner, which leaks a few hundred bytes at exit.
#    A leak anywhere else fails the run.
#  - llvm-symbolizer must exist: without it the suppression (which matches by library name in the stack) and the
#    reports are unreliable, so the script stops instead of passing.
set -u
cd /src
swift --version 2>&1 | head -1
command -v llvm-symbolizer > /dev/null || { echo "FAIL: llvm-symbolizer not found"; exit 2; }
export ASAN_OPTIONS=allocator_may_return_null=1:detect_leaks=1
export LSAN_OPTIONS=suppressions=/src/tools/lsan/suppressions.txt:print_suppressions=1
swift test --sanitize=address --scratch-path /tmp/b-asan > /tmp/asan.log 2>&1
STATUS=$?
grep -E 'Test run with|✘|ERROR: (Address|Leak)Sanitizer|SUMMARY' /tmp/asan.log | head -10
grep -A3 'Suppressions used' /tmp/asan.log | head -5
echo "exit: $STATUS"
exit $STATUS
