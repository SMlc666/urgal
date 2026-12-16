#!/usr/bin/env bash
# Ubuntu 24.04 hosted real opening only. Never time out a dpkg install.
set -euo pipefail

if (($# > 1)) || { (($# == 1)) && [[ "$1" != "--with-title-monitor" ]]; }; then
  echo 'Opening dependencies: unsupported option.' >&2
  exit 2
fi
source_file=/etc/apt/sources.list.d/ubuntu.sources
sudo test -s "$source_file"
sudo dpkg --add-architecture i386
apt_options=(
  -o "Dir::Etc::sourcelist=$source_file" -o Dir::Etc::sourceparts=-
  -o Acquire::Retries=2 -o Acquire::http::Timeout=30 -o Acquire::https::Timeout=30
)
packages=(
  wine wine32:i386 xvfb xauth x11-utils xdotool libx11-dev libxtst6 libxres1 libgl1-mesa-dri
  libglx-mesa0 libpulse0:i386 pulseaudio pulseaudio-utils
  fonts-noto-cjk locales python3-pil python3-numpy python3-venv
)
if (($#)); then packages+=(libpulse-dev); fi
install=(-y --no-install-recommends "${packages[@]}")

echo 'Opening dependencies: refresh signed Ubuntu indexes.'
sudo timeout --kill-after=10s 90s apt-get "${apt_options[@]}" -o APT::Update::Error-Mode=any update -qq

for attempt in 1 2; do
  echo "Opening dependencies: download attempt $attempt/2."
  if sudo timeout --kill-after=10s 180s apt-get "${apt_options[@]}" install --download-only "${install[@]}"; then
    break
  else
    status=$?
    # apt's failure or GNU timeout's expiry/kill can leave valid cached
    # archives. Retry the exact acquisition once; apt rechecks integrity.
    case "$attempt:$status" in
      1:100|1:124|1:137) continue ;;
      *) echo 'Opening dependencies: download failed; no install attempted.' >&2; exit "$status" ;;
    esac
  fi
done

echo 'Opening dependencies: install from acquired archives only.'
sudo apt-get "${apt_options[@]}" install --no-download "${install[@]}"
