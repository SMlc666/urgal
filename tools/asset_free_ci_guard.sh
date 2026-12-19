#!/usr/bin/env bash
# Source checkout entry point for the shared Urgal/Entis asset-free policy.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
[[ -e "$root/.git" ]] || { echo "Asset-free CI requires a Git checkout." >&2; exit 2; }
exec "$root/apps/entis/godot_port/tests/asset_free_checkout_guard.sh" \
    "$@" "$root" "${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
