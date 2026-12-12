#!/bin/sh
# Checks what the compiler must accept and must refuse (safe mode of Arena, thread rules of Arena and Pool).
# Each file in scripts/compile-checks/ is built as a separate consumer package that depends on this repository,
# in release mode (an optimizer crash on Swift 6.2.4 for Linux only showed in optimized builds).
# The first line says what to expect:  "// expect: compile"  or  "// expect-error: <text in the compiler output>".
# An "expect-error" check passes only if the build fails AND an error with that text is reported on a line of the
# snippet that contains the word "rejected", so a snippet that fails for another reason (a typo) does not pass.
# An "expect: compile" snippet whose second line is "// run-output: <text>" is also run, must exit with status 0,
# and its output must contain the text. One whose second line is "// run-traps: <text>" is run, must stop with a trap
# (status 132 or 133: SIGILL on x86_64, SIGTRAP on arm64, which is what a failed precondition raises), and must not
# print the text. Each run is limited to 60 seconds where `timeout` exists (used by the trap-* snippets: cases the compiler cannot see, where the run-time check must stop the
# program before a span reads another allocation's bytes). Works on macOS and Linux.
# A line "// build-flags: <flags>" among the first four lines is passed to `swift build` (for example
# "-Xswiftc -Ounchecked", which then applies to every module, the library included).
# A line "// swift-language-mode: 5" among the first four lines builds the snippet in that language mode (default 6).
# Usage: check-safety-compile.sh [repo-root]
ROOT=${1:-$(cd "$(dirname "$0")/.." && pwd)}
WORK=$(mktemp -d)
FAILED=0
ESC=$(printf '\033')
# Runs a built snippet, with a time limit where the system has `timeout` (Linux; macOS has none by default).
runsnippet() { if command -v timeout >/dev/null 2>&1; then timeout 60 "$1"; else "$1"; fi; }
. "$(cd "$(dirname "$0")" && pwd)/use-swift-6.4.sh"
swift --version 2>&1 | head -1
for f in "$ROOT"/scripts/compile-checks/*.swift; do
  name=$(basename "$f" .swift)
  want=$(head -1 "$f")
  d="$WORK/$name"
  mkdir -p "$d/Sources/Snippet"
  cp "$f" "$d/Sources/Snippet/main.swift"
  # A snippet whose second line is "// strict-memory-safety" is built the way a user of strict memory safety builds,
  # with warnings as errors, so that an unacknowledged unsafe call fails the build.
  SETTINGS=""
  if sed -n 2p "$f" | grep -q '^// strict-memory-safety'; then SETTINGS=', swiftSettings: [.strictMemorySafety(), .treatAllWarnings(as: .error)]'; fi
  FLAGS=$(sed -n 1,4p "$f" | sed -n 's|^// build-flags: ||p')
  MODE=$(sed -n 1,4p "$f" | sed -n 's|^// swift-language-mode: ||p'); MODE=${MODE:-6}
  cat > "$d/Package.swift" <<PKG
// swift-tools-version: 6.4
import PackageDescription
let package = Package(
    name: "Snippet",
    platforms: [.macOS(.v15)],
    dependencies: [.package(name: "swift-terasering", path: "$ROOT")],
    targets: [.executableTarget(name: "Snippet", dependencies: [.product(name: "Terasering", package: "swift-terasering")], path: "Sources/Snippet"$SETTINGS)],
    swiftLanguageModes: [.v$MODE]
)
PKG
  (cd "$d" && swift build -c release $FLAGS --scratch-path "$WORK/build-$name" > "$d/raw.log" 2>&1); status=$?
  # Swift 6.4 colors its diagnostics; remove the color codes so that the patterns below see plain text.
  sed "s/$ESC\[[0-9;]*m//g" "$d/raw.log" > "$d/out.log"
  case "$want" in
    "// expect: compile")
      if [ $status -ne 0 ]; then echo "FAIL  $name (should compile)"; tail -15 "$d/out.log"; FAILED=1; continue; fi
      # A second line "// run-output: <text>" means: run the program, and its output must contain the text.
      run=$(sed -n 2p "$f" | sed -n 's|^// run-output: ||p')
      bad=$(sed -n 2p "$f" | sed -n 's|^// run-traps: ||p')
      if [ -n "$bad" ]; then
        out=$(runsnippet "$WORK/build-$name/release/Snippet" 2>&1); rs=$?
        if { [ $rs -eq 132 ] || [ $rs -eq 133 ]; } && ! printf '%s' "$out" | grep -qF -- "$bad"; then echo "PASS  $name (compiles; run trapped with status $rs)"
        else echo "FAIL  $name (run should trap before printing: $bad; status $rs; got: $out)"; FAILED=1; fi
      elif [ -n "$run" ]; then
        out=$(runsnippet "$WORK/build-$name/release/Snippet" 2>&1); rs=$?
        if [ $rs -eq 0 ] && printf '%s' "$out" | grep -qF -- "$run"; then echo "PASS  $name (compiles; run printed: $run)"
        else echo "FAIL  $name (run output did not contain: $run; got: $out)"; FAILED=1; fi
      else echo "PASS  $name (compiles)"; fi ;;
    "// expect-error: "*)
      text=${want#"// expect-error: "}
      # The error must be reported on a line of the snippet that says "rejected", with the expected text in the
      # error message itself (fixed string, not a pattern), so an unrelated error elsewhere does not count.
      lines=$(grep -n 'rejected' "$f" | cut -d: -f1)
      hit=0
      for n in $lines; do
        if grep "main.swift:$n:[0-9]*: error: " "$d/out.log" | grep -qF -- "$text"; then hit=1; fi
      done
      if [ -z "$lines" ]; then echo "FAIL  $name (no line says 'rejected')"; FAILED=1; continue; fi
      if [ $status -ne 0 ] && [ $hit -eq 1 ]; then echo "PASS  $name (refused: $text)"
      else echo "FAIL  $name (expected a build error containing: $text, build status $status)"; tail -15 "$d/out.log"; FAILED=1; fi ;;
    *) echo "FAIL  $name (first line must be an expectation)"; FAILED=1 ;;
  esac
done
rm -rf "$WORK"
[ $FAILED -eq 0 ] && echo "COMPILE CHECKS: PASS" || echo "COMPILE CHECKS: FAIL"
exit $FAILED
