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
trap 'rm -f -- "$tmp"/{crt_bridge.obj,format_feasibility_win.obj,format_feasibility_win.exe,format_feasibility_win.lib,lot_full_grid_encoder_win.obj,full-grid.map}; rmdir -- "$tmp"' EXIT
for name in format_feasibility_win; do
    [[ ! -e "$work/$name.exe" ]] || { printf 'existing output: %s\n' "$name" >&2; exit 2; }
done
"$tool/bin/clang" --target=i686-pc-windows-msvc -c "$adapter/crt_bridge.s" -o "$tmp/crt_bridge.obj"
replacement=()
options=()
case "${ENTIS_ORACLE_FULL_LOT_GRID:-0}" in
    0) ;;
    1)
        "$tool/bin/clang" --target=i686-pc-windows-msvc -D__EGL_H__ -DGetClassName=GetClassNameA \
            -fms-extensions -fms-compatibility -fno-exceptions -fno-rtti -O2 \
            -Wno-microsoft-template -Wno-tautological-undefined-compare -c -I"$adapter" -I"$vendor/Include" \
            "$adapter/lot_full_grid_encoder_win.cc" -o "$tmp/lot_full_grid_encoder_win.obj"
        replacement=("$tmp/lot_full_grid_encoder_win.obj")
        options=(/force:multiple "/map:$tmp/full-grid.map")
        ;;
    *) printf 'invalid LOT encoder grid option\n' >&2; exit 2 ;;
esac
for name in format_feasibility_win; do
    "$tool/bin/clang" --target=i686-pc-windows-msvc -D__EGL_H__ -DGetClassName=GetClassNameA \
        -fms-extensions -fms-compatibility -fno-exceptions -fno-rtti -O2 \
        -Wno-microsoft-template -Wno-tautological-undefined-compare -c -I"$adapter" -I"$vendor/Include" \
        "$adapter/$name.cc" -o "$tmp/$name.obj"
    "$tool/bin/lld-link" /machine:x86 /subsystem:console /entry:mainCRTStartup /nodefaultlib /safeseh:no /opt:ref /noimplib \
       "/out:$tmp/$name.exe" "${options[@]}" "${replacement[@]}" "$tmp/$name.obj" "$tmp/crt_bridge.obj" "$vendor/Library/xerisa.lib" \
       "$vendor/Library/esl_new.lib" "$libs"/lib{kernel32,msvcrt,user32,gdi32,comdlg32,comctl32,winmm,advapi32}.a \
       "$tool/lib/clang/21/lib/windows/libclang_rt.builtins-i386.a"
done
if (( ${#replacement[@]} )); then
    grep -Eq 'CalcImageSizeInBlocks@ERISAEncoder.*lot_full_grid_encoder_win\.obj' "$tmp/full-grid.map"
fi
cp -- "$tmp/format_feasibility_win.exe" "$work/format_feasibility_win.exe"
sha256sum -- "$work/format_feasibility_win.exe"
