#!/bin/sh
set -eu
cd "$(dirname "$0")"
mkdir -p build
cc=${CC:-i686-w64-mingw32-gcc}
case "$("$cc" -dumpmachine)" in
    i686-w64-mingw32*) ;;
    *) echo 'Requires i686-w64-mingw32 GCC' >&2; exit 1;;
esac
set -- -std=c11 -D_WIN32_WINNT=0x0601 -Os -Wall -Wextra -Werror -Wl,--no-insert-timestamp -static-libgcc -s
"$cc" "$@" -shared -DBUILD_SR_PROBE sr_probe.c -o build/sr_probe.dll -Wl,--out-implib,build/libsr_probe.a -lgdi32 -luser32 -lbcrypt
"$cc" "$@" sr_observer.c -o build/sr_observer.exe -Lbuild -lsr_probe
