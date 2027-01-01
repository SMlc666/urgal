#!/usr/bin/env bash
# Official Ubuntu hosted Linux dependencies; no third-party/untrusted APT source.
set -euo pipefail
[[ "${RUNNER_OS:-}" == Linux ]]
source /etc/os-release
[[ "$ID" == ubuntu && "$VERSION_ID" == 24.04 ]]
apt_options=(
  -o Dir::Etc::sourcelist=/etc/apt/sources.list.d/ubuntu.sources
  -o Dir::Etc::sourceparts=-
  -o Acquire::AllowInsecureRepositories=false
  -o Acquire::AllowWeakRepositories=false
  -o APT::Get::AllowUnauthenticated=false
  -o Acquire::Languages=none
)
sudo timeout --kill-after=5s 180s apt-get "${apt_options[@]}" -o APT::Update::Error-Mode=any update
sudo timeout --kill-after=5s 240s apt-get "${apt_options[@]}" install --no-install-recommends -y \
  build-essential clang libclang-dev cmake ninja-build pkg-config libgtk-3-dev liblzma-dev \
  mesa-vulkan-drivers libgl1-mesa-dri libegl1 libegl-mesa0 libgles2 libx11-6 libxkbcommon-x11-0 \
  xvfb xauth xdotool x11-apps x11-utils openbox
