#!/usr/bin/env bash
# Build-only on an ephemeral GitHub amd64 runner; never on a personal PC.
set -euo pipefail
export LC_ALL=C
umask 077
cold="${URGAL_NOBLE_COLD:-0}"
[[ "$cold" == 0 || "$cold" == 1 ]]

[[ "${GITHUB_ACTIONS:-}:${GITHUB_REPOSITORY:-}" == true:SMlc666/urgal ]]
. /etc/os-release
[[ "$ID:$VERSION_CODENAME:$(dpkg --print-architecture):$(uname -m)" == ubuntu:noble:amd64:x86_64 ]]
[[ -n "${RUNNER_TEMP:-}" && -d "$RUNNER_TEMP" ]]
[[ "$(df -Pk -- "$RUNNER_TEMP" | awk 'NR==2 {print $4}')" -ge 8388608 ]] || {
    echo 'SYNTH_WINE_NOBLE_HOSTED=REFUSED:free_disk'; exit 1;
}
here="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
work="$(mktemp -d -- "$RUNNER_TEMP/urgal-noble-i386.XXXXXXXX")"
rootfs="$work/rootfs"
keyring=/usr/share/keyrings/ubuntu-archive-keyring.gpg
archive=https://archive.ubuntu.com/ubuntu
build_id=1700
mount_live=0
root_retained=0
cleanup() {
    if ((mount_live)) && ! sudo umount -- "$rootfs/proc"; then
        echo 'SYNTH_WINE_NOBLE_HOSTED=CLEANUP_REFUSED'
        return 0 # never recurse into a mount which could not be detached
    fi
    if ((root_retained)); then
        echo 'SYNTH_WINE_NOBLE_HOSTED=CLEANUP_DEFERRED'
        return 0 # the disposable runner tears down unverified processes
    fi
    sudo rm -rf --one-file-system -- "$work"
}
trap cleanup EXIT
# Keep commands' raw logs local and private, emit only fixed boundary names.
checked() {
    local stage="$1"
    shift
    if ! "$@" > "$work/$stage.log" 2>&1; then
        echo "SYNTH_WINE_NOBLE_HOSTED=REFUSED:$stage"
        return 1
    fi
    echo "SYNTH_WINE_NOBLE_HOSTED=VERIFIED:$stage"
}
host_tools() {
    [[ -r "$keyring" ]]
    [[ "$(dpkg-query -W -f='${Version}' debootstrap)" == 1.0.134ubuntu1 ]]
    gpgv --version >/dev/null
}
checked host_tools host_tools
# Run with native i386 personality, not an amd64 Wine or WOW64 build.
checked bootstrap sudo linux32 debootstrap --arch=i386 --variant=buildd --components=main \
    --include=ca-certificates,ubuntu-keyring --force-check-gpg --keyring="$keyring" noble "$rootfs" "$archive"
