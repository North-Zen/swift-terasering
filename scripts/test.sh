#!/bin/sh
# Runs the tests. On a Mac with only the Command Line Tools, the Testing framework is not on the
# default search path, so it is added here. With a full Xcode or on Linux, `swift test` alone works.
F=/Library/Developer/CommandLineTools/Library/Developer/Frameworks
if [ "$(uname)" = "Darwin" ] && [ -d "$F" ]; then
  exec swift test -Xswiftc -F$F -Xlinker -F$F -Xlinker -rpath -Xlinker $F "$@"
fi
exec swift test "$@"
