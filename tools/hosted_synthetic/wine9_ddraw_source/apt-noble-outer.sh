#!/usr/bin/env bash
# Fixed signed Ubuntu sources on the disposable hosted outer runner only.
set -euo pipefail
export LC_ALL=C
stage=runner
apt_tmp=
apt_errors=
finish() {
    local code=$?
    trap - EXIT
    if [[ -n "$apt_errors" ]]; then rm -f -- "$apt_errors"; fi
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

# Apt verifies the Canonical Release signature using the one Signed-By
# path in the fixed profile. Do not require a second, distribution-specific
# installed keyring package name, file shape, or metadata manifest.
stage=workspace
directory="$(sudo mktemp -d /tmp/urgal-noble-outer.XXXXXXXX 2>/dev/null)"
[[ "$directory" =~ ^/tmp/urgal-noble-outer\.[a-zA-Z0-9]{8}$ ]]
apt_tmp="$directory"
sudo install -m 0644 -- "$canonical" "$apt_tmp/ubuntu.sources" >/dev/null 2>&1
hash="$(sudo /usr/bin/sha256sum -- "$apt_tmp/ubuntu.sources" 2>/dev/null)"
[[ "${hash%% *}" == "$profile_digest" ]]
sudo mkdir -m 0755 -- "$apt_tmp/lists" >/dev/null 2>&1
sudo chmod 0755 "$apt_tmp" >/dev/null 2>&1
apt_errors="$(mktemp /tmp/urgal-noble-apt.XXXXXXXX 2>/dev/null)"
signed=(
    -o "Dir::Etc::sourcelist=$apt_tmp/ubuntu.sources" -o Dir::Etc::sourceparts=-
    -o "Dir::State::lists=$apt_tmp/lists/"
    -o Acquire::AllowInsecureRepositories=false -o Acquire::AllowDowngradeToInsecureRepositories=false
    -o Acquire::AllowWeakRepositories=false -o APT::Get::AllowUnauthenticated=false
    -o Acquire::Check-Valid-Until=true -o Acquire::https::Verify-Peer=true -o Acquire::https::Verify-Host=true
    -o Acquire::http::AllowRedirect=false -o Acquire::https::AllowRedirect=false
    -o Acquire::Retries=2 -o Acquire::http::Timeout=30 -o Acquire::https::Timeout=30
)
apt_run() {
    local rc=0 kind=other
    "$@" >/dev/null 2>"$apt_errors" || rc=$?
    if ((rc == 0)); then return 0; fi
    case "$rc" in
        124|137) kind=timeout ;;
        125|126|127) kind=launch ;;
        *)
            if grep -Eiq 'NO_PUBKEY|EXPKEYSIG|BADSIG|missing key|not signed|signature.*(invalid|could not|failed)' "$apt_errors"; then
                kind=signature
            elif grep -Eiq 'Release file.*(expired|not valid|not found)|does not have a Release file' "$apt_errors"; then
                kind=release
            elif grep -Eiq 'certificate verification|TLS (connection|handshake)|certificate.*(expired|trusted)' "$apt_errors"; then
                kind=tls
            elif grep -Eiq 'could not resolve|temporary failure resolving|connection failed|failed to fetch|[45][0-9]{2} (Forbidden|Not Found|Bad Gateway|Service Unavailable)' "$apt_errors"; then
                kind=transport
            elif grep -Eiq 'unable to locate package|has no installation candidate|version .* not found|unmet dependencies' "$apt_errors"; then
                kind=package
            elif grep -Eiq 'could not get lock|unable to acquire.*lock' "$apt_errors"; then
                kind=lock
            fi
            ;;
    esac
    printf 'NOBLE_OUTER_APT_CAUSE=%s:%s\n' "$stage" "$kind" >&2
    return "$rc"
}
update() {
    stage=update
    apt_run sudo /usr/bin/timeout --kill-after=10s 90s /usr/bin/apt-get "${signed[@]}" -o APT::Update::Error-Mode=any update -qq
    echo 'NOBLE_OUTER_APT=VERIFIED:update'
}
install_packages() {
    stage=install
    apt_run sudo /usr/bin/apt-get "${signed[@]}" install -y --no-install-recommends "$@"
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
