#!/bin/sh
# Checks the `terasering-check` command plugin from a client's point of view: a client package that depends on this
# repository and imports Terasering with `@preconcurrency` (three spellings) must fail with one error per such line,
# commented lines must not count, and the same client without those lines must pass. Works on macOS and Linux.
# Set PLUGIN_FLAGS=--disable-sandbox where the plugin sandbox itself cannot start (a nested sandbox).
# Usage: check-plugin.sh [repo-root]
ROOT=${1:-$(cd "$(dirname "$0")/.." && pwd)}
. "$(cd "$(dirname "$0")" && pwd)/use-swift-6.4.sh"
swift --version 2>&1 | head -1
WORK=$(mktemp -d)
FAILED=0
mkdir -p "$WORK/client/Sources/Client"
cat > "$WORK/client/Package.swift" <<PKG
// swift-tools-version: 6.4
import PackageDescription
let package = Package(
    name: "Client",
    platforms: [.macOS(.v15)],
    dependencies: [.package(name: "swift-terasering", path: "$ROOT")],
    targets: [.target(name: "Client", dependencies: [.product(name: "Terasering", package: "swift-terasering")])]
)
PKG
printf 'import Terasering\npublic func ok() {}\n' > "$WORK/client/Sources/Client/Good.swift"
cat > "$WORK/client/Sources/Client/Bad.swift" <<'SRC'
@preconcurrency import Terasering
// @preconcurrency import Terasering   (a comment: must not count)
@preconcurrency public import struct Terasering.Arena
  @preconcurrency   import Terasering
SRC
out=$(cd "$WORK/client" && swift package $PLUGIN_FLAGS terasering-check 2>&1); st=$?
n=$(printf '%s\n' "$out" | grep -c "Bad.swift:[0-9]*: error: .*@preconcurrency import Terasering")
if [ $st -ne 0 ] && [ "$n" -eq 3 ]; then echo "PASS  plugin refuses 3 @preconcurrency imports (comment ignored)"
else echo "FAIL  plugin with @preconcurrency imports: status $st, $n errors (want non-zero and 3)"; printf '%s\n' "$out" | tail -12; FAILED=1; fi
rm "$WORK/client/Sources/Client/Bad.swift"
out=$(cd "$WORK/client" && swift package $PLUGIN_FLAGS terasering-check 2>&1); st=$?
if [ $st -eq 0 ] && printf '%s' "$out" | grep -q "terasering-check: PASS"; then echo "PASS  plugin passes a clean client"
else echo "FAIL  plugin on a clean client: status $st"; printf '%s\n' "$out" | tail -12; FAILED=1; fi
rm -rf "$WORK"
[ $FAILED -eq 0 ] && echo "PLUGIN CHECK: PASS" || echo "PLUGIN CHECK: FAIL"
exit $FAILED
