#!/usr/bin/env bash
# Asset-free real Apt control. No root, signed network sources, or host install.
set -euo pipefail
export LC_ALL=C
umask 077
phase=identity
cause=phase_failure
work=
finish() {
    local code=$?
    trap - EXIT
    if [[ -n "$work" ]]; then rm -rf --one-file-system -- "$work"; fi
    if (( code )); then printf 'SYNTH_NOBLE_LOCAL_APT=REFUSED:%s:%s\n' "$phase" "$cause"; fi
    exit "$code"
}
trap finish EXIT
[[ $# == 0 && "$EUID" != 0 ]]
username="$(id -un)"
[[ "$username" =~ ^[a-z_][a-z0-9_-]*$ ]]
architecture="$(/usr/bin/dpkg --print-architecture)"
[[ "$architecture" =~ ^[a-z0-9]+$ ]]
phase=workspace
work="$(mktemp -d /tmp/urgal-noble-posargs.XXXXXXXX)"
conf="$work/etc/apt.conf"
for dir in etc/empty dpkg lists/partial archives/partial logs filesystem; do
    mkdir -p -- "$work/$dir"
done
: > "$work/etc/sources.list"
: > "$work/dpkg/status"
cat > "$conf" <<EOF_APT
Dir::Etc::main "$work/etc/sources.list";
Dir::Etc::parts "$work/etc/empty";
Dir::Etc::sourcelist "$work/etc/sources.list";
Dir::Etc::sourceparts "$work/etc/empty";
Dir::State::status "$work/dpkg/status";
Dir::State::extended_states "$work/dpkg/extended_states";
Dir::State::lists "$work/lists";
Dir::Cache::archives "$work/archives";
Dir::Cache::pkgcache "";
Dir::Cache::srcpkgcache "";
Dir::Log "$work/logs";
Dpkg::Options { "--root=$work/filesystem"; "--admindir=$work/dpkg"; "--force-not-root"; "--log=$work/logs/dpkg.log"; };
APT::Sandbox::User "$username";
Debug::NoLocking "true";
EOF_APT
phase=config
found="$(APT_CONFIG="$conf" /usr/bin/apt-config shell STATUS Dir::State::status)"
[[ "$found" == "STATUS='$work/dpkg/status'" ]]
# Neither fixture contains maintainer scripts or commands. Store markers only
# as the current unprivileged UID/GID so dpkg can unpack beneath this root.
for role in base dependent; do
    name="urgal-apt-fixture-$role"
    fake="$work/$role"
    phase="build_$role"
    # A private outer directory protects the generated files. Inside the
    # package tree dpkg-deb requires an ordinary >=0755 DEBIAN directory.
    (
        umask 022
        mkdir -p -- "$fake/DEBIAN" "$fake/usr/share/$name"
        {
            printf 'Package: %s\nVersion: 1.0\nArchitecture: %s\nMaintainer: Urgal fixtures <fixture@example.invalid>\n' "$name" "$architecture"
            if [[ "$role" == dependent ]]; then printf 'Depends: urgal-apt-fixture-base (= 1.0)\n'; fi
            printf 'Description: Generated positional local Apt archive control\n'
        } > "$fake/DEBIAN/control"
        printf '%s\n' "$role" > "$fake/usr/share/$name/marker"
    )
    artifact="$work/${name}_1.0_$architecture.deb"
    if ! /usr/bin/dpkg-deb --build "$fake" "$artifact" >"$work/logs/build-$role" 2>&1; then
        grep -Fq 'control directory has bad permissions' "$work/logs/build-$role" && cause=control_directory_mode
        exit 1
    fi
    phase="controls_$role"
    controls="$(/usr/bin/dpkg-deb --ctrl-tarfile "$artifact" | /usr/bin/tar -tf -)"
    [[ "$controls" == $'./\n./control' ]]  # No maintainer scripts or triggers.
done
archives=("$work/urgal-apt-fixture-base_1.0_$architecture.deb" "$work/urgal-apt-fixture-dependent_1.0_$architecture.deb")
fixture_apt() {
    local log="$work/logs/$phase"
    if ! APT_CONFIG="$conf" DEBIAN_FRONTEND=noninteractive /usr/bin/apt-get install \
        -y --no-install-recommends "$@" "${archives[@]}" >"$log" 2>&1; then
        if grep -Fq 'Pathname to install is not absolute' "$log"; then
            cause=local_archive_path
        elif grep -Eqi 'permission denied|operation not permitted' "$log"; then
            cause=permission
        elif grep -Eq 'Sub-process .*dpkg|dpkg: error' "$log"; then
            cause=dpkg
        elif grep -Eqi 'unmet dependencies|unable to correct problems|unable to locate package' "$log"; then
            cause=dependency
        fi
        exit 1
    fi
}
phase=download
fixture_apt --download-only
phase=install
fixture_apt
phase=marker
for role in base dependent; do
    [[ "$(cat "$work/filesystem/usr/share/urgal-apt-fixture-$role/marker")" == "$role" ]]
done
echo 'SYNTH_NOBLE_LOCAL_APT=PASS'
