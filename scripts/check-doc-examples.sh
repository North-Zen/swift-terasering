#!/bin/sh
# Builds and runs the code examples of README.md and docs/USAGE.md, so that the documentation cannot drift from the API.
# A ```swift block preceded by the line "<!-- compile -->" is built as the main.swift of a separate package that
# depends on this repository (release build), and then run: it must exit with status 0.
# A block preceded by "<!-- compile: manifest -->" is a Package.swift fragment: its `from:` version must be the latest
# tag, or the newest release heading of CHANGELOG.md while that release is not tagged yet. Works on macOS and Linux. Usage: check-doc-examples.sh [repo-root]
ROOT=${1:-$(cd "$(dirname "$0")/.." && pwd)}
WORK=$(mktemp -d)
FAILED=0
COUNT=0
ESC=$(printf '\033')
. "$(cd "$(dirname "$0")" && pwd)/use-swift-6.4.sh"
swift --version 2>&1 | head -1
for doc in README.md docs/USAGE.md; do
  # Split the marked blocks into numbered files: WORK/<doc>-<n>.<kind>
  awk -v out="$WORK/$(echo "$doc" | tr '/.' '__')" '
    /^<!-- compile -->$/ { kind = "swift"; armed = 1; next }
    /^<!-- compile: manifest -->$/ { kind = "manifest"; armed = 1; next }
    armed && /^```swift$/ { n++; file = out "-" n "." kind; inblock = 1; armed = 0; next }
    inblock && /^```$/ { inblock = 0; close(file); next }
    inblock { print > file; next }
    { armed = 0 }
  ' "$ROOT/$doc"
done
TAG=$(git -C "$ROOT" describe --tags --abbrev=0 2>/dev/null)
# The version being released: the newest "## x.y.z (date)" heading of CHANGELOG.md. On the release branch, before the
# tag exists, the README may already name it.
NEXT=$(sed -n 's/^## \([0-9][0-9.]*\) (.*/\1/p' "$ROOT/CHANGELOG.md" | head -1)
for f in "$WORK"/*.manifest; do
  [ -e "$f" ] || continue
  COUNT=$((COUNT + 1))
  name=$(basename "$f")
  got=$(sed -n 's/.*from: "\([^"]*\)".*/\1/p' "$f")
  if [ -n "$TAG" ] && [ "$got" = "$TAG" ]; then echo "PASS  $name (from: \"$got\" is the latest tag)"
  elif [ -n "$NEXT" ] && [ "$got" = "$NEXT" ] && ! git -C "$ROOT" rev-parse -q --verify "refs/tags/$NEXT" >/dev/null; then
    echo "PASS  $name (from: \"$got\" is the release being prepared in CHANGELOG.md, not tagged yet)"
  else echo "FAIL  $name (from: \"$got\", latest tag \"$TAG\", CHANGELOG release \"$NEXT\")"; FAILED=1; fi
done
for f in "$WORK"/*.swift; do
  [ -e "$f" ] || continue
  COUNT=$((COUNT + 1))
  name=$(basename "$f" .swift)
  d="$WORK/pkg-$name"
  mkdir -p "$d/Sources/Example"
  cp "$f" "$d/Sources/Example/main.swift"
  cat > "$d/Package.swift" <<PKG
// swift-tools-version: 6.4
import PackageDescription
let package = Package(
    name: "Example",
    platforms: [.macOS(.v15)],
    dependencies: [.package(name: "swift-terasering", path: "$ROOT")],
    targets: [.executableTarget(name: "Example", dependencies: [.product(name: "Terasering", package: "swift-terasering")], path: "Sources/Example")],
    swiftLanguageModes: [.v6]
)
PKG
  if ! (cd "$d" && swift build -c release --scratch-path "$WORK/build-$name" > "$d/build.log" 2>&1); then
    echo "FAIL  $name (does not build)"; sed "s/$ESC\[[0-9;]*m//g" "$d/build.log" | grep -E "error:" | head -5; FAILED=1; continue
  fi
  if out=$("$WORK/build-$name/release/Example" 2>&1); then echo "PASS  $name (builds and runs)"
  else echo "FAIL  $name (run failed: $out)"; FAILED=1; fi
done
rm -rf "$WORK"
if [ $COUNT -eq 0 ]; then echo "FAIL  no marked examples found"; FAILED=1; fi
[ $FAILED -eq 0 ] && echo "DOC EXAMPLES: PASS ($COUNT)" || echo "DOC EXAMPLES: FAIL"
exit $FAILED
