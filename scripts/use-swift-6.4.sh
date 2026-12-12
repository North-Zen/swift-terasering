# Sourced by the other scripts: makes `swift` a Swift 6.4 or newer, the minimum since 0.5.0.
# If the `swift` on PATH is older, the newest swift.org toolchain named swift-6.4* or later in
# ~/Library/Developer/Toolchains or /Library/Developer/Toolchains (macOS) is put first on PATH.
# Set TERASERING_SWIFT_BIN to a toolchain's usr/bin to choose one yourself. Fails if none is found.
swift_minor() { swift --version 2>/dev/null | sed -n 's/.*Swift version \([0-9]*\)\.\([0-9]*\).*/\1 \2/p' | head -1; }
swift_ok() { set -- $(swift_minor); [ -n "$1" ] && { [ "$1" -gt 6 ] || { [ "$1" -eq 6 ] && [ "$2" -ge 4 ]; }; }; }
if [ -n "$TERASERING_SWIFT_BIN" ]; then PATH="$TERASERING_SWIFT_BIN:$PATH"; export PATH; fi
if ! swift_ok; then
  # find, not a glob: a glob that matches nothing is an error in zsh, which some users source this from.
  for t in $(find "$HOME/Library/Developer/Toolchains" /Library/Developer/Toolchains -maxdepth 1 -name 'swift-*.xctoolchain' 2>/dev/null | sort -V -r); do
    if [ -x "$t/usr/bin/swift" ]; then
      PATH="$t/usr/bin:$PATH"; export PATH
      if swift_ok; then break; fi
    fi
  done
fi
if ! swift_ok; then
  echo "Swift 6.4 or newer is required; found: $(swift --version 2>&1 | head -1)" >&2
  echo "Install it from swift.org, or set TERASERING_SWIFT_BIN to a toolchain's usr/bin." >&2
  exit 1
fi
