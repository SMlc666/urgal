#!/usr/bin/env bash
# Build-only preparation for the generated Wine witness. Never installs or runs Wine.
set -euo pipefail
export LC_ALL=C
umask 077

here="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
version='9.0~repack-4build3'
mode="${1:-}"
if [[ $# != 3 || ! "$mode" =~ ^(prepare|link|package)$ ]]; then
    echo "usage: $0 {prepare|link|package} <verified archives directory> <new workspace>" >&2
    exit 2
fi
source_dir="$(cd -- "$2" && pwd -P)"
workspace="$3"
dsc="wine_${version}.dsc"

# These are the exact Release/noble/universe paths in the Ubuntu InRelease
# authenticated Sources.xz record; no archive is accepted merely by its name.
manifest="5d720edb86a3069749efe89c3a9d886c7faa19aa3f55f1e9c4a8e0abda8bda85  $dsc
b956a23e00a5083f46c5c5ce0fbb3428460548a55ec1414cc20c6c21c7c8d0a7  wine_9.0~repack.orig.tar.xz
0e1ac34c2272c560df213602495e2792de8a1c31bf27a6b6fbea39289dfc145a  wine_${version}.debian.tar.xz"
if [[ "$mode" != prepare ]]; then
    # source a local OS release file only inside the disposable build chroot
    . /etc/os-release
    if [[ "${ID:-}:${VERSION_CODENAME:-}" != ubuntu:noble ||
          "$(dpkg --print-architecture):$(dpkg-architecture -qDEB_BUILD_ARCH):$(dpkg-architecture -qDEB_HOST_ARCH)" != i386:i386:i386 ||
          "$(uname -m)" != i686 || "$EUID" == 0 ]]; then
        echo 'use an ordinary build user in a native Noble i386 chroot (linux32)' >&2
        exit 2
    fi
fi
mkdir -- "$workspace" # no reuse of an older or mixed source/output generation
workspace="$(cd -- "$workspace" && pwd -P)"
cd -- "$workspace"
for member in "$dsc" wine_9.0~repack.orig.tar.xz "wine_${version}.debian.tar.xz"; do
    cp -- "$source_dir/$member" .
done
printf '%s\n' "$manifest" | sha256sum --check --strict
# Package upload signing key need not be present: the independently pinned
# archive SHA-256 already authenticates all three exact local files.
dpkg-source --no-check -x "$dsc" wine-src
cd wine-src
[[ "$(dpkg-parsechangelog -SVersion)" == "$version" ]]
patch --batch --forward --fuzz=0 --dry-run -p1 < "$here/wine-noble-cooperative-source.patch"
patch --batch --forward --fuzz=0 -p1 < "$here/wine-noble-cooperative-source.patch"
install -m 0644 -- "$here/urgal_ddraw_source565.h" dlls/wined3d/
echo 'SYNTH_WINE_NOBLE_SOURCE=PREPARED version=9.0~repack-4build3'
[[ "$mode" != prepare ]] || exit 0

dpkg-checkbuilddeps -B
export DEB_BUILD_OPTIONS='parallel=4'
export V=1
if [[ "$mode" == link ]]; then
    # Same native chroot, distro Makefiles/flags/generation; stop at one link.
    dh_update_autotools_config -a
    dh_autoreconf -a
    make -f debian/rules override_dh_auto_configure
    make -C include
    make -j4 dlls/wined3d/i386-windows/wined3d.dll
else
    echo 'SYNTH_WINE_NOBLE_PACKAGE=compile_started'
    dpkg-buildpackage -us -uc -B -rfakeroot
    echo 'SYNTH_WINE_NOBLE_PACKAGE=compile_finished'
fi

module=dlls/wined3d/i386-windows/wined3d.dll
file -- "$module" | grep -Eq 'PE32 executable( for WINE)? \(DLL\).*Intel (i386|80386)'
i686-w64-mingw32-objdump -p "$module" > "$workspace/wined3d-pe.txt"
grep -Eq '^Magic[[:space:]]+010b[[:space:]]+\(PE32\)' "$workspace/wined3d-pe.txt"
# Accept the exact generated-only classifier as linked, not only a PE by name.
i686-w64-mingw32-strings "$module" > "$workspace/wined3d-strings.txt"
grep -Fxq 'generation 4 source %s sysmem_valid %u layout %s.' "$workspace/wined3d-strings.txt"
grep -Fxq 'generation 4 destination %s copy %s lifetime %s active %s.' "$workspace/wined3d-strings.txt"
grep -Fxq 'released_first_ingress_active' "$workspace/wined3d-strings.txt"
if [[ "$mode" == package ]]; then
    echo 'SYNTH_WINE_NOBLE_PACKAGE=linked_marker_verified'
    [[ "$(dpkg-deb -f "../libwine_${version}_i386.deb" Architecture)" == i386 ]]
    [[ "$(dpkg-deb -f "../wine32_${version}_i386.deb" Architecture)" == i386 ]]
    # The distro strips its installed PE; it need not have the same SHA.
    dpkg-deb --fsys-tarfile "../libwine_${version}_i386.deb" |
        tar -xOf - ./usr/lib/i386-linux-gnu/wine/i386-windows/wined3d.dll > "$workspace/wined3d-packaged.dll"
    i686-w64-mingw32-strings "$workspace/wined3d-packaged.dll" > "$workspace/wined3d-packaged-strings.txt"
    grep -Fxq 'generation 4 source %s sysmem_valid %u layout %s.' "$workspace/wined3d-packaged-strings.txt"
    grep -Fxq 'generation 4 destination %s copy %s lifetime %s active %s.' "$workspace/wined3d-packaged-strings.txt"
    grep -Fxq 'released_first_ingress_active' "$workspace/wined3d-packaged-strings.txt"
    echo 'SYNTH_WINE_NOBLE_PACKAGE=packaged_marker_verified'
    sha256sum "$workspace/wined3d-packaged.dll"
fi
sha256sum "$module"
echo "SYNTH_WINE_NOBLE_BUILD=BUILT mode=$mode runtime=not_run"