checked proc_mount sudo mount -t proc -o nosuid,nodev,noexec proc "$rootfs/proc"
mount_live=1
chroot_admin() {
    sudo linux32 chroot "$rootfs" /usr/bin/env -i \
        PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C HOME=/root DEBIAN_FRONTEND=noninteractive "$@"
}
check_arch() {
    [[ "$(chroot_admin dpkg --print-architecture):$(chroot_admin uname -m)" == i386:i686 ]]
    chroot_admin /bin/sh -c '. /etc/os-release; test "$ID:$VERSION_CODENAME" = ubuntu:noble'
}
checked chroot_arch check_arch
# Signed Release only; no user-supplied URL, apt options, secret or stock Wine.
checked apt_config sudo tee "$rootfs/etc/apt/sources.list" <<EOF_APT
deb [arch=i386 signed-by=$keyring] $archive noble main universe
deb-src [signed-by=$keyring] $archive noble main universe
EOF_APT
checked apt_index chroot_admin apt-get update
checked apt_tools chroot_admin apt-get install -y --no-install-recommends build-essential fakeroot file patch
checked apt_wine_builddeps chroot_admin apt-get build-dep -y --no-install-recommends wine=9.0~repack-4build3
no_stock_before_cold() {
    chroot_admin /bin/sh -ec '
        test ! -e /usr/lib/wine/wine
        test ! -e /usr/lib/i386-linux-gnu/wine/i386-windows/wined3d.dll
        test ! -e /usr/bin/wine'
}
checked no_stock_wine no_stock_before_cold
checked builder_user chroot_admin useradd --create-home --uid "$build_id" --user-group builder
mkdir -- "$work/archives"
fetch_exact_sources() {
    local name
    for name in wine_9.0~repack-4build3.dsc wine_9.0~repack.orig.tar.xz wine_9.0~repack-4build3.debian.tar.xz; do
        curl --fail --silent --show-error --proto '=https' --retry 2 --max-time 90 \
            "$archive/pool/universe/w/wine/$name" --output "$work/archives/$name" || return 1
    done
}
checked fetch_exact_sources fetch_exact_sources
stage_inputs() {
    sudo install -d -m 0755 -- "$rootfs/input" "$rootfs/input/archives" || return 1
    sudo install -m 0644 -- "$work/archives/"* "$rootfs/input/archives/" || return 1
    sudo install -m 0644 -- "$here/wine-noble-cooperative-source.patch" "$here/urgal_ddraw_source565.h" "$rootfs/input/" || return 1
    sudo install -m 0755 -- "$here/build-noble-i386.sh" "$rootfs/input/" || return 1
}
checked stage_inputs stage_inputs
chroot_build() {
    sudo linux32 chroot --userspec="$build_id:$build_id" "$rootfs" /usr/bin/env -i \
        PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C HOME=/home/builder \
        /input/build-noble-i386.sh package /input/archives /home/builder/verified-build
}
# Bail before the long custom build if the stock-free generated
# infrastructure (including a live authenticated Xvfb) is not usable.
cold_as_builder() {
    sudo linux32 chroot --userspec="$build_id:$build_id" "$rootfs" /usr/bin/env -i \
        PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C HOME=/home/builder \
        /input/runtime/run-cold-wine.sh "$1"
}
cold_checked() {
    local stage="$1" status=0
    shift
    checked "$stage" "$@" || status=$?
    # Never relay stderr, paths, hashes, package data or display details.
    grep -Ex \
        -e 'SYNTH_WINE_NOBLE_COLD_STAGE=(VERIFIED:(preflight|marker_receipt)|REFUSED:(arch|identity|devices|tools|workspace|manifest|marker|pe_compile|display_auth|stream_separation|display_start|wine_exec|pe_load|pe_path|pe_image|pe_bounds|pe_marker|pe_adjacent|receipt))' \
        -e 'SYNTH_WINE_NOBLE_COLD_SERVER=(VERIFIED:wait|NOT_RUN:no_prefix|REFUSED:(wait_timeout_recovered|wait_timeout_unresolved|wait_exec|wait_signal|wait_exit|prefix_scope|missing_prefix))' \
        -e 'SYNTH_WINE_NOBLE_COLD_SCRATCH=(VERIFIED:removed|NOT_RUN:(not_created|retained)|REFUSED:remove)' \
        "$work/$stage.log" || :
    if grep -Fxq 'SYNTH_WINE_NOBLE_COLD_SCRATCH=NOT_RUN:retained' "$work/$stage.log"; then
        root_retained=1
    fi
    return "$status"
}
cold_helpers() {
    sudo install -d -m 0755 -- "$rootfs/input/runtime" || return 1
    sudo install -m 0644 -- "$here/cold_marker.py" "$here/cold_wine_fixture.c" \
        "$here/cold-display-child.sh" "$here/cold-lifecycle.sh" "$rootfs/input/runtime/" || return 1
    sudo install -m 0755 -- "$here/run-cold-wine.sh" "$rootfs/input/runtime/" || return 1
}
if [[ "$cold" == 1 ]]; then
    checked cold_tools chroot_admin apt-get install -y --no-install-recommends python3 xauth xvfb x11-utils
    checked cold_helpers cold_helpers
    cold_checked cold_preflight cold_as_builder preflight
    grep -Fxq 'SYNTH_WINE_NOBLE_COLD_STAGE=VERIFIED:preflight' "$work/cold_preflight.log" || {
        echo 'SYNTH_WINE_NOBLE_HOSTED=REFUSED:preflight_receipt'; exit 1;
    }
    checked preflight_no_stock_wine no_stock_before_cold
fi
checked package_build chroot_build
grep -Fxq 'SYNTH_WINE_NOBLE_BUILD=BUILT mode=package runtime=not_run' "$work/package_build.log" || {
    echo 'SYNTH_WINE_NOBLE_HOSTED=REFUSED:build_receipt'; exit 1;
}
echo 'SYNTH_WINE_NOBLE_BUILD=BUILT mode=package runtime=not_run'

[[ "$cold" == 1 ]] || exit 0

# The cold PE needs only Wine + private Xvfb, both published for i386.
# Do not put these build products on the ambient host; use this job's chroot.
cold_packages() {
    local payload="$rootfs/home/builder/verified-build"
    local version=9.0~repack-4build3 name
    sudo install -d -m 0755 -- "$rootfs/input/runtime" || return 1
    for name in libwine wine32; do
        name="${name}_${version}_i386.deb"
        sudo test -f "$payload/$name" && sudo test ! -L "$payload/$name" || return 1
        sudo install -m 0644 -- "$payload/$name" "$rootfs/input/runtime/$name" || return 1
    done
}
checked no_stock_runtime no_stock_before_cold
checked cold_packages cold_packages
checked cold_install chroot_admin apt-get install -y --no-install-recommends \
    /input/runtime/libwine_9.0~repack-4build3_i386.deb /input/runtime/wine32_9.0~repack-4build3_i386.deb
checked cold_custody chroot_admin /input/runtime/run-cold-wine.sh verify-package
cold_checked cold_boot cold_as_builder run-generated
grep -Fxq 'SYNTH_WINE_NOBLE_COLD=LOADED marker=exact adjacent=rejected' "$work/cold_boot.log" || {
    echo 'SYNTH_WINE_NOBLE_HOSTED=REFUSED:cold_receipt'; exit 1;
}
echo 'SYNTH_WINE_NOBLE_COLD=LOADED marker=exact adjacent=rejected visual=not_run'
