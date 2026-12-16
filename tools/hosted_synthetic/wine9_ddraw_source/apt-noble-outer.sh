#!/usr/bin/env bash
# Standard signed Ubuntu sources on the disposable hosted outer runner only.
set -euo pipefail
export LC_ALL=C
stage=runner
apt_errors=
finish() {
    local code=$?
    trap - EXIT
    if [[ -n "$apt_errors" ]]; then rm -f -- "$apt_errors"; fi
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
source_file=/etc/apt/sources.list.d/ubuntu.sources
[[ -r "$source_file" && -s "$source_file" ]]
echo 'NOBLE_OUTER_APT=VERIFIED:profile'

stage=workspace
apt_errors="$(mktemp /tmp/urgal-noble-apt.XXXXXXXX 2>/dev/null)"
signed=(
    -o "Dir::Etc::sourcelist=$source_file" -o Dir::Etc::sourceparts=-
    -o Acquire::AllowInsecureRepositories=false -o Acquire::AllowDowngradeToInsecureRepositories=false
    -o Acquire::AllowWeakRepositories=false -o APT::Get::AllowUnauthenticated=false
    -o Acquire::Check-Valid-Until=true -o Acquire::https::Verify-Peer=true -o Acquire::https::Verify-Host=true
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
            if grep -Eiq 'Pathname to install is not absolute|unsupported file.*\.deb|could not open.*\.deb|cannot access archive.*\.deb' "$apt_errors"; then
                kind=local_archive
            elif grep -Eiq 'Sub-process .*dpkg.*returned an error|dpkg: error|error processing archive' "$apt_errors"; then
                kind=dpkg
            elif grep -Eiq 'NO_PUBKEY|EXPKEYSIG|BADSIG|missing key|not signed|signature.*(invalid|could not|failed)' "$apt_errors"; then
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
bounded_network() {
    local rc=0
    if apt_run sudo /usr/bin/timeout --kill-after=10s 180s /usr/bin/env DEBIAN_FRONTEND=noninteractive /usr/bin/apt-get "${signed[@]}" "$@"; then
        return 0
    else
        rc=$?
    fi
    case "$rc" in
        124|137)
            printf 'NOBLE_OUTER_APT_RETRY=%s:timeout\n' "$stage"
            apt_run sudo /usr/bin/timeout --kill-after=10s 180s /usr/bin/env DEBIAN_FRONTEND=noninteractive /usr/bin/apt-get "${signed[@]}" "$@" ;;
        *) return "$rc" ;;
    esac
}
update() {
    stage=update
    bounded_network -o APT::Update::Error-Mode=any update -qq
    echo 'NOBLE_OUTER_APT=VERIFIED:update'
}
install_packages() {
    local policy="$1"
    shift
    local -a final_options=()
    case "$policy" in
        cache-only) final_options=(--no-download) ;;
        local-files) ;;  # Positional .deb acquisition must keep its absolute path.
        *) return 2 ;;
    esac
    stage=download
    bounded_network install --download-only -y --no-install-recommends "$@"
    echo 'NOBLE_OUTER_APT=VERIFIED:download'
    stage=install
    # Do not interrupt dpkg; only the download-only and index steps have
    # an outer deadline. Normal positional install can reuse the cache
    # while still resolving the two known local archive paths.
    apt_run sudo /usr/bin/env DEBIAN_FRONTEND=noninteractive /usr/bin/apt-get "${signed[@]}" install "${final_options[@]}" -y --no-install-recommends "$@"
    echo 'NOBLE_OUTER_APT=VERIFIED:install'
}
case "$1" in
bootstrap)
    update
    install_packages cache-only debootstrap=1.0.134ubuntu1 ubuntu-keyring gpgv
    ;;
visual-tools)
    stage=architecture
    sudo /usr/bin/dpkg --add-architecture i386 >/dev/null 2>&1
    update
    install_packages cache-only xauth xvfb x11-utils xdotool python3-pil python3-numpy gcc-mingw-w64-i686-win32 \
        libgl1-mesa-dri:i386 libglx-mesa0:i386
    ;;
visual-install)
    # The visual-only connector calls this after its own successful
    # visual-tools refresh with i386 enabled on the same disposable host.
    base=/run/urgal-ddraw-visual
    install_packages local-files "$base/libwine_9.0~repack-4build3_i386.deb" "$base/wine32_9.0~repack-4build3_i386.deb"
    ;;
esac
