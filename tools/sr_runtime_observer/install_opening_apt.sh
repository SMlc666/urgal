#!/usr/bin/env bash
# Ubuntu 24.04 hosted real opening only. Never time out a dpkg install.
set -euo pipefail

profile=${1:-}
if (($# > 1)) || { (($# == 1)) && [[ "$profile" != "--with-title-monitor" && "$profile" != "--port-seed-graphical" ]]; }; then
  echo 'Opening dependencies: unsupported option.' >&2
  exit 2
fi
source_file=/etc/apt/sources.list.d/ubuntu.sources
sudo test -s "$source_file"
if [[ "$profile" != "--port-seed-graphical" ]]; then
  sudo dpkg --add-architecture i386
fi
apt_options=(
  -o "Dir::Etc::sourcelist=$source_file" -o Dir::Etc::sourceparts=-
  -o Acquire::Retries=2 -o Acquire::http::Timeout=30 -o Acquire::https::Timeout=30
  -o Acquire::AllowInsecureRepositories=false -o Acquire::AllowDowngradeToInsecureRepositories=false
  -o Acquire::AllowWeakRepositories=false -o APT::Get::AllowUnauthenticated=false
  -o Acquire::Check-Valid-Until=true -o Acquire::https::Verify-Peer=true -o Acquire::https::Verify-Host=true
)
packages=(
  wine wine32:i386 xvfb xauth x11-utils xdotool libx11-dev libxtst6 libxres1 libgl1-mesa-dri
  libglx-mesa0 libpulse0:i386 pulseaudio pulseaudio-utils
  fonts-noto-cjk locales python3-pil python3-numpy python3-venv
)
case "$profile" in
  --with-title-monitor) packages+=(libpulse-dev) ;;
  --port-seed-graphical)
    # No Wine/Pulse or foreign architecture. The fixture owns a disposable
    # Xvfb and software GL; it never launches the native role.
    packages=(xvfb xauth x11-utils xdotool libx11-6 libxtst6 libxres1
              libgl1-mesa-dri libglx-mesa0 fonts-noto-cjk python3-pil python3-numpy)
    ;;
esac
install=(-y --no-install-recommends "${packages[@]}")

echo 'Opening dependencies: refresh signed Ubuntu indexes.'
sudo timeout --kill-after=10s 90s apt-get "${apt_options[@]}" -o APT::Update::Error-Mode=any update -qq

apt_tmp=
cleanup() {
  if [[ -n "$apt_tmp" ]]; then sudo rm -rf -- "$apt_tmp"; fi
}

use_direct_archive() {
  local fallback_profile candidate
  fallback_profile=$(python3 -B "$(dirname -- "${BASH_SOURCE[0]}")/opening_apt_profile.py") || return $?
  candidate=$(sudo mktemp -d /tmp/urgal-opening-apt.XXXXXXXX) || return $?
  if [[ ! "$candidate" =~ ^/tmp/urgal-opening-apt\.[a-zA-Z0-9]{8}$ ]]; then return 2; fi
  apt_tmp=$candidate
  trap cleanup EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  # Both sources and index state are fresh and writable only by root/apt.
  printf '%s\n' "$fallback_profile" | sudo tee "$apt_tmp/ubuntu.sources" >/dev/null || return $?
  sudo chmod 0644 "$apt_tmp/ubuntu.sources" || return $?
  sudo mkdir -m 0755 -- "$apt_tmp/lists" || return $?
  sudo chmod 0755 "$apt_tmp" || return $?
  apt_options[1]="Dir::Etc::sourcelist=$apt_tmp/ubuntu.sources"
  apt_options+=(
    -o "Dir::State::lists=$apt_tmp/lists/"
    -o Acquire::http::AllowRedirect=false -o Acquire::https::AllowRedirect=false
  )
  echo 'Opening dependencies: refresh signed direct Ubuntu indexes for the second attempt.'
  sudo timeout --kill-after=10s 90s apt-get "${apt_options[@]}" -o APT::Update::Error-Mode=any update -qq
}

for attempt in 1 2; do
  echo "Opening dependencies: download attempt $attempt/2."
  download_budget=180s
  if [[ "$attempt" == 2 ]]; then download_budget=300s; fi
  if sudo timeout --kill-after=10s "$download_budget" apt-get "${apt_options[@]}" install --download-only "${install[@]}"; then
    break
  else
    status=$?
    case "$attempt:$status" in
      1:124|1:137)
        # A global deadline can land amid a healthy large transfer. Keep the
        # same signed lists and APT cache; do not guess that the mirror failed.
        echo 'Opening dependencies: acquisition deadline or interruption; retry with the same signed indexes and APT cache.'
        continue
        ;;
      1:100)
        if use_direct_archive; then continue; else status=$?; fi
        echo 'Opening dependencies: direct archive setup failed; no install attempted.' >&2
        exit "$status"
        ;;
      *) echo 'Opening dependencies: download failed; no install attempted.' >&2; exit "$status" ;;
    esac
  fi
done

echo 'Opening dependencies: install from acquired archives only.'
sudo apt-get "${apt_options[@]}" install --no-download "${install[@]}"
