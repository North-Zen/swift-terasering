#!/bin/sh
# Runs the tests with Swift 6.4 or newer (scripts/use-swift-6.4.sh picks a swift.org toolchain on a Mac whose
# default Swift is older). With the Command Line Tools' own Swift, the Testing framework is not on the default search
# path, so it is added here; a swift.org toolchain and Linux need nothing extra.
. "$(dirname "$0")/use-swift-6.4.sh"
F=/Library/Developer/CommandLineTools/Library/Developer/Frameworks
case "$(command -v swift)" in
  /usr/bin/swift|/Library/Developer/CommandLineTools/*)
    if [ "$(uname)" = "Darwin" ] && [ -d "$F" ]; then
      exec swift test -Xswiftc -F$F -Xlinker -F$F -Xlinker -rpath -Xlinker $F "$@"
    fi ;;
esac
exec swift test "$@"
