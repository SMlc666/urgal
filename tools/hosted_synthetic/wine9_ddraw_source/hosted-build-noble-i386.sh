#!/usr/bin/env bash
# Generated build and optional proofs on an ephemeral GitHub amd64 runner only.
set -euo pipefail
export LC_ALL=C
umask 077
cold="${URGAL_NOBLE_COLD:-0}"
visual="${URGAL_NOBLE_VISUAL:-0}"
cooperative="${URGAL_NOBLE_COOPERATIVE:-0}"
[[ "$cold" =~ ^[01]$ && "$visual" =~ ^[01]$ && "$cooperative" =~ ^[01]$ &&
   "$cold:$visual" != 1:1 && "$cooperative:$visual" != 1:0 ]]

[[ "${GITHUB_ACTIONS:-}:${GITHUB_REPOSITORY:-}" == true:SMlc666/urgal ]]
. /etc/os-release
[[ "$ID:$VERSION_CODENAME:$(dpkg --print-architecture):$(uname -m)" == ubuntu:noble:amd64:x86_64 ]]
[[ -n "${RUNNER_TEMP:-}" && -d "$RUNNER_TEMP" ]]
min_kib=8388608
[[ "$visual" == 0 ]] || min_kib=12582912
[[ "$(df -Pk -- "$RUNNER_TEMP" | awk 'NR==2 {print $4}')" -ge "$min_kib" ]] || {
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
visual_staged=0
visual_base=/run/urgal-ddraw-visual
cleanup() {
    if ((mount_live)) && ! sudo umount -- "$rootfs/proc"; then
        echo 'SYNTH_WINE_NOBLE_HOSTED=CLEANUP_REFUSED'
        return 0 # never recurse into a mount which could not be detached
    fi
    if ((root_retained)); then
        echo 'SYNTH_WINE_NOBLE_HOSTED=CLEANUP_DEFERRED'
        return 0 # the disposable runner tears down unverified processes
    fi
    if ((visual_staged)); then
        sudo rm -f -- "$visual_base"/{libwine,wine32}_9.0~repack-4build3_i386.deb "$visual_base/critical.sha256"
        sudo rmdir -- "$visual_base"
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
no_outer_wine() {
    local package status
    [[ ! -e /usr/bin/wine && ! -L /usr/bin/wine && ! -e /usr/lib/wine/wine &&
       ! -e /usr/lib/i386-linux-gnu/wine/i386-windows/wined3d.dll ]] || return 1
    for package in wine wine64 libwine:amd64 libwine:i386 wine32:i386; do
        status="$(dpkg-query -W -f='${db:Status-Abbrev}' "$package" 2>/dev/null)" || continue
        [[ "$status" != 'ii ' ]] || return 1
    done
}
checked_outer_apt() {
    local stage="$1" status=0
    checked "$@" || status=$?
    # The outer APT wrapper emits only these bounded categories. Never
    # carry the unchecked host/tool stderr or a package path into CI logs.
    grep -Ex \
        -e 'NOBLE_OUTER_APT=(VERIFIED:(profile|update|download|install)|REFUSED:(runner|apt_config|profile|workspace|architecture|update|download|install))' \
        -e 'NOBLE_OUTER_APT_RETRY=(update|download):timeout' \
        -e 'NOBLE_OUTER_APT_CAUSE=(update|download|install):(launch|timeout|signature|release|tls|transport|package|lock|local_archive|dpkg|other)' \
        "$work/$stage.log" || :
    return "$status"
}
visual_tools() {
    no_outer_wine || return 1
    bash "$here/apt-noble-outer.sh" visual-tools || return 1
    no_outer_wine
}
visual_preflight() {
    local scratch="$work/visual-preflight"
    mkdir -m 0700 -- "$scratch" || return 1
    bash "$here/test-apt-local-deb-posargs.sh" || return 1
    i686-w64-mingw32-gcc -std=c11 -Wall -Wextra -Werror -O2 -mwindows \
        -DURGAL_CUSTOM_VISUAL_MARKER_RVA=4096 -o "$scratch/wine-ddraw.exe" \
        "$here/../wine_ddraw_fixture.c" -lddraw -ldxguid -luser32 || return 1
    cc -std=c11 -Wall -Wextra -Werror -O2 "$here/test_custom_visual_identity.c" \
        -o "$scratch/identity-control" && "$scratch/identity-control" || return 1
    PYTHONPATH="$here:$here/..:$here/../../sr_runtime_observer" /usr/bin/python3 -B \
        -m unittest test_visual_baseline test_cooperative_source || return 1
    timeout --kill-after=5s 25s xvfb-run -a -e "$scratch/xvfb.log" -s '-screen 0 640x480x16 -nolisten tcp' \
        /bin/sh "$here/cold-display-child.sh" preflight "$scratch" > "$scratch/noise" || return 1
    [[ "$(cat "$scratch/receipt")" == COLD_PREFLIGHT_STREAM_OK ]]
}
visual_tools_ready=0
# Reject outer proofs before debootstrap, chroot build dependencies or compilation.
if [[ "$visual" == 1 ]]; then
    checked_outer_apt visual_tools visual_tools
    visual_tools_ready=1
    visual_preflight_status=0
    checked visual_preflight visual_preflight || visual_preflight_status=$?
    grep -Ex 'SYNTH_NOBLE_LOCAL_APT=(PASS|REFUSED:(identity|workspace|config|build_(base|dependent)|controls_(base|dependent)|download|install|marker):(phase_failure|control_directory_mode|local_archive_path|permission|dpkg|dependency))' "$work/visual_preflight.log" || :
    [[ "$visual_preflight_status" == 0 ]]
fi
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
if ! checked package_build chroot_build; then
    # Report only the last fixed inner checkpoint, never compiler or file text.
    for phase in packaged_marker_verified linked_marker_verified compile_finished compile_started; do
        if grep -Fxq "SYNTH_WINE_NOBLE_PACKAGE=$phase" "$work/package_build.log"; then
            printf 'SYNTH_WINE_NOBLE_HOSTED=LAST_PACKAGE_CHECKPOINT:%s\n' "$phase"
            exit 1
        fi
    done
    echo 'SYNTH_WINE_NOBLE_HOSTED=LAST_PACKAGE_CHECKPOINT:before_compile'
    exit 1
fi
grep -Fxq 'SYNTH_WINE_NOBLE_BUILD=BUILT mode=package runtime=not_run' "$work/package_build.log" || {
    echo 'SYNTH_WINE_NOBLE_HOSTED=REFUSED:build_receipt'; exit 1;
}
echo 'SYNTH_WINE_NOBLE_BUILD=BUILT mode=package runtime=not_run'

if [[ "$visual" == 1 ]]; then
    checked no_outer_wine no_outer_wine
    visual_packages() {
        local payload="$rootfs/home/builder/verified-build" name file
        sudo mkdir -m 0755 -- "$visual_base" || return 1
        visual_staged=1
        for name in libwine wine32; do
            file="${name}_9.0~repack-4build3_i386.deb"
            sudo test -f "$payload/$file" && sudo test ! -L "$payload/$file" || return 1
            sudo install -m 0644 -- "$payload/$file" "$visual_base/$file" || return 1
        done
    }
    visual_profile() {
        local sequence="$1" status=0
        local -a options=()
        [[ "$sequence" != no-withhold ]] || options=(--no-withhold)
        checked "visual_$sequence" timeout --foreground --kill-after=25s 220s /usr/bin/python3 -B \
            "$here/run_visual_baseline.py" "${options[@]}" || status=$?
        grep -Ex \
            -e "SYNTH_CUSTOM_DDRAW=$sequence:(positive|nosync):(next_color|retained_black|stage4_pixels_unverified|stage4_worker_unverified|wrong_module|wrong_window|not_observed)" \
            -e "SYNTH_CUSTOM_DDRAW_BASELINE=$sequence:(REPRODUCED_DISABLED|NOT_COMPARABLE)" \
            "$work/visual_$sequence.log" || return 1
        [[ "$status" == 0 ]] &&
            grep -Fxq "SYNTH_CUSTOM_DDRAW_BASELINE=$sequence:REPRODUCED_DISABLED" "$work/visual_$sequence.log"
    }
    checked visual_packages visual_packages
    [[ "$visual_tools_ready" == 1 ]]
    checked_outer_apt visual_install bash "$here/apt-noble-outer.sh" visual-install
    checked visual_custody sudo bash "$here/seal-visual-package.sh"
    if [[ "$cooperative" == 1 ]]; then
        status=0
        checked visual_cooperative timeout --foreground --kill-after=25s 420s /usr/bin/python3 -B \
            "$here/run_visual_baseline.py" --cooperative || status=$?
        grep -Ex \
            -e 'SYNTH_CUSTOM_DDRAW=(baseline|no-withhold):(positive|nosync):(next_color|retained_black|stage4_pixels_unverified|stage4_worker_unverified|wrong_module|wrong_window|not_observed)' \
            -e 'SYNTH_CUSTOM_DDRAW_BASELINE=(baseline|no-withhold):(REPRODUCED_DISABLED|NOT_COMPARABLE)' \
            -e 'SYNTH_CUSTOM_DDRAW_SOURCE=(baseline|no-withhold):(not_run_disabled_control|source_unverified|source_next_color|source_prior_black|source_other|probe_perturbation)' \
            -e 'SYNTH_CUSTOM_DDRAW_ACTIVE=(baseline|no-withhold):(positive|nosync):(next_color|retained_black|stage4_pixels_unverified|stage4_worker_unverified|wrong_module|wrong_window|not_observed):(source_unverified|source_next_color|source_prior_black|source_other|channel_quiet):(verified|marker_invalid|unexpected_channel|arm_unverified|markers_absent|marker_partial|worker_unjoined|phase_unjoined|marker_unjoined|destination_unowned|copy_failed|sysmem_invalid|layout_(create_subresource|create_storage|create_format|create_extent|create_span|creation_unbound|dc_binding|source_rect|destination_offset|source_mapping|source_allocation_both|source_allocation_pointer_(metadata_unavailable|current_heap|creation_tag|neither)|source_allocation_span|source_format|selected_bitmap|dib_query|dib_address|dib_shape|dib_masks|scan_span)|channel_unconfigured|trace_incomplete|backend_overflow|trace_partial|fixture_arm|fixture_receipt|owner|route|optical|module_identity|fixture_api|subprocess_timeout|subprocess_exit|custody|io|internal|invalid_result)' \
            -e 'SYNTH_CUSTOM_DDRAW_LIFETIME=(baseline|no-withhold):positive:released_first_ingress_active:back_owner' \
            -e 'SYNTH_CUSTOM_DDRAW_LIFETIME=(baseline|no-withhold):positive:(untracked|ambiguous|live_retained|live_owner_unbound|released|released_address_reused|release_pending|release_failed|released_before_guard_present_discard(_first|_second)?|released_before_guard_unattributed):(untracked|ambiguous|front_owner|back_owner)' \
            "$work/visual_cooperative.log" || exit 1
        [[ "$status" == 0 ]]
        for sequence in baseline no-withhold; do
            grep -Fxq "SYNTH_CUSTOM_DDRAW_BASELINE=$sequence:REPRODUCED_DISABLED" "$work/visual_cooperative.log"
            grep -Exq "SYNTH_CUSTOM_DDRAW_SOURCE=$sequence:(source_next_color|source_prior_black|source_other)" \
                "$work/visual_cooperative.log"
        done
        exit 0
    fi
    visual_status=0
    visual_profile baseline || visual_status=1
    visual_profile no-withhold || visual_status=1
    exit "$visual_status"
fi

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
