#!/usr/bin/env bash
# Fixed signed Ubuntu sources on the disposable hosted outer runner only.
set -euo pipefail
export LC_ALL=C
stage=runner
apt_tmp=
finish() {
    local code=$?
    trap - EXIT
    if [[ -n "$apt_tmp" ]] && ! sudo rm -rf --one-file-system -- "$apt_tmp" >/dev/null 2>&1; then
        echo 'NOBLE_OUTER_APT=REFUSED:cleanup' >&2
        [[ "$code" != 0 ]] || code=1
    fi
    if [[ "$code" != 0 ]]; then printf 'NOBLE_OUTER_APT=REFUSED:%s\n' "$stage" >&2; fi
    exit "$code"
}
trap finish EXIT
[[ $# == 1 && "${GITHUB_ACTIONS:-}:${GITHUB_REPOSITORY:-}" == true:SMlc666/urgal ]]
[[ "${RUNNER_ENVIRONMENT:-}:${RUNNER_OS:-}:${RUNNER_ARCH:-}" == github-hosted:Linux:X64 ]]
case "$1" in bootstrap|visual-tools|visual-install) ;; *) exit 2 ;; esac
. /etc/os-release
[[ "$ID:$VERSION_CODENAME:$(/usr/bin/dpkg --print-architecture 2>/dev/null)" == ubuntu:noble:amd64 ]]

stage=apt_config
[[ -z "${APT_CONFIG:-}" ]]
snapshot="$(/usr/bin/apt-config shell SNAPSHOT APT::Snapshot 2>/dev/null)"
[[ -z "$snapshot" ]]
stage=profile
here="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
canonical="$here/apt-noble-canonical.sources"
profile_digest=220fd108094f7f2b62e28706e3fccf4e77f9e36c9537cb2a73b19098570efba6
[[ -f "$canonical" && ! -L "$canonical" ]]
hash="$(/usr/bin/sha256sum -- "$canonical" 2>/dev/null)"
[[ "${hash%% *}" == "$profile_digest" ]]
echo 'NOBLE_OUTER_APT=VERIFIED:profile'

stage=keyring
keyring=/usr/share/keyrings/ubuntu-archive-keyring.gpg
package=ubuntu-keyring
[[ -f "$keyring" && ! -L "$keyring" && -s "$keyring" ]]
# Trust the official keyring already installed in the Ubuntu runner image.
# Check this file against its installed package record; apt still verifies
# the network metadata's signature and expiry against that keyring.
file_metadata="$(/usr/bin/stat -c '%u:%a' -- "$keyring" 2>/dev/null)"
[[ "$file_metadata" =~ ^0:([0-7]{3,4})$ ]]
(( (8#${BASH_REMATCH[1]} & 022) == 0 && (8#${BASH_REMATCH[1]} & 004) != 0 ))
status="$(/usr/bin/dpkg-query -W -f='${Status}' "$package" 2>/dev/null)"
owner="$(/usr/bin/dpkg-query -S "$keyring" 2>/dev/null)"
[[ "$status" == 'install ok installed' && "$owner" == "$package: $keyring" ]]
manifest="$(/usr/bin/dpkg-query --control-path "$package" md5sums 2>/dev/null)"
[[ "$manifest" == /var/lib/dpkg/info/ubuntu-keyring.md5sums && -f "$manifest" && ! -L "$manifest" ]]
file_metadata="$(/usr/bin/stat -c '%u:%a' -- "$manifest" 2>/dev/null)"
[[ "$file_metadata" =~ ^0:([0-7]{3,4})$ ]]
(( (8#${BASH_REMATCH[1]} & 022) == 0 ))
expected="$(/usr/bin/awk -v want="${keyring#/}" '$2 == want && NF == 2 { print $1 }' "$manifest" 2>/dev/null)"
[[ "$expected" =~ ^[a-f0-9]{32}$ ]]
actual="$(/usr/bin/md5sum -- "$keyring" 2>/dev/null)"
[[ "${actual%% *}" == "$expected" ]]
echo 'NOBLE_OUTER_APT=VERIFIED:keyring'

stage=workspace
directory="$(sudo mktemp -d /tmp/urgal-noble-outer.XXXXXXXX 2>/dev/null)"
[[ "$directory" =~ ^/tmp/urgal-noble-outer\.[a-zA-Z0-9]{8}$ ]]
apt_tmp="$directory"
sudo install -m 0644 -- "$canonical" "$apt_tmp/ubuntu.sources" >/dev/null 2>&1
hash="$(sudo /usr/bin/sha256sum -- "$apt_tmp/ubuntu.sources" 2>/dev/null)"
[[ "${hash%% *}" == "$profile_digest" ]]
sudo mkdir -m 0755 -- "$apt_tmp/lists" >/dev/null 2>&1
sudo chmod 0755 "$apt_tmp" >/dev/null 2>&1
signed=(
    -o "Dir::Etc::sourcelist=$apt_tmp/ubuntu.sources" -o Dir::Etc::sourceparts=-
    -o "Dir::State::lists=$apt_tmp/lists/"
    -o Acquire::AllowInsecureRepositories=false -o Acquire::AllowDowngradeToInsecureRepositories=false
    -o Acquire::AllowWeakRepositories=false -o APT::Get::AllowUnauthenticated=false
    -o Acquire::Check-Valid-Until=true -o Acquire::https::Verify-Peer=true -o Acquire::https::Verify-Host=true
    -o Acquire::http::AllowRedirect=false -o Acquire::https::AllowRedirect=false
    -o Acquire::Retries=2 -o Acquire::http::Timeout=30 -o Acquire::https::Timeout=30
)
update() {
    stage=update
    sudo /usr/bin/timeout --kill-after=10s 90s /usr/bin/apt-get "${signed[@]}" -o APT::Update::Error-Mode=any update -qq >/dev/null 2>&1
    echo 'NOBLE_OUTER_APT=VERIFIED:update'
}
install_packages() {
    stage=install
    sudo /usr/bin/apt-get "${signed[@]}" install -y --no-install-recommends "$@" >/dev/null 2>&1
    echo 'NOBLE_OUTER_APT=VERIFIED:install'
}
case "$1" in
bootstrap)
    update
    install_packages debootstrap=1.0.134ubuntu1 ubuntu-keyring gpgv
    ;;
visual-tools)
    stage=architecture
    sudo /usr/bin/dpkg --add-architecture i386 >/dev/null 2>&1
    update
    install_packages xauth xvfb x11-utils xdotool python3-pil python3-numpy gcc-mingw-w64-i686-win32 \
        libgl1-mesa-dri:i386 libglx-mesa0:i386
    ;;
visual-install)
    update
    base=/run/urgal-ddraw-visual
    install_packages "$base/libwine_9.0~repack-4build3_i386.deb" "$base/wine32_9.0~repack-4build3_i386.deb"
    ;;
esac
