#!/usr/bin/env bash
set -euo pipefail
PORT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
REPO_ROOT="$(cd "$PORT_DIR/.." && pwd)"
GODOT_BIN="${1:-godot}"

TMP_SCAN="$(mktemp -d)"
trap 'rm -rf "$TMP_SCAN"' EXIT

echo "=== Verifying entis-gls-godot Urgal Architecture Alignment ==="
bash "$PORT_DIR/tests/asset_free_checkout_guard.sh" "$REPO_ROOT" "$TMP_SCAN"

echo "--- Running res://tests/urgal_contract_smoke.gd ---"
timeout 30 "$GODOT_BIN" --headless --audio-driver Dummy --path "$PORT_DIR" --script res://tests/urgal_contract_smoke.gd

echo "=== [100% PASS] entis-gls-godot Urgal Alignment Verified! ==="
