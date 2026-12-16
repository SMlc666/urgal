#!/usr/bin/env bash
# Root-only same-job custody. Does not install dependencies, execute Wine or dispatch.
set -euo pipefail
export LC_ALL=C
umask 077
[[ "$EUID" == 0 && $# == 0 && "$(dpkg --print-architecture):$(uname -m)" == amd64:x86_64 ]]
. /etc/os-release
[[ "$ID:$VERSION_CODENAME" == ubuntu:noble ]]
base=/run/urgal-ddraw-visual
ver=9.0~repack-4build3
[[ -d "$base" && ! -L "$base" && -O "$base" && "$(stat -c '%a' "$base")" == 755 ]]
[[ ! -e "$base/critical.sha256" && ! -L "$base/critical.sha256" ]]
manifest="$(mktemp "$base/.critical.XXXXXXXX")"
trap 'rm -f -- "$manifest"' EXIT
cd /
for name in libwine wine32; do
    deb="$base/${name}_${ver}_i386.deb"
    [[ -f "$deb" && ! -L "$deb" && -O "$deb" && "$(stat -c '%a' "$deb")" == 644 ]]
    [[ "$(dpkg-deb -f "$deb" Package):$(dpkg-deb -f "$deb" Version):$(dpkg-deb -f "$deb" Architecture)" == "$name:$ver:i386" ]]
    archname="$name:i386"
    [[ "$(dpkg-query -W -f='${Version}:${Architecture}:${db:Status-Abbrev}' "$archname")" == "$ver:i386:ii " ]]
    dpkg-deb -I "$deb" md5sums | cmp - "$(dpkg-query --control-path "$archname" md5sums)"
done
checked_files="$(dpkg --verify libwine:i386 wine32:i386)"
[[ -z "$checked_files" ]]
win=usr/lib/i386-linux-gnu/wine/i386-windows
unix=usr/lib/i386-linux-gnu/wine/i386-unix
for file in "$win/wined3d.dll" "$win/ddraw.dll" "$win/ntdll.dll" "$win/wineboot.exe"     "$unix/winex11.so" usr/lib/wine/wine usr/lib/wine/wineserver32; do
    package=libwine
    [[ "$file" == usr/lib/wine/* ]] && package=wine32
    [[ -f "$file" && ! -L "$file" ]]
    expected="$(dpkg-deb --fsys-tarfile "$base/${package}_${ver}_i386.deb" | tar -xOf - "./$file" | sha256sum)"
    [[ "$expected" =~ ^([a-f0-9]{64})\ \ -$ ]]
    printf '%s  %s\n' "${BASH_REMATCH[1]}" "$file" >> "$manifest"
done
sha256sum --check --strict --quiet "$manifest"
chmod 0444 "$manifest"
# Hard-link with no overwrite; never replace an existing custody manifest.
ln -T -- "$manifest" "$base/critical.sha256"
