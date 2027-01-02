#!/usr/bin/env bash
# Public, signed Ubuntu Noble dependencies for Wine32/X11, RGB565 and Runtime Mesa CI.
# Cache transport is optional; current authenticated package metadata is not.
set -euo pipefail

[[ $# -ge 1 && $# -le 2 ]]
profile="${2:-synthetic}"
# Wine-input and CopyArea runners stalled obtaining freshly signed indexes
# through the hosted image's mirror-list transport. Use the canonical Ubuntu
# archive plus security pockets directly for these two profiles only. All four
# Noble suites/components and the archive keyring remain explicit, and the
# same source is used for current plan, package acquisition and install.
source_list=/etc/apt/sources.list.d/ubuntu.sources
if [[ "$profile" == wine-input || "$profile" == copyarea ]]; then
  source_list="$(pwd -P)/tools/ci_wine_input.sources"
fi
readonly source_list
# Siglus Oracle retains its existing image mirror transport, retry count and
# per-request timeout; only the complete signed plan and phase bounds change.
apt_retries=1 apt_transport_timeout=20
if [[ "$profile" == siglus-oracle ]]; then
  apt_retries=2 apt_transport_timeout=45
fi
readonly apt_retries apt_transport_timeout
readonly -a apt_sources=(
  -o Dir::Etc::sourcelist="$source_list"
  -o Dir::Etc::sourceparts=-
  -o Acquire::AllowInsecureRepositories=false
  -o Acquire::AllowWeakRepositories=false
  -o APT::Get::AllowUnauthenticated=false
  -o Acquire::Languages=none
  -o Acquire::Retries="$apt_retries"
  -o Acquire::http::Timeout="$apt_transport_timeout"
  -o Acquire::https::Timeout="$apt_transport_timeout"
)
case "$profile" in
  synthetic)
    readonly -a packages=(wine wine32:i386 gcc-mingw-w64-i686-win32 xvfb xauth x11-utils
      xdotool libx11-dev libgl1-mesa-dri libglx-mesa0)
    readonly work_prefix=urgal-wine32
    ;;
  copyarea)
    readonly wine_version=9.0~repack-4build3
    readonly -a packages=("wine=$wine_version" "wine32:i386=$wine_version" "libwine:i386=$wine_version"
      gcc-mingw-w64-i686-win32 xvfb xauth x11-utils xdotool libgl1-mesa-dri libglx-mesa0
      python3-pil python3-numpy libxtst6 libxres1 libx11-dev libxext-dev)
    readonly work_prefix=urgal-wine32-copyarea
    ;;
  wine-input)
    readonly wine_version=9.0~repack-4build3
    readonly -a packages=("wine=$wine_version" "wine32:i386=$wine_version" "libwine:i386=$wine_version"
      gcc-mingw-w64-i686-win32 xvfb xauth x11-utils xdotool libgl1-mesa-dri libglx-mesa0
      python3-pil python3-numpy libxtst6)
    readonly work_prefix=urgal-wine32-input
    ;;
  siglus-oracle)
    readonly -a packages=(build-essential cmake pkg-config libasound2-dev
      xvfb xauth libx11-6 libx11-xcb1 libxcb-dri3-0 libxcb-present0
      libxkbcommon-x11-0 libxkbcommon0
      libvulkan1 mesa-vulkan-drivers vulkan-tools
      libegl1 libgles2 libgl1-mesa-dri libglx-mesa0
      unzip curl fonts-dejavu-core ffmpeg)
    readonly work_prefix=urgal-siglus-oracle
    ;;
  runtime-mesa)
    readonly -a packages=(build-essential binutils cmake curl git patch python3 unzip
      xvfb xauth libgl1-mesa-dri libglx-mesa0 mesa-utils)
    readonly work_prefix=urgal-runtime-mesa
    ;;
  rgb565)
    readonly -a packages=(build-essential libx11-dev xvfb xauth x11-utils)
    readonly work_prefix=urgal-rgb565-apt
    ;;
  *) echo 'Invalid public APT package profile.' >&2; exit 2 ;;
