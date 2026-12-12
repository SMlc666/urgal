#!/usr/bin/env bash
set -euo pipefail

# Install the exact official Godot 4.7 stable Linux x86_64 build used by CI.
# The archive and executable stay in runner temp, never in the Godot project.
if [[ "$(uname -m)" != "x86_64" ]]; then
  echo "This installer is for Linux x86_64 CI; got $(uname -m)." >&2
  exit 2
fi

readonly godot_version="4.7"
readonly archive_name="Godot_v4.7-stable_linux.x86_64.zip"
readonly archive_sha256="0b1a6c54c2c619c12e169fe9241edda4b81080b519451cec2984bf0d2c6cb73c"
readonly download_url="https://downloads.godotengine.org/?version=4.7&flavor=stable&slug=linux.x86_64.zip&platform=linux.64"
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
repo_root="$(git -C "$script_dir/../.." rev-parse --show-toplevel)"
repo_root="$(cd "$repo_root" && pwd -P)"
install_root="${YOSUGA_GODOT_INSTALL_ROOT:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}/yzk2godot-godot-${godot_version}}"
install_root="$(realpath -m -- "$install_root")"
case "$install_root/" in
  "$repo_root/"*)
    echo "Godot install root must be outside the checkout: $install_root" >&2
    exit 2
    ;;
esac
mkdir -p "$install_root"
archive_path="$install_root/$archive_name"

if [[ ! -f "$archive_path" ]]; then
  curl --fail --location --show-error --retry 3 --output "$archive_path" "$download_url"
fi
printf '%s  %s\n' "$archive_sha256" "$archive_path" | sha256sum --check --status || {
  echo "Official Godot $godot_version archive SHA-256 mismatch: $archive_path" >&2
  exit 1
}

unzip -oq "$archive_path" -d "$install_root"
godot_bin="$install_root/Godot_v4.7-stable_linux.x86_64"
chmod 755 "$godot_bin"
version_output="$("$godot_bin" --version)"
if [[ "$version_output" != 4.7.stable.official* ]]; then
  echo "Expected official Godot 4.7 stable, got: $version_output" >&2
  exit 1
fi

if [[ -n "${GITHUB_ENV:-}" ]]; then
  printf 'GODOT_BIN=%s\n' "$godot_bin" >> "$GITHUB_ENV"
fi
printf 'GODOT_BIN=%s\n' "$godot_bin"
printf 'Installed Godot %s (%s), SHA-256 verified.\n' "$godot_version" "$version_output"
