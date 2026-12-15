#!/bin/sh
# Compile the no-assets test only. Never target an original game directory.
set -eu
cd "$(dirname "$0")"
cc=$(printenv CC || echo i686-w64-mingw32-gcc)
test ! -L build && test ! -L build/fixture
mkdir -p build/fixture
test ! -e build/fixture/SR.exe || { echo 'Use a clean synthetic fixture directory.' >&2; exit 1; }
"$cc" -std=c11 -Os -Wall -Wextra -Werror -Wl,--no-insert-timestamp -static-libgcc -s \
      fixture.c -o build/fixture/SR.exe -lgdi32 -luser32