esac
readonly helper=tools/ci_signed_apt_cache.py
# Retain the existing Wine budgets and marker names. Mesa had a genuine
# successful 226s package transfer on a slow mirror; allow bounded longer
# acquisition without turning that success into an artificial failure.
case "$profile" in
  siglus-oracle)
    # Hosted #2256 media metadata took 60s and remaining package bytes took
    # 488s. Keep a bounded substantial margin inside its original 30m job.
    readonly metadata_budget=180 plan_budget=30 restore_budget=30 download_seconds=720 install_budget=180 phase_prefix=SIGLUS_ORACLE_APT
    ;;
  runtime-mesa)
    readonly metadata_budget=90 plan_budget=30 restore_budget=30 download_seconds=360 install_budget=180 phase_prefix=RUNTIME_MESA_APT
    ;;
  rgb565)
    readonly metadata_budget=60 plan_budget=20 restore_budget=20 download_seconds=40 install_budget=40 phase_prefix=RGB565_APT
    ;;
  wine-input)
    # Retain the old 70s metadata and aggregate 2x115s download budget;
    # do not interrupt progressing requests to restart them.
    readonly metadata_budget=70 plan_budget=30 restore_budget=30 download_seconds=230 install_budget=180 phase_prefix=WINE_INPUT_APT
    ;;
  *)
    readonly metadata_budget=90 plan_budget=30 restore_budget=30 download_seconds=180 install_budget=180 phase_prefix=WINE_APT
    ;;
esac

bounded() {
  local phase="$1" seconds="$2" status
  shift 2
  printf '%s_PHASE=%s START budget_s=%s\n' "$phase_prefix" "$phase" "$seconds" >&2
  if sudo timeout --kill-after=5s "${seconds}s" "$@"; then
    printf '%s_PHASE=%s PASS\n' "$phase_prefix" "$phase" >&2
  else
    status=$?
    printf '%s_PHASE=%s FAIL status=%s\n' "$phase_prefix" "$phase" "$status" >&2
    return "$status"
  fi
}

validate_work() {
  [[ "$1" =~ ^/var/cache/apt/${work_prefix}\.[A-Za-z0-9]{8}$ && -d "$1" && ! -L "$1" && "$(stat -c %u -- "$1")" == 0 ]]
}

cleanup_work() {
  if validate_work "$1"; then sudo rm -rf -- "$1"; fi
}

