#!/usr/bin/env bash
# Fixed signed Ubuntu sources on the disposable hosted outer runner only.
set -euo pipefail
export LC_ALL=C
[[ $# == 1 && "${GITHUB_ACTIONS:-}:${GITHUB_REPOSITORY:-}" == true:SMlc666/urgal ]]
case "$1" in bootstrap|visual-tools|visual-install) ;; *) exit 2 ;; esac
. /etc/os-release
[[ "$ID:$VERSION_CODENAME:$(dpkg --print-architecture)" == ubuntu:noble:amd64 ]]
[[ -z "${APT_CONFIG:-}" ]]
[[ -z "$(/usr/bin/apt-config shell SNAPSHOT APT::Snapshot)" ]]
here="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# The exact mirror template is recognized but its mirror-list file is never
# opened. Render the signed system profile onto fixed Canonical HTTPS sites.
profile="$(/usr/bin/python3 -B "$here/apt_noble_outer_profile.py")"
apt_tmp="$(sudo mktemp -d /tmp/urgal-noble-outer.XXXXXXXX)"
[[ "$apt_tmp" =~ ^/tmp/urgal-noble-outer\.[a-zA-Z0-9]{8}$ ]]
trap 'sudo rm -rf --one-file-system -- "$apt_tmp"' EXIT
printf '%s\n' "$profile" | sudo tee "$apt_tmp/ubuntu.sources" >/dev/null
sudo mkdir -m 0755 -- "$apt_tmp/lists"
sudo chmod 0644 "$apt_tmp/ubuntu.sources"
sudo chmod 0755 "$apt_tmp"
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
    sudo /usr/bin/timeout --kill-after=10s 90s /usr/bin/apt-get "${signed[@]}" -o APT::Update::Error-Mode=any update -qq
}
install_packages() {
    sudo /usr/bin/apt-get "${signed[@]}" install -y --no-install-recommends "$@"
}
case "$1" in
bootstrap)
    update
    install_packages debootstrap=1.0.134ubuntu1 ubuntu-keyring gpgv
    ;;
visual-tools)
    sudo dpkg --add-architecture i386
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
