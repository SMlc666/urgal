#!/usr/bin/env bash
# Fail-closed checkout scan shared by asset-free Godot test lanes.
set -euo pipefail

if (($# != 2)); then
  echo "Usage: asset_free_checkout_guard.sh CHECKOUT SCAN_ROOT" >&2
  exit 2
fi
checkout_input="$1"
scan_root_input="$2"
if [[ -n "${YOSUGA_GAME_DIR:-}" ]]; then
  echo "YOSUGA_GAME_DIR must be empty for asset-free CI." >&2
  exit 2
fi

if ! checkout="$(realpath -e -- "$checkout_input")" || [[ ! -d "$checkout" ]]; then
  echo "Unable to canonicalize the asset-free checkout." >&2
  exit 2
fi
if ! scan_root="$(realpath -e -- "$scan_root_input")" || [[ ! -d "$scan_root" ]]; then
  echo "Unable to canonicalize the asset-guard temporary directory." >&2
  exit 2
fi
case "$scan_root/" in
  "$checkout/"*)
    echo "Asset-guard temporary directory must be outside the checkout: $scan_root" >&2
    exit 2
    ;;
esac

scan_output=""
if ! scan_output="$(mktemp --tmpdir="$scan_root" yzk-tone-pixel-guard.XXXXXX)"; then
  echo "Unable to create the asset-guard scan file outside the checkout." >&2
  exit 2
fi
cleanup() {
  if [[ -n "$scan_output" ]]; then
    rm -f -- "$scan_output" || return 1
  fi
}
trap cleanup EXIT

if ! find "$checkout" -path "$checkout/.git" -prune -o \
  \( -type f -o -type l \) \
  \( -iname '*.noa' -o -iname '*.csx' -o -iname '*.mei' -o -iname '*.eri' -o -iname '*.mio' \) \
  -print0 > "$scan_output"; then
  echo "Failed to scan the checkout for protected game resources." >&2
  exit 1
fi
mapfile -d '' -t protected_files < "$scan_output"
if ((${#protected_files[@]})); then
  printf 'Refusing asset-free tests; protected game resource file(s) found in checkout:\n' >&2
  printf '  %s\n' "${protected_files[@]}" >&2
  exit 1
fi

if ! find "$checkout" -path "$checkout/.git" -prune -o -type l -print0 > "$scan_output"; then
  echo "Failed to scan the checkout for symlinks." >&2
  exit 1
fi
mapfile -d '' -t checkout_symlinks < "$scan_output"
if ((${#checkout_symlinks[@]})); then
  printf 'Refusing asset-free tests; checkout symlinks could expose external resources:\n' >&2
  printf '  %s\n' "${checkout_symlinks[@]}" >&2
  exit 1
fi
