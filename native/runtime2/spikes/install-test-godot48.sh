#!/usr/bin/env bash
set -euo pipefail

# Independent test-only old-source arithmetic/pixel oracle, not a production
# dependency. Preserve the existing CI Godot4.7 installer and checks.
[[ "$(uname -m)" == x86_64 ]]
readonly archive_name="Godot_v4.8-stable_linux.x86_64.zip"
# Official GitHub release 4.8-stable asset digest (sha256).
readonly archive_sha256="df6cc1aa1dab73ae61bfe9607a4cbcd8e9d8312f1c2792bc7234c2c3bb3b8893"
readonly download_url="https://downloads.godotengine.org/?version=4.8&flavor=stable&slug=linux.x86_64.zip&platform=linux.64"
readonly expected_version="4.8.stable.official.6b1d9928d"
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
repo_root="$(git -C "$script_dir" rev-parse --show-toplevel)"
repo_root="$(cd "$repo_root" && pwd -P)"
install_root="$(realpath -m -- "${URGAL_TEST_GODOT48_INSTALL_ROOT:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}/urgal-test-godot-4.8}")"
case "$install_root/" in
  "$repo_root/"*) echo "Godot test install must be outside checkout" >&2; exit 2 ;;
esac
mkdir -p "$install_root"
archive="$install_root/$archive_name"
if [[ ! -f "$archive" ]]; then
  scratch="$(mktemp -- "$install_root/archive.partial.XXXXXXXX")"
  trap 'rm -f -- "$scratch"' EXIT
  curl --fail --location --show-error --retry 2 --max-time 150 --output "$scratch" "$download_url"
  printf '%s  %s\n' "$archive_sha256" "$scratch" | sha256sum --check --status
  mv -- "$scratch" "$archive"
  trap - EXIT
fi
printf '%s  %s\n' "$archive_sha256" "$archive" | sha256sum --check --status
unzip -oq "$archive" -d "$install_root"
bin="$install_root/Godot_v4.8-stable_linux.x86_64"
chmod 755 "$bin"
[[ "$("$bin" --version)" == "$expected_version" ]]
if [[ -n "${GITHUB_ENV:-}" ]]; then
  printf 'GODOT48_BIN=%s\n' "$bin" >> "$GITHUB_ENV"
fi
printf 'GODOT48_BIN=%s\n' "$bin"
printf 'Installed official Godot 4.8 (%s), SHA-256 verified.\n' "$expected_version"
