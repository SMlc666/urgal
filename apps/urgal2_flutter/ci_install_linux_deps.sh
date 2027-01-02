#!/usr/bin/env bash
# Official Ubuntu hosted Linux dependencies; no third-party/untrusted APT source.
set -euo pipefail
[[ "${RUNNER_OS:-}" == Linux ]]
source /etc/os-release
[[ "$ID" == ubuntu && "$VERSION_ID" == 24.04 ]]
# Use the same explicit signed Noble archive/security configuration as the
# Wine-input profile, instead of the runner's mirror-list indirection.
source_list="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)/tools/ci_wine_input.sources"
test -s "$source_list"
readonly source_list
printf 'FLUTTER_LINUX_APT_SOURCE=CANONICAL_NOBLE_DIRECT\n' >&2
apt_options=(
  -o Dir::Etc::sourcelist="$source_list"
  -o Dir::Etc::sourceparts=-
  -o Acquire::AllowInsecureRepositories=false
  -o Acquire::AllowWeakRepositories=false
  -o APT::Get::AllowUnauthenticated=false
  -o Acquire::Languages=none
  -o Acquire::Retries=2
  -o Acquire::http::Timeout=45
  -o Acquire::https::Timeout=45
)
sudo timeout --kill-after=5s 180s apt-get "${apt_options[@]}" -o APT::Update::Error-Mode=any update
sudo timeout --kill-after=5s 360s apt-get "${apt_options[@]}" install --no-install-recommends -y \
  build-essential clang libclang-dev cmake ninja-build pkg-config libgtk-3-dev liblzma-dev \
  mesa-vulkan-drivers libgl1-mesa-dri libegl1 libegl-mesa0 libgles2 libx11-6 libxkbcommon-x11-0 \
  xvfb xauth xdotool x11-apps x11-utils openbox fonts-noto-cjk fontconfig gsettings-desktop-schemas gdb
# The direct Ethornell fixture must not depend on an ambient runner font cache.
fc-match -f '%{family}\n' 'Noto Sans CJK JP' | grep -Fx 'Noto Sans CJK JP'
# Flutter's pinned GTK embedder reads this exact desktop interface schema.
gsettings list-schemas | grep -Fx 'org.gnome.desktop.interface'
