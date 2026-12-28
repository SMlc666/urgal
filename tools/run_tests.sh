#!/usr/bin/env bash
# Private, real-resource verification. Public CI uses run_urgal_asset_free_ci.sh.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
godot="$(realpath -- "$(command -v -- "${1:-godot}")")"
resources="${2:-${URGAL_SR_DIR:-${KOGADO_SR_DIR:-}}}"
if [[ ! -d "$resources" || ! -r "$resources/Script.pak" ]]; then
    printf 'Usage: %s [godot] /path/to/your/SR (or set URGAL_SR_DIR)\n' "$0" >&2
    exit 2
fi
resources="$(cd -- "$resources" && pwd -P)"
case "$resources/" in
    "$root/"*) echo 'Keep original game files outside the checkout.' >&2; exit 2 ;;
esac
env -u URGAL_SR_DIR -u KOGADO_SR_DIR bash "$root/tools/asset_free_ci_guard.sh" --after-build
export URGAL_SR_DIR="$resources" KOGADO_SR_DIR="$resources"

run="$(mktemp -d -- "${TMPDIR:-/tmp}/urgal-private-tests.XXXXXXXX")"
trap 'rm -rf -- "$run"' EXIT
export HOME="$run/home" XDG_CONFIG_HOME="$run/config" XDG_CACHE_HOME="$run/cache"
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME"
if [[ ! -f "$root/.godot/global_script_class_cache.cfg" ]]; then
    export XDG_DATA_HOME="$run/import-data"
    mkdir -p "$XDG_DATA_HOME"
    timeout 120 "$godot" --headless --audio-driver Dummy --editor --path "$root" --quit > "$run/import.log" 2>&1 || {
        cat "$run/import.log" >&2
        exit 1
    }
fi
if [[ ! -f "$root/native/bin/linux/liburgal_native.so" ]]; then
    bash "$root/native/build_linux.sh"
fi

tests=(
    tests/test_core_contracts.gd
    tests/test_urgal_pcm_generator_sink.gd
    tests/test_gdext_hy_codec.gd
    tests/test_multi_engine_registry.gd
    tests/test_kogado_hy_avg.gd
    tests/test_kogado_hy_musicu.gd
    tests/test_sr01_all_185_scripts.gd
    tests/test_hy_resume_live.gd
    tests/test_hy_single_save_live.gd
    tests/test_hy_portable_save.gd
    tests/test_hy_external_call_live.gd
    tests/test_hy_map_live.gd
    tests/test_hy_map_menu.gd
    tests/test_hy_dfm_save_menu.gd
    tests/test_hy_dfm_musicu.gd
    tests/test_hy_save_scrollbar.gd
    tests/test_hy_first_rhythm_live.gd
    tests/test_hy_map_routes_live.gd
)
for file in "$root"/tests/kogado_hy/test_*.gd; do
    tests+=("${file#"$root/"}")
done
failed=0
for test in "${tests[@]}"; do
    name="${test##*/}"
    export XDG_DATA_HOME="$run/${name%.gd}-data"
    mkdir -p "$XDG_DATA_HOME"
    log="$run/$name.log"
    if timeout --kill-after=5s 90 "$godot" --headless --audio-driver Dummy --path "$root" --script "res://$test" >"$log" 2>&1 &&
       ! grep -Eiq 'SCRIPT ERROR:|Parse Error:|Failed to load script' "$log" &&
       { [[ "$test" != tests/test_hy_single_save_live.gd ]] || grep -q '^PASS hy_single_save_live:' "$log"; } &&
       { [[ "$test" != tests/test_hy_portable_save.gd ]] || grep -q '^PASS hy_portable_save:' "$log"; }; then
        printf '[PASS] %s\n' "$test"
    else
        printf '[FAIL] %s\n' "$test" >&2
        cat "$log" >&2
        failed=1
    fi
done
exit "$failed"
