#!/usr/bin/env bash
set -euo pipefail
URGAL_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC_ADDON="$URGAL_ROOT/addons/urgal_core"

for target in "$@"; do
    mkdir -p "$target/addons"
    rm -rf "$target/addons/urgal_core"
    cp -a "$SRC_ADDON" "$target/addons/urgal_core"
    # Remove any legacy core/ duplicates if present
    rm -rf "$target/core/"{vfs,encoding,audio,render,input,save,engine} 2>/dev/null || true
    echo "[SYNC] Synced addons/urgal_core -> $target/addons/urgal_core"
done
