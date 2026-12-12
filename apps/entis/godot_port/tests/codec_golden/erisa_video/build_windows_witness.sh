#!/usr/bin/env bash
set -euo pipefail
if (( $# != 4 )); then
    printf 'usage: %s ERISA107E_LZH EXTRACTED_ERISALIB LLVM_MINGW OUTPUT_DIRECTORY\n' "$0" >&2
    exit 2
fi
source_lzh="$(realpath -e "$1")"
vendor="$(realpath -e "$2")"
tool="$(realpath -e "$3")"
work="$(realpath -e "$4")"
adapter="$(cd -- "$(dirname -- "$0")" && pwd -P)"
libs="$tool/i686-w64-mingw32/lib"
check_pin() { printf '%s  %s\n' "$1" "$2" | sha256sum -c; }
check_pin c923f6fb8661d005a76336a997c43598dd09b77155db6eebfc2aa8cb408cb6ad "$source_lzh"
check_pin dfa4ba732e2c9a633fba30cd9c5d6821f842ac9134fd2cd823eb00926b90beec "$vendor/Library/xerisa.lib"
check_pin 632a67898d5730cafcabfcbbf227edc5328c0582f89a5bda4f6aa8ce5e524bbb "$vendor/Library/esl_new.lib"
tmp="$(mktemp -d -p "$work" erisa-win-build.XXXXXXXX)"
trap 'rm -f -- "$tmp"/{crt_bridge.obj,image_win.obj,animation_stream_win.obj,image_win.exe,animation_stream_win.exe,image_win.lib,animation_stream_win.lib}; rmdir -- "$tmp"' EXIT
for name in image_win animation_stream_win; do
    [[ ! -e "$work/$name.exe" ]] || { printf 'existing output: %s\n' "$name" >&2; exit 2; }
done
"$tool/bin/clang" --target=i686-pc-windows-msvc -c "$adapter/crt_bridge.s" -o "$tmp/crt_bridge.obj"
motion_guard=()
case "${ENTIS_ORACLE_ZERO_MOTION_GUARD:-0}" in
    0) ;;
    1) motion_guard=(-DENTIS_ORACLE_ZERO_MOTION_GUARD) ;;
    *) printf 'invalid motion guard option\n' >&2; exit 2 ;;
esac
for name in image_win animation_stream_win; do
    "$tool/bin/clang" --target=i686-pc-windows-msvc -D__EGL_H__ -DGetClassName=GetClassNameA \
        -fms-extensions -fms-compatibility -fno-exceptions -fno-rtti -O2 \
        -Wno-microsoft-template -Wno-tautological-undefined-compare "${motion_guard[@]}" -c -I"$adapter" -I"$vendor/Include" \
        "$adapter/$name.cc" -o "$tmp/$name.obj"
    "$tool/bin/lld-link" /machine:x86 /subsystem:console /entry:mainCRTStartup /nodefaultlib /safeseh:no /opt:ref /noimplib \
       "/out:$tmp/$name.exe" "$tmp/$name.obj" "$tmp/crt_bridge.obj" "$vendor/Library/xerisa.lib" \
       "$vendor/Library/esl_new.lib" "$libs"/lib{kernel32,msvcrt,user32,gdi32,comdlg32,comctl32,winmm,advapi32}.a \
       "$tool/lib/clang/21/lib/windows/libclang_rt.builtins-i386.a"
done
cp -- "$tmp/image_win.exe" "$work/image_win.exe"
cp -- "$tmp/animation_stream_win.exe" "$work/animation_stream_win.exe"
sha256sum -- "$work"/{image_win.exe,animation_stream_win.exe}
