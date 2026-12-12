#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GODOT_BIN="${1:-godot}"

echo "=== Running Urgal Full Regression Suite ==="
"$ROOT/tools/asset_free_ci_guard.sh"

for t in \
    res://tests/test_core_contracts.gd \
    res://tests/test_gdext_hy_codec.gd \
    res://tests/test_kogado_hy_avg.gd \
    res://tests/test_kogado_hy_musicu.gd \
    res://tests/test_multi_engine_registry.gd \
    res://tests/test_sr01_all_185_scripts.gd; do
    echo "--- Running $t ---"
    timeout 30 "$GODOT_BIN" --headless --audio-driver Dummy --path "$ROOT" --script "$t"
done

echo "=== [100% PASS] All Urgal Godot 4.7 Headless Tests Passed! ==="
