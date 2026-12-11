#!/bin/sh
# Checks what the compiler must accept and must refuse (safe mode of Arena, thread rules of Arena and Pool).
# Each file in scripts/compile-checks/ is built as a separate consumer package that depends on this repository,
# in release mode (an optimizer crash on Swift 6.2.4 for Linux only showed in optimized builds).
# The first line says what to expect:  "// expect: compile"  or  "// expect-error: <text in the compiler output>".
# An "expect-error" check passes only if the build fails AND the output contains the text, so a snippet that fails
# for another reason (a typo) does not pass. Works on macOS and Linux. Usage: check-safety-compile.sh [repo-root]
ROOT=${1:-$(cd "$(dirname "$0")/.." && pwd)}
WORK=$(mktemp -d)
FAILED=0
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
  cat > "$d/Package.swift" <<PKG
// swift-tools-version: 6.2
import PackageDescription
let package = Package(
    name: "Snippet",
    platforms: [.macOS(.v15)],
    dependencies: [.package(name: "swift-terasering", path: "$ROOT")],
    targets: [.executableTarget(name: "Snippet", dependencies: [.product(name: "Terasering", package: "swift-terasering")], path: "Sources/Snippet"$SETTINGS)],
    swiftLanguageModes: [.v6]
)
PKG
  (cd "$d" && swift build -c release --scratch-path "$WORK/build-$name" > "$d/out.log" 2>&1); status=$?
  case "$want" in
    "// expect: compile")
      if [ $status -eq 0 ]; then echo "PASS  $name (compiles)"; else echo "FAIL  $name (should compile)"; tail -15 "$d/out.log"; FAILED=1; fi ;;
    "// expect-error: "*)
      text=${want#"// expect-error: "}
      if [ $status -ne 0 ] && grep -q "$text" "$d/out.log"; then echo "PASS  $name (refused: $text)"
      else echo "FAIL  $name (expected a build error containing: $text, build status $status)"; tail -15 "$d/out.log"; FAILED=1; fi ;;
    *) echo "FAIL  $name (first line must be an expectation)"; FAILED=1 ;;
  esac
done
rm -rf "$WORK"
[ $FAILED -eq 0 ] && echo "COMPILE CHECKS: PASS" || echo "COMPILE CHECKS: FAIL"
exit $FAILED