case "${1:-}" in
  plan)
    [[ -n "${GITHUB_OUTPUT:-}" ]]
    test -s "$source_list"
    if [[ "$profile" == wine-input ]]; then
      echo 'WINE_INPUT_APT_SOURCE=CANONICAL_NOBLE_DIRECT' >&2
    elif [[ "$profile" == copyarea ]]; then
      echo 'WINE_APT_SOURCE=CANONICAL_NOBLE_DIRECT' >&2
    fi
    if [[ "$profile" == synthetic || "$profile" == copyarea || "$profile" == wine-input ]]; then
      bounded architecture 15 dpkg --add-architecture i386
    fi
    if [[ "$profile" == rgb565 || "$profile" == wine-input ]]; then
      # A failed fresh metadata update must never fall through to the plan.
      # Allow a progressing update to use the profile's existing full budget.
      # Only a real apt acquisition error may start a fresh authenticated
      # update with the remaining time; the outer deadline governs both.
      bounded metadata "$metadata_budget" bash -c '
        prefix="$1"
        shift
        if "$@"; then
          printf "%s_METADATA=FIRST_PASS\n" "$prefix" >&2
          exit 0
        else
          status=$?
        fi
        printf "%s_METADATA=FIRST_FAIL status=%s\n" "$prefix" "$status" >&2
        case "$status" in
          100) ;;
          *) exit "$status" ;;
        esac
        printf "%s_METADATA=RETRY_FRESH\n" "$prefix" >&2
        exec "$@"
      ' signed-metadata "$phase_prefix" apt-get "${apt_sources[@]}" \
        -o Acquire::Retries=0 -o Acquire::http::Timeout=10 -o Acquire::https::Timeout=10 \
        -o APT::Update::Error-Mode=any update -q
    elif [[ "$profile" == siglus-oracle ]]; then
      bounded metadata "$metadata_budget" apt-get "${apt_sources[@]}" -o APT::Update::Error-Mode=any update -q
    elif [[ "$profile" == copyarea ]]; then
      bounded metadata "$metadata_budget" apt-get "${apt_sources[@]}" -o APT::Update::Error-Mode=any update -q
    else
      bounded metadata "$metadata_budget" apt-get "${apt_sources[@]}" -o APT::Update::Error-Mode=any update -qq
    fi
    work="$(sudo mktemp -d -- "/var/cache/apt/${work_prefix}.XXXXXXXX")"
    validate_work "$work"
    trap 'cleanup_work "$work"' EXIT
    sudo chmod 0755 "$work"
    sudo install -d -m 0755 "$work/archives"
    sudo install -d -o _apt -g root -m 0700 "$work/archives/partial"
    qualified=false
    fingerprint=''
    # The fresh, empty archive makes the full current package URI plan exact.
    # An unsupported plan only disables cache; signed APT still decides install.
    if bounded plan "$plan_budget" env LC_ALL=C apt-get "${apt_sources[@]}" \
        -o Dir::Cache::Archives="$work/archives/" -o Acquire::ForceHash=SHA256 \
        --print-uris install -y --no-install-recommends "${packages[@]}" \
        | sudo tee "$work/plan" >/dev/null \
        && fingerprint="$(sudo /usr/bin/python3 -I "$helper" fingerprint "$work/plan")" \
        && [[ "$fingerprint" =~ ^[0-9a-f]{64}$ ]]; then
      qualified=true
    else
      fingerprint=''
      echo 'WINE_APT_CACHE=NO_QUALIFIED_PLAN; use current signed Ubuntu acquisition.' >&2
    fi
    printf 'work=%s\nqualified=%s\nfingerprint=%s\n' "$work" "$qualified" "$fingerprint" >> "$GITHUB_OUTPUT"
    trap - EXIT # The next step owns this public temporary directory.
    ;;
  install)
    [[ -n "${GITHUB_OUTPUT:-}" ]]
    work="${WINE_APT_WORK:?missing Wine APT work directory}"
    validate_work "$work"
    trap 'cleanup_work "$work"' EXIT
    if [[ "$profile" == wine-input || "$profile" == copyarea ]]; then test -s "$source_list"; fi
    case "${WINE_APT_QUALIFIED:?missing Wine APT plan receipt}" in
      true)
        # A cache can miss, contain obsolete bytes or fail transport. Every
        # restored package is copied only if the current signed plan matches.
        if ! bounded cache_restore "$restore_budget" /usr/bin/python3 -I "$helper" restore \
            "$work/plan" "$work/archives" "${WINE_APT_CACHE_DIR:?}"; then
          echo 'WINE_APT_CACHE=RESTORE_REFUSED; acquire missing bytes with signed APT.' >&2
        fi
        ;;
      false) ;;
      *) echo 'Invalid Wine APT plan receipt.' >&2; exit 2 ;;
    esac
    # Separately bound actual network acquisition and local dpkg installation.
    # Keep all original packages and normal signed APT dependency resolution.
    options=(-o Dir::Cache::Archives="$work/archives/" -o APT::Keep-Downloaded-Packages=true)
    bounded download "$download_seconds" apt-get "${apt_sources[@]}" "${options[@]}" \
      install --download-only -y --no-install-recommends "${packages[@]}"
    bounded install "$install_budget" apt-get "${apt_sources[@]}" "${options[@]}" \
      install --no-download -y --no-install-recommends "${packages[@]}"
    if [[ "$profile" == synthetic || "$profile" == copyarea || "$profile" == wine-input ]]; then
      test "$(dpkg-query -W -f='${Architecture}:${db:Status-Abbrev}' wine32:i386)" = 'i386:ii '
    fi
    if [[ "$profile" == copyarea || "$profile" == wine-input ]]; then
      for package in wine wine32:i386 libwine:i386; do
        test "$(dpkg-query -W -f='${db:Status-Abbrev}:${Version}' "$package")" = "ii :$wine_version"
      done
    fi
    if [[ "$WINE_APT_QUALIFIED" == true && "${WINE_APT_SEED:-false}" == true ]]; then
      # Separate output directory, never write back to an untrusted restore.
      seed="${WINE_APT_SEED_DIR:?}"
      if mkdir -m 0755 -- "$seed" && /usr/bin/python3 -I "$helper" export \
          "$work/plan" "$work/archives" "$seed"; then
        printf 'cache_ready=true\n' >> "$GITHUB_OUTPUT"
      else
        echo 'WINE_APT_CACHE=SEED_INCOMPLETE; no cache publication.' >&2
      fi
    fi
    ;;
  *) echo 'usage: ci_wine32_apt.sh {plan|install} [synthetic|copyarea|wine-input|runtime-mesa|rgb565|siglus-oracle]' >&2; exit 2 ;;
esac
