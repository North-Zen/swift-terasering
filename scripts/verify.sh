#!/bin/sh
# One command that says whether a change is good to push.
#
#   ./scripts/verify.sh            local checks: repository rules, hook tests, build and all tests, doc examples,
#                                  the Embedded Swift check (scripts/check-embedded.sh)
#   ./scripts/verify.sh --linux    the same, plus the Linux checks (AddressSanitizer, the zero reference counting
#                                  check, the compile checks, a 60 second fuzz run) in a swift:6.4.3 container with podman. Needs a running podman machine.
#
# Exit 0 means every step that ran passed. Steps that were not run are listed at the end, so a pass never hides a
# skipped check. The CI workflow runs the Linux checks on every push in any case (x86_64 and aarch64, Swift 6.4.3).
cd "$(dirname "$0")/.." || exit 1
LINUX=0; [ "${1:-}" = "--linux" ] && LINUX=1
fail=0; skipped=""

step() { printf '\n== %s\n' "$1"; }
ok()   { printf 'PASS  %s\n' "$1"; }
bad()  { printf 'FAIL  %s\n' "$1"; fail=1; }

step "Repository rules: no em dash or en dash in tracked text files"
EM=$(printf '\342\200\224'); EN=$(printf '\342\200\223')
if LC_ALL=C git grep -nI -e "$EM" -e "$EN" -- . ':!vectors' ':!*.png' | head -5 | grep .; then bad "dashes found (lines above)"; else ok "no dashes"; fi

step "Hook tests"
./scripts/test-hooks.sh >/tmp/verify-hooks.log 2>&1 && ok "hook tests" || { tail -5 /tmp/verify-hooks.log; bad "hook tests"; }

step "Build and tests (this machine)"
./scripts/test.sh >/tmp/verify-tests.log 2>&1; rc=$?
grep -E 'Test run with|error:|✘' /tmp/verify-tests.log | head -5
[ $rc -eq 0 ] && ok "swift tests" || bad "swift tests (see /tmp/verify-tests.log)"

step "Command plugin terasering-check (this machine)"
sh ./scripts/check-plugin.sh >/tmp/verify-plugin.log 2>&1 && ok "plugin check" || { tail -8 /tmp/verify-plugin.log; bad "plugin check"; }

step "Code examples in README.md and docs/USAGE.md (this machine)"
sh ./scripts/check-doc-examples.sh >/tmp/verify-doc-examples.log 2>&1 && ok "doc examples" || { grep -E "FAIL|error:" /tmp/verify-doc-examples.log | head -8; bad "doc examples"; }

step "Embedded Swift: bare metal compile, run on this Mac and on wasm32 (this machine)"
sh ./scripts/check-embedded.sh >/tmp/verify-embedded.log 2>&1; rc=$?
grep -E '^(SKIP|FAIL)' /tmp/verify-embedded.log | head -8
if [ $rc -ne 0 ]; then bad "embedded check (see /tmp/verify-embedded.log)"
elif grep -q '^SKIP' /tmp/verify-embedded.log; then
  ok "embedded check (with skipped steps, listed above)"; skipped="${skipped:+$skipped }Embedded steps marked SKIP above."
else ok "embedded check"; fi

if [ $LINUX -eq 1 ]; then
  if ! command -v podman >/dev/null 2>&1 || ! podman info >/dev/null 2>&1; then
    bad "podman is not available or the machine is not running (start it with: podman machine start)"
  else
    for s in asan-linux check-zero-arc check-safety-compile check-plugin fuzz-linux; do
      step "Linux: $s (swift:6.4.3 container)"
      podman run --rm -v "$PWD":/src:ro docker.io/library/swift:6.4.3 sh /src/scripts/$s.sh >/tmp/verify-$s.log 2>&1 \
        && ok "$s" || { tail -8 /tmp/verify-$s.log; bad "$s"; }
    done
  fi
else
  skipped="${skipped:+$skipped }Linux checks (AddressSanitizer, zero reference counting, compile checks, 60 second fuzz run). Run with --linux, or rely on CI."
fi

printf '\n'
[ -n "$skipped" ] && printf 'NOT RUN: %s\n' "$skipped"
if [ $fail -eq 0 ]; then echo "VERIFY: PASS"; else echo "VERIFY: FAIL"; exit 1; fi
