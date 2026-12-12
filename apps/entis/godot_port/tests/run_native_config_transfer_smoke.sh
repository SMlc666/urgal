#!/usr/bin/env bash
set -euo pipefail
if [[ $# -ne 2 ]]; then
  echo "Usage: $0 /absolute/read-only-original-config.dat /absolute/original-game-directory" >&2
  exit 2
fi
APP="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
NATIVE="$(realpath -e -- "$1")"
GAME="$(realpath -e -- "$2")"
GODOT_BIN="${GODOT_BIN:-godot}"
ROOT="$(mktemp -d)"
trap 'rm -rf -- "$ROOT"' EXIT
export XDG_DATA_HOME="$ROOT/data" XDG_CONFIG_HOME="$ROOT/config" XDG_CACHE_HOME="$ROOT/cache"
mkdir -p "$XDG_DATA_HOME" "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME"
hash_native="$(sha256sum "$NATIVE")"
profile='user://test_saves/native_config_transfer'
save="$XDG_DATA_HOME/godot/app_userdata/EntisGLS Godot Runtime/test_saves/native_config_transfer"
run() { timeout 120 "$GODOT_BIN" --headless --audio-driver Dummy --path "$APP" "$@"; }
transfer() { run --script res://tools/transfer_native_config.gd -- "$@"; }
expect_failure() {
  if transfer "$@" > "$ROOT/expected-failure.log" 2>&1; then
    echo "FAIL unexpected success: $*" >&2
    exit 1
  fi
  grep -q '^FAIL ' "$ROOT/expected-failure.log"
}
transfer import "$NATIVE" "$ROOT/imported"
import_before="$(sha256sum "$ROOT/imported/config.dat")"
expect_failure import "$NATIVE" "$ROOT/imported"
test "$import_before" = "$(sha256sum "$ROOT/imported/config.dat")"
ln -s "$ROOT/imported" "$ROOT/symlink"
expect_failure import "$NATIVE" "$ROOT/symlink"
test "$import_before" = "$(sha256sum "$ROOT/imported/config.dat")"
printf 'malformed\n' > "$ROOT/corrupt.dat"
expect_failure import "$ROOT/corrupt.dat" "$ROOT/bad-import"
test ! -e "$ROOT/bad-import"
expect_failure export "$NATIVE" "$ROOT/wrong-format"
test ! -e "$ROOT/wrong-format"
python3 - "$ROOT/imported/config.dat" "$ROOT/out-of-range.dat" <<'PY'
import json, sys
with open(sys.argv[1]) as f:
    data = json.load(f)
data["payload"]["fields"]["volBgm"] = 2.0
with open(sys.argv[2], "w") as f:
    json.dump(data, f)
PY
expect_failure export "$ROOT/out-of-range.dat" "$ROOT/bad-export"
test ! -e "$ROOT/bad-export"
mkdir -p "$save"
cp -- "$ROOT/imported/config.dat" "$save/config.dat"
# This sample's original BGM was 128/256. Choose a markedly different value.
for op in edit reopen; do
  if ! run --script res://tests/native_config_profile_smoke.gd -- "$op" "$GAME" "$profile" 96 > "$ROOT/$op.log" 2>&1; then
    grep -E '^(FAIL|SCRIPT ERROR)' "$ROOT/$op.log" >&2 || true
    exit 1
  fi
  grep -E '^PASS CONFIG_UI_' "$ROOT/$op.log"
done
edit_pid="$(grep -o 'pid=[0-9]*' "$ROOT/edit.log" | head -1)"
reopen_pid="$(grep -o 'pid=[0-9]*' "$ROOT/reopen.log" | head -1)"
test -n "$edit_pid" && test -n "$reopen_pid" && test "$edit_pid" != "$reopen_pid"
transfer export "$save/config.dat" "$ROOT/exported"
transfer import "$ROOT/exported/config.dat" "$ROOT/reimported"
cmp "$save/config.dat" "$ROOT/reimported/config.dat"
test "$hash_native" = "$(sha256sum "$NATIVE")"
echo 'PASS native settings transfer: two cold port processes, round-trip graph, corrupt and pre-existing destination checks'
