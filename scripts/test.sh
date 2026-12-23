#!/bin/zsh
# Runs the unit tests with Command Line Tools only (no Xcode): points Swift at the bundled Testing framework.
set -e
cd "${0:A:h}/.."
D=/Library/Developer/CommandLineTools/Library/Developer
if [[ $(xcode-select -p) == */CommandLineTools ]]; then
  exec swift test --build-system native -Xswiftc -F -Xswiftc $D/Frameworks \
    -Xlinker -F -Xlinker $D/Frameworks -Xlinker -rpath -Xlinker $D/Frameworks -Xlinker -rpath -Xlinker $D/usr/lib "$@"
fi
exec swift test "$@"
