#!/usr/bin/env bash
# Inside this same job's native i386 chroot only; generated smoke, no rendering.
set -euo pipefail
export LC_ALL=C
umask 077

[[ "$(dpkg --print-architecture):$(uname -m)" == i386:i686 ]]
root=/input/runtime
ver='9.0~repack-4build3'
win32=usr/lib/i386-linux-gnu/wine/i386-windows
host32=usr/lib/i386-linux-gnu/wine/i386-unix
mod="$win32/wined3d.dll"
receipt='SYNTH_WINE_NOBLE_COLD=LOADED marker=exact adjacent=rejected'
cd /
case "${1:-}" in
verify-package)
    [[ $# == 1 && "$EUID" == 0 ]]
    # Bind dpkg's installed full file manifests to these exact same-job files;
    # then independently verify critical packaged bytes with SHA-256.
    for name in libwine wine32; do
        deb="$root/${name}_${ver}_i386.deb"
        [[ "$(dpkg-deb -f "$deb" Package):$(dpkg-deb -f "$deb" Version):$(dpkg-deb -f "$deb" Architecture)" == "$name:$ver:i386" ]]
        archname="$name:i386"
        [[ "$(dpkg-query -W -f='${Version}:${Architecture}:${db:Status-Abbrev}' "$archname")" == "$ver:i386:ii " ]]
        info="$(dpkg-query --control-path "$archname" md5sums)"
        dpkg-deb -I "$deb" md5sums | cmp - "$info"
    done
    checked_files="$(dpkg --verify libwine:i386 wine32:i386)"
    [[ -z "$checked_files" ]]
    {
        for name in "$mod" "$win32/ntdll.dll" "$win32/ddraw.dll" "$host32/winex11.so" \
            usr/lib/wine/wine usr/lib/wine/wineserver32; do
            package=libwine
            [[ "$name" == usr/lib/wine/* ]] && package=wine32
            [[ -f "$name" && ! -L "$name" ]]
            expected="$(dpkg-deb --fsys-tarfile "$root/${package}_${ver}_i386.deb" |
                tar -xOf - "./$name" | sha256sum)"
            [[ "$expected" =~ ^([0-9a-f]{64})\ \ -$ ]]
            printf '%s  %s\n' "${BASH_REMATCH[1]}" "$name"
        done
    } > "$root/critical.sha256.tmp"
    sha256sum --check --strict --quiet "$root/critical.sha256.tmp"
    chmod 0444 "$root/critical.sha256.tmp"
    mv -T -- "$root/critical.sha256.tmp" "$root/critical.sha256"
    ;;
run-generated)
    [[ $# == 1 && "$EUID" == 1700 && "$HOME" == /home/builder ]]
    [[ -f "$root/critical.sha256" && ! -L "$root/critical.sha256" && -O /home/builder ]]
    sha256sum --check --strict --quiet "$root/critical.sha256"
    rva="$(python3 -B "$root/cold_marker.py" "/$mod")"
    [[ "$rva" =~ ^[1-9][0-9]{0,7}$ ]]
    work="$(mktemp -d -- "$HOME/cold-wine.XXXXXXXX")"
    export WINEPREFIX="$work/prefix" WINEARCH=win32 WINEDEBUG=-all WINEDLLOVERRIDES='mscoree,mshtml='
    export TMPDIR="$work" XDG_RUNTIME_DIR="$work"
    unset DISPLAY XAUTHORITY WAYLAND_DISPLAY
    finish() {
        local code=$?
        trap - EXIT
        if [[ -d "$WINEPREFIX" ]] && ! timeout 10s /usr/lib/wine/wineserver32 -w; then
            timeout 6s /usr/lib/wine/wineserver32 -k || true
            timeout 6s /usr/lib/wine/wineserver32 -w || exit 1
            code=1  # exceptional teardown is not an accepted smoke
        fi
        rm -rf -- "$work"
        if ((code != 0)); then exit "$code"; fi
    }
    trap finish EXIT
    i686-w64-mingw32-gcc -std=c11 -Wall -Wextra -Werror -O2 \
        "-DEXPECTED_MARKER_RVA=$rva" -o "$work/cold-wine.exe" "$root/cold_wine_fixture.c"
    timeout --kill-after=5s 75s xvfb-run -a -s '-screen 0 640x480x16 -nolisten tcp' \
        /usr/lib/wine/wine "$work/cold-wine.exe" > "$work/receipt"
    [[ "$(cat "$work/receipt")" == "$receipt" ]]
    finish
    echo "$receipt"
    ;;
*) exit 2;;
esac
