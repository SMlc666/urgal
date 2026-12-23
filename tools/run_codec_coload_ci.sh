#!/usr/bin/env bash
# Asset-free native integration of both real Linux GDExtensions.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$root"
godot="$(realpath -- "$(command -v -- "${1:-godot}")")"
unset LD_PRELOAD URGAL_SR_DIR KOGADO_SR_DIR YOSUGA_GAME_DIR
run="$(mktemp -d -- "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/urgal-coload.XXXXXXXX")"
extensions="$root/.godot/extension_list.cfg"
configure_tests=0
cleanup() {
    if ((configure_tests)); then
        if [[ -f "$run/original-extensions" ]]; then
            cp "$run/original-extensions" "$extensions"
        else
            rm -f -- "$extensions"
        fi
    fi
    rm -rf -- "$run"
}
trap cleanup EXIT
export HOME="$run/home" XDG_DATA_HOME="$run/data" XDG_CACHE_HOME="$run/cache" XDG_CONFIG_HOME="$run/config"
mkdir -p "$HOME" "$XDG_DATA_HOME" "$XDG_CACHE_HOME" "$XDG_CONFIG_HOME"
bash tools/asset_free_ci_guard.sh --after-build
codec=apps/entis/godot_port/tools/bin/linux/libyzk_codec.so
exported="$(nm -D --defined-only --format=posix "$codec" | awk '{print $1}')"
if [[ "$exported" != yzk_codec_init ]]; then
    echo 'Entis GDExtension exports more than its entry point; the two C++ runtimes may collide.' >&2
    exit 1
fi
python3 tools/prepare_entis_player.py --linux-codec
python3 tools/prepare_entis_player.py --linux-codec --check
if [[ ! -f .godot/global_script_class_cache.cfg || ! -e native/bin/linux/liburgal_native.so ]]; then
    timeout --kill-after=5s 120 "$godot" --headless --audio-driver Dummy --editor --path "$root" --quit
fi
if [[ ! -e native/bin/linux/liburgal_native.so ]]; then
    bash native/build_linux.sh
fi
[[ ! -f "$extensions" ]] || cp "$extensions" "$run/original-extensions"
configure_tests=1
urgal=res://urgal.gdextension
entis=res://engines/entis_gls/generated/tools/yzk_codec.gdextension
for first in "$entis" "$urgal"; do
    other="$urgal"
    [[ "$first" != "$urgal" ]] || other="$entis"
    printf '%s\n' "$first" "$other" > "$extensions"
    for suite in test_gdext_hy_codec test_entis_hosted_player; do
        log="$run/$suite.log"
        if ! timeout --kill-after=5s 60 "$godot" --headless --audio-driver Dummy --path "$root"             --script "res://tests/$suite.gd" >"$log" 2>&1 ||
            grep -Eiq 'SCRIPT ERROR:|Parse Error:|Failed to load script|Error loading GDExtension' "$log"; then
            cat "$log" >&2
            exit 1
        fi
        cat "$log"
        # A hosted player must not quit the entire tree with exit code 0.
        if [[ "$suite" == test_entis_hosted_player ]] && ! grep -q '^PASS entis_hosted_player:' "$log"; then
            echo 'Entis test exited before final teardown.' >&2
            exit 1
        fi
    done
    echo "PASS codec co-load: first=$first"
done

# The file-backed Entis channel needs the real codec for generated form
# textures. Keep it in this codec-enabled gate, not the extension-free suite.
URGAL_GENERATED_CHANNEL_GODOT="$godot" URGAL_ENTIS_INPUT_CODEC=1 PYTHONPATH="$root/tools/runtime_compare" \
    timeout --kill-after=5s 150s python3 -B -m unittest -v \
    test_compare.EntisGeneratedPortChannelTests.test_authored_input_port_keeps_live_title_and_modal_owners

# The same normal input factory must also follow a bounded independent
# semantic recording, without treating its end as full-game coverage.
URGAL_GENERATED_CHANNEL_GODOT="$godot" URGAL_ENTIS_INPUT_CODEC=1 PYTHONPATH="$root/tools/runtime_compare" \
    timeout --kill-after=5s 120s python3 -B -m unittest -v \
    test_compare.EntisGeneratedPortChannelTests.test_recorded_reference_drives_normal_entis_launcher

# The owned Start/continuation successors use real generated CSX, message
# projection and negative controls. Each test method has its own deadline:
# one cumulative 120s cap killed later layouts on a slower hosted runner.
# Discover every method so future regressions are not silently omitted.
export URGAL_GENERATED_CHANNEL_GODOT="$godot" URGAL_ENTIS_INPUT_CODEC=1 PYTHONPATH="$root/tools/runtime_compare"
story_methods="$(python3 -B -c 'import unittest; from test_compare import EntisGeneratedStorySuccessorTests as suite; print(*unittest.defaultTestLoader.getTestCaseNames(suite), sep="\n")')"
[[ -n "$story_methods" ]] || { echo 'No generated Entis story tests' >&2; exit 1; }
while IFS= read -r method; do
    timeout --kill-after=5s 240s python3 -B -m unittest -v "test_compare.EntisGeneratedStorySuccessorTests.$method"
done <<< "$story_methods"
