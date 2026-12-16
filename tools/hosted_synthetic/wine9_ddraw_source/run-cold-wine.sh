#!/usr/bin/env bash
# Inside this same job's native i386 chroot only; generated smoke, no rendering.
set -euo pipefail
export LC_ALL=C
umask 077

root=/input/runtime
ver='9.0~repack-4build3'
win32=usr/lib/i386-linux-gnu/wine/i386-windows
host32=usr/lib/i386-linux-gnu/wine/i386-unix
mod="$win32/wined3d.dll"
receipt='SYNTH_WINE_NOBLE_COLD=LOADED marker=exact adjacent=rejected'
cd /
case "${1:-}" in
verify-package)
    [[ "$(dpkg --print-architecture):$(uname -m)" == i386:i686 && $# == 1 && "$EUID" == 0 ]]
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
preflight|run-generated)
    phase=arch
    work=
    cold_result=
    . "$root/cold-lifecycle.sh"
    cold_prefix_scope() {
        [[ -n "$work" ]] || return 1
        [[ "${WINEPREFIX:-}" == "$work/prefix" && -d "$work" && -O "$work" && ! -L "$work" ]] || return 2
        [[ ! -L "$WINEPREFIX" ]] || return 2
        [[ -e "$WINEPREFIX" ]] || return 1
        [[ -d "$WINEPREFIX" && -O "$WINEPREFIX" ]] || return 2
    }
    cold_server_wait() {
        # Ubuntu Noble Wine's server_tmpdir fallback frees a borrowed
        # secure_getenv("TMPDIR") pointer. Only Wine children unset it.
        timeout --kill-after=2s "${1}s" env -u TMPDIR /usr/lib/wine/wineserver32 -w
    }
    cold_server_stop() {
        timeout --kill-after=2s 6s env -u TMPDIR /usr/lib/wine/wineserver32 -k
    }
    cold_scratch_remove() {
        [[ "$work" == "$HOME"/cold-wine.* && -d "$work" && -O "$work" && ! -L "$work" ]] || return 1
        rm -rf -- "$work"
    }
    finish() {
        local code=$? final=0
        trap - EXIT
        cold_finalize "$code" || final=$?
        exit "$final"
    }
    trap finish EXIT
    [[ "$(dpkg --print-architecture):$(uname -m)" == i386:i686 ]]
    phase=identity
    [[ $# == 1 && "$EUID" == 1700 && "$HOME" == /home/builder && -O /home/builder ]]
    phase=devices
    [[ -c /dev/null && -c /dev/urandom ]]
    dd if=/dev/urandom of=/dev/null bs=1 count=1 status=none
    phase=tools
    for tool in xauth Xvfb xvfb-run mcookie xdpyinfo i686-w64-mingw32-gcc python3; do
        command -v "$tool" >/dev/null
    done
    phase=workspace
    work="$(mktemp -d -- "$HOME/cold-wine.XXXXXXXX")"
    export WINEPREFIX="$work/prefix" WINEARCH=win32 WINEDEBUG=-all WINEDLLOVERRIDES='mscoree,mshtml='
    export TMPDIR="$work" XDG_RUNTIME_DIR="$work"
    unset DISPLAY XAUTHORITY WAYLAND_DISPLAY
    rva=4096
    if [[ "$1" == run-generated ]]; then
        phase=manifest
        [[ -f "$root/critical.sha256" && ! -L "$root/critical.sha256" ]]
        sha256sum --check --strict --quiet "$root/critical.sha256"
        phase=marker
        rva="$(python3 -B "$root/cold_marker.py" "/$mod")"
        [[ "$rva" =~ ^[1-9][0-9]{0,7}$ ]]
    fi
    phase=pe_compile
    i686-w64-mingw32-gcc -std=c11 -Wall -Wextra -Werror -O2 \
        "-DEXPECTED_MARKER_RVA=$rva" -o "$work/cold-wine.exe" "$root/cold_wine_fixture.c"
    if [[ "$1" == preflight ]]; then
        phase=display_auth
        timeout --kill-after=5s 25s xvfb-run -a -e "$work/xvfb.log" -s '-screen 0 640x480x16 -nolisten tcp' \
            /bin/sh "$root/cold-display-child.sh" preflight "$work" > "$work/noise"
        phase=stream_separation
        [[ "$(cat "$work/receipt")" == COLD_PREFLIGHT_STREAM_OK ]]
        grep -Fxq generated_stderr_noise "$work/noise"
        cold_result=preflight
        exit 0
    fi
    phase=display_start
    if ! timeout --kill-after=5s 75s xvfb-run -a -e "$work/xvfb.log" -s '-screen 0 640x480x16 -nolisten tcp' \
        /bin/sh "$root/cold-display-child.sh" wine "$work" > "$work/noise"; then
        if [[ -f "$work/entered" ]]; then
            phase=wine_exec
            if [[ -f "$work/receipt" && "$(wc -c < "$work/receipt")" -le 120 ]]; then
                pe_result="$(cat "$work/receipt")"
                case "${pe_result%$'\r'}" in
                    COLD_PE_REFUSED:load) phase=pe_load;;
                    COLD_PE_REFUSED:path) phase=pe_path;;
                    COLD_PE_REFUSED:image) phase=pe_image;;
                    COLD_PE_REFUSED:bounds) phase=pe_bounds;;
                    COLD_PE_REFUSED:marker) phase=pe_marker;;
                    COLD_PE_REFUSED:adjacent) phase=pe_adjacent;;
                esac
            fi
        fi
        exit 1
    fi
    phase=receipt
    # PE console CRT can emit CRLF; require the exact single payload after
    # changing only line terminators. Do not read or publish the noise log.
    cmp -s "$work/receipt" <(printf '%s\n' "$receipt") ||
        cmp -s "$work/receipt" <(printf '%s\r\n' "$receipt")
    cold_result=marker_receipt
    ;;
*) exit 2;;
esac
