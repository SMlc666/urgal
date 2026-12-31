#!/usr/bin/env bash
# Asset-free native integration of both real Linux GDExtensions.
set -euo pipefail
if [[ $# -gt 2 || ( -n "${2:-}" && "${2:-}" != --require-entis-story-framebuffer ) ]]; then
    echo 'usage: run_codec_coload_ci.sh [godot] [--require-entis-story-framebuffer]' >&2
    exit 2
fi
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

# The ordinary Title font chooser must reproject already retained authored
# message glyphs without rebuilding unchanged runs on a later append.
font_profile_log="$run/entis-retained-font-profile.log"
if ! timeout --kill-after=5s 60s "$godot" --headless --audio-driver Dummy --path "$root" \
        --script res://tests/test_entis_retained_font_profile.gd >"$font_profile_log" 2>&1 ||
    grep -Eiq 'SCRIPT ERROR:|Parse Error:|Failed to load script|Error loading GDExtension' "$font_profile_log" ||
    ! grep -Fxq 'PASS entis_retained_font_profile: actual Title font confirmation, retained layout and unchanged append' "$font_profile_log"; then
    cat "$font_profile_log" >&2
    exit 1
fi
cat "$font_profile_log"

# Sibling forms can replace one another within one ordinary publication.
# Check actual authored focus and physical command receipt, not modal names.
modal_focus_log="$run/entis-modal-focus-replacement.log"
if ! timeout --kill-after=5s 60s "$godot" --headless --audio-driver Dummy --path "$root" \
        --script res://tests/test_entis_modal_focus_replacement.gd >"$modal_focus_log" 2>&1 ||
    grep -Eiq '^ERROR:|SCRIPT ERROR:|Parse Error:|Failed to load script|Error loading GDExtension' "$modal_focus_log" ||
    ! grep -Fxq 'PASS entis_modal_focus_replacement: ordinary sibling/nested/root focus, explicit override and invalid bookmark controls' "$modal_focus_log"; then
    cat "$modal_focus_log" >&2
    exit 1
fi
cat "$modal_focus_log"

# Authoring a smaller scrollbar range is not a physical tracking action.
scroll_range_log="$run/entis-scroll-range-projection.log"
if ! timeout --kill-after=5s 60s "$godot" --headless --audio-driver Dummy --path "$root" \
        --script res://tests/test_entis_scroll_range_projection.gd >"$scroll_range_log" 2>&1 ||
    grep -Eiq '^ERROR:|SCRIPT ERROR:|Parse Error:|Failed to load script|Error loading GDExtension' "$scroll_range_log" ||
    ! grep -Fxq 'PASS entis_scroll_range_projection: authored range edits, model/readback/thumb identity and real tracking receipts' "$scroll_range_log"; then
    cat "$scroll_range_log" >&2
    exit 1
fi
cat "$scroll_range_log"

# Scroll tracking batches retain each distinct authored sender until consumed.
scroll_owner_log="$run/entis-scroll-command-owner.log"
if ! timeout --kill-after=5s 60s "$godot" --headless --audio-driver Dummy --path "$root" \
        --script res://tests/test_entis_scroll_command_owner.gd >"$scroll_owner_log" 2>&1 ||
    grep -Eiq '^ERROR:|SCRIPT ERROR:|Parse Error:|Failed to load script|Error loading GDExtension' "$scroll_owner_log" ||
    ! grep -Fxq 'PASS entis_scroll_command_owner: distinct same-ID tracking, actual ordered typed consumption, detach and reattach' "$scroll_owner_log"; then
    cat "$scroll_owner_log" >&2
    exit 1
fi
cat "$scroll_owner_log"

# Generated file-backed sprites use this same codec-enabled entry point.
# A plain passing exit without completing the restored animation is not enough.
bitmap_log="$run/entis-loaded-bitmap-owner.log"
if ! timeout --kill-after=5s 60s "$godot" --headless --audio-driver Dummy --path "$root" \
        --script res://tests/test_entis_loaded_bitmap_owner.gd >"$bitmap_log" 2>&1 ||
    grep -Eiq 'SCRIPT ERROR:|Parse Error:|Failed to load script|Error loading GDExtension' "$bitmap_log" ||
    ! grep -Fxq 'PASS entis_loaded_bitmap_owner: actual loaded reread, FillRect, DrawImage, projection, restored animation and uncached form batch' "$bitmap_log"; then
    cat "$bitmap_log" >&2
    exit 1
fi
cat "$bitmap_log"

# The file-backed Entis channel needs the real codec for generated form
# textures. Keep it in this codec-enabled gate, not the extension-free suite.
URGAL_GENERATED_CHANNEL_GODOT="$godot" URGAL_ENTIS_INPUT_CODEC=1 PYTHONPATH="$root/tools/runtime_compare" \
    timeout --kill-after=5s 150s python3 -B -m unittest -v \
    test_compare.EntisGeneratedPortChannelTests.test_authored_input_port_keeps_live_title_and_modal_owners

# Actual CreateSprite must not let an old decoded animation overwrite its
# new procedural surface. Invalid-size creation must preserve the old owner.
created_bitmap_log="$run/entis-created-bitmap-owner.log"
if ! timeout --kill-after=5s 60s "$godot" --headless --audio-driver Dummy --path "$root" \
        --script res://tests/test_entis_created_bitmap_owner.gd >"$created_bitmap_log" 2>&1 ||
    grep -Eiq '^ERROR:|SCRIPT ERROR:|Parse Error:|Failed to load script|Error loading GDExtension' "$created_bitmap_log" ||
    ! grep -Fxq 'PASS entis_created_bitmap_owner: actual procedural creation retires old source, animation, restore descriptor and failed-create control' "$created_bitmap_log"; then
    cat "$created_bitmap_log" >&2
    exit 1
fi
cat "$created_bitmap_log"

# The same normal input factory must also follow a bounded independent
# semantic recording, without treating its end as full-game coverage.
URGAL_GENERATED_CHANNEL_GODOT="$godot" URGAL_ENTIS_INPUT_CODEC=1 PYTHONPATH="$root/tools/runtime_compare" \
    timeout --kill-after=5s 120s python3 -B -m unittest -v \
    test_compare.EntisGeneratedPortChannelTests.test_recorded_reference_drives_normal_entis_launcher

# Named Config/Load checks use an independent deadline; keep the existing
# generic replay gate unchanged so slower hosted runners cannot starve it.
URGAL_GENERATED_CHANNEL_GODOT="$godot" URGAL_ENTIS_INPUT_CODEC=1 PYTHONPATH="$root/tools/runtime_compare" \
    timeout --kill-after=5s 120s python3 -B -m unittest -v \
    test_compare.EntisGeneratedPortChannelTests.test_recorded_named_modal_scope

# Real authored Resource pixel arrays and attached animation must share only
# their own authoritative private frame0 image and texture.
resource_frame_log="$run/entis-resource-frame0-owner.log"
if ! timeout --kill-after=5s 60s "$godot" --headless --audio-driver Dummy --path "$root" \
        --script res://tests/test_entis_resource_frame0_owner.gd >"$resource_frame_log" 2>&1 ||
    grep -Eiq 'SCRIPT ERROR:|Parse Error:|Failed to load script|Error loading GDExtension' "$resource_frame_log" ||
    ! grep -Fxq 'PASS entis_resource_frame0_owner: actual mutable Resource pixels, default/explicit DrawImage, attached animation and independent decode owners' "$resource_frame_log"; then
    cat "$resource_frame_log" >&2
    exit 1
fi
cat "$resource_frame_log"

# Authored Release must retire the saved source, unlike a temporary hide.
released_bitmap_log="$run/entis-released-bitmap-owner.log"
if ! timeout --kill-after=5s 60s "$godot" --headless --audio-driver Dummy --path "$root" \
        --script res://tests/test_entis_released_bitmap_owner.gd >"$released_bitmap_log" 2>&1 ||
    grep -Eiq 'SCRIPT ERROR:|Parse Error:|Failed to load script|Error loading GDExtension' "$released_bitmap_log" ||
    ! grep -Fxq 'PASS entis_released_bitmap_owner: actual Release, save/restore, hidden control and new resource load' "$released_bitmap_log"; then
    cat "$released_bitmap_log" >&2
    exit 1
fi
cat "$released_bitmap_log"

# Ordinary alpha mask canvas replacement must retire just the old bitmap owner.
alpha_canvas_log="$run/entis-alpha-canvas-owner.log"
if ! timeout --kill-after=5s 60s "$godot" --headless --audio-driver Dummy --path "$root" \
        --script res://tests/test_entis_alpha_canvas_owner.gd >"$alpha_canvas_log" 2>&1 ||
    grep -Eiq 'SCRIPT ERROR:|Parse Error:|Failed to load script|Error loading GDExtension' "$alpha_canvas_log" ||
    ! grep -Fxq 'PASS entis_alpha_canvas_owner: actual mask replacement, authored paint, animation, saved canvas and retained-base controls' "$alpha_canvas_log"; then
    cat "$alpha_canvas_log" >&2
    exit 1
fi
cat "$alpha_canvas_log"

# Authored mutable alpha resources must keep CPU and both mask bindings on
# the same exact private image/texture owner.
live_mask_log="$run/entis-live-alpha-mask-owner.log"
if ! timeout --kill-after=5s 60s "$godot" --headless --audio-driver Dummy --path "$root" \
        --script res://tests/test_entis_live_alpha_mask_owner.gd >"$live_mask_log" 2>&1 ||
    grep -Eiq 'SCRIPT ERROR:|Parse Error:|Failed to load script|Error loading GDExtension' "$live_mask_log" ||
    ! grep -Fxq 'PASS entis_live_alpha_mask_owner: authored Resource pixel mutations, CPU leaf/group alpha and projected owner identity' "$live_mask_log"; then
    cat "$live_mask_log" >&2
    exit 1
fi
cat "$live_mask_log"

# Actual rejected audio source replacement must preserve the previous
# independently owned sound and its ordinary playback/save controls.
sound_source_log="$run/entis-sound-source-replace.log"
if ! timeout --kill-after=5s 60s "$godot" --headless --audio-driver Dummy --path "$root" \
        --script res://tests/test_entis_sound_source_replace.gd >"$sound_source_log" 2>&1 ||
    grep -Eiq 'SCRIPT ERROR:|Parse Error:|Failed to load script|Error loading GDExtension' "$sound_source_log" ||
    ! grep -Fxq 'PASS entis_sound_source_replace: actual rejected decode, saved source, owned playback and later valid sound' "$sound_source_log"; then
    cat "$sound_source_log" >&2
    exit 1
fi
cat "$sound_source_log"

# Actual authored form art must survive Sprite graph save/load, using the
# same validated skin descriptor and crop rules as retained button artwork.
form_bitmap_log="$run/entis-form-bitmap-restore.log"
if ! timeout --kill-after=5s 60s "$godot" --headless --audio-driver Dummy --path "$root" \
        --script res://tests/test_entis_form_bitmap_restore.gd >"$form_bitmap_log" 2>&1 ||
    grep -Eiq 'SCRIPT ERROR:|Parse Error:|Failed to load script|Error loading GDExtension' "$form_bitmap_log" ||
    ! grep -Fxq 'PASS entis_form_bitmap_restore: actual authored form art, crop replacement, save/restore and source retirement' "$form_bitmap_log"; then
    cat "$form_bitmap_log" >&2
    exit 1
fi
cat "$form_bitmap_log"

# Actual authored names without (or disagreeing with) the loaded media
# suffix must preserve the verified image/sound kind across ordinary save/load.
media_kind_log="$run/entis-media-source-kind.log"
if ! timeout --kill-after=5s 60s "$godot" --headless --audio-driver Dummy --path "$root" \
        --script res://tests/test_entis_media_source_kind.gd >"$media_kind_log" 2>&1 ||
    grep -Eiq 'SCRIPT ERROR:|Parse Error:|Failed to load script|Error loading GDExtension' "$media_kind_log" ||
    ! grep -Fxq 'PASS entis_media_source_kind: authored media names, loaded kind and actual ordinary restore' "$media_kind_log"; then
    cat "$media_kind_log" >&2
    exit 1
fi
cat "$media_kind_log"

# Live discovered technical button identities use the same ordinary
# modal command route. Each generated right lane consumes actual GUI
# commands, including duplicate refusal and known comparison evidence.
for method in test_named_modal_discovered_buttons_consume_actual_command_fields \
              test_named_modal_duplicate_technical_identity_is_not_a_pointer_offer \
              test_named_modal_distinct_parent_instances_have_independent_pointer_offers \
              test_named_full_path_keeps_actual_command_difference_in_shared_explorer \
              test_named_path_glyph_keeps_actual_command_difference_in_shared_explorer \
              test_named_modal_command_difference_survives_shared_explorer; do
    URGAL_GENERATED_CHANNEL_GODOT="$godot" URGAL_ENTIS_INPUT_CODEC=1 PYTHONPATH="$root/tools/runtime_compare" \
        timeout --kill-after=5s 120s python3 -B -m unittest -v "test_compare.EntisGeneratedPortChannelTests.$method"
done

# A source replacement must not retain the prior frame's numeric identity.
# The independently generated colored pixels make save/restore observable.
animation_log="$run/entis-animation-source-identity.log"
if ! timeout --kill-after=5s 60s "$godot" --headless --audio-driver Dummy --path "$root" \
        --script res://tests/test_entis_animation_source_identity.gd >"$animation_log" 2>&1 ||
    grep -Eiq 'SCRIPT ERROR:|Parse Error:|Failed to load script|Error loading GDExtension' "$animation_log" ||
    ! grep -Fxq 'PASS entis_animation_source_identity: actual distinct colored frames, source replacement, same-slice save/restore and re-entry' "$animation_log"; then
    cat "$animation_log" >&2
    exit 1
fi
cat "$animation_log"

# The owned Start/continuation successors use real generated CSX, message
# projection and negative controls. Each test method has its own deadline:
# one cumulative 120s cap killed later layouts on a slower hosted runner.
# Discover every method so future regressions are not silently omitted.
export URGAL_GENERATED_CHANNEL_GODOT="$godot" URGAL_ENTIS_INPUT_CODEC=1 PYTHONPATH="$root/tools/runtime_compare"
story_methods="$(python3 -B - <<'PYCODE'
import unittest
from test_compare import EntisGeneratedStorySuccessorTests
from test_entis_generated_explorer import EntisGeneratedStoryFadeTests, EntisGeneratedStorySoundTests
from test_entis_story_framebuffer import EntisGeneratedNativePressTests
for suite in (EntisGeneratedStorySuccessorTests, EntisGeneratedStorySoundTests,
              EntisGeneratedStoryFadeTests, EntisGeneratedNativePressTests):
    for case in unittest.defaultTestLoader.getTestCaseNames(suite):
        print(f"{suite.__module__}.{suite.__name__}.{case}")
PYCODE
)"
[[ -n "$story_methods" ]] || { echo 'No generated Entis story tests' >&2; exit 1; }
# The imported project and extension order are fixed before these fixture
# batches. Workers only read that shared project; each method gets a private
# HOME/XDG/temp tree. Keep the original per-method deadlines and full logs.
stop_codec_batch() {
    trap '' INT TERM
    local -a active=()
    mapfile -t active < <(jobs -pr)
    if ((${#active[@]})); then kill -TERM "${active[@]}" 2>/dev/null || :; fi
    wait || :
    exit "$1"
}
run_codec_batch() {
    local name="$1" seconds="$2" methods="$3" pid status=0
    trap 'stop_codec_batch 130' INT
    trap 'stop_codec_batch 143' TERM
    python3 -B tools/run_codec_method_batch.py "$run/$name-methods" "$seconds" <<< "$methods" &
    pid=$!
    wait "$pid" || status=$?
    trap - INT TERM
    return "$status"
}
run_codec_batch story 240 "$story_methods"

# Source descriptors must survive failed decoding and real save/restore.
source_log="$run/entis-bitmap-source-replace.log"
if ! timeout --kill-after=5s 60s "$godot" --headless --audio-driver Dummy --path "$root" \
        --script res://tests/test_entis_bitmap_source_replace.gd >"$source_log" 2>&1 ||
    grep -Eiq 'SCRIPT ERROR:|Parse Error:|Failed to load script|Error loading GDExtension' "$source_log" ||
    ! grep -Fxq 'PASS entis_bitmap_source_replace: actual source transition, rejected decode, save and reload' "$source_log"; then
    cat "$source_log" >&2
    exit 1
fi
cat "$source_log"

# Verify real generated Entis choice ownership with both codecs loaded, then
# use the same normal owned child in the independent reference explorer.
choice_log="$run/entis-owned-choice.log"
if ! timeout --kill-after=5s 120s "$godot" --headless --audio-driver Dummy --path "$root" \
        --script res://tests/test_entis_owned_choice.gd >"$choice_log" 2>&1 ||
    grep -Eiq 'SCRIPT ERROR:|Parse Error:|Failed to load script|Error loading GDExtension' "$choice_log" ||
    ! grep -q '^PASS Entis owned choice ordinal:' "$choice_log"; then
    cat "$choice_log" >&2
    exit 1
fi
cat "$choice_log"
choice_methods="$(python3 -B - <<'PYCODE'
import unittest
import test_entis_owned_choice

def methods(suite):
    for case in suite:
        if isinstance(case, unittest.TestSuite):
            yield from methods(case)
        else:
            yield case.id()

print(*methods(unittest.defaultTestLoader.loadTestsFromModule(test_entis_owned_choice)), sep="\n")
PYCODE
)"
[[ -n "$choice_methods" ]] || { echo 'No generated Entis choice tests' >&2; exit 1; }
run_codec_batch choice 120 "$choice_methods"

# Missing nested image media must fail cleanly: Godot can return zero
# after logging a script exception even if ordinary backup recovery succeeds.
restore_log="$run/entis-bitmap-restore-recovery.log"
if ! timeout --kill-after=5s 60s "$godot" --headless --audio-driver Dummy --path "$root" \
        --script res://tests/test_entis_bitmap_restore_recovery.gd >"$restore_log" 2>&1 ||
    grep -Eiq 'SCRIPT ERROR:|Parse Error:|Failed to load script|Error loading GDExtension' "$restore_log" ||
    ! grep -Fxq 'PASS entis_bitmap_restore_recovery: actual file save, strict rejection, untouched live target, backup and later valid restore' "$restore_log"; then
    cat "$restore_log" >&2
    exit 1
fi
cat "$restore_log"

# The full Runtime lane already provides the same isolated Xvfb/llvmpipe
# setup as the standalone native font pixel test. Keep CLI headless by default.
if [[ "${2:-}" == --require-entis-story-framebuffer ]]; then
    story_pixels="$run/entis-story-framebuffer.log"
    if ! LIBGL_ALWAYS_SOFTWARE=1 GALLIUM_DRIVER=llvmpipe timeout --kill-after=5s 60s \
        xvfb-run -a -s '-screen 0 640x480x24 +extension GLX +render -noreset' \
        "$godot" --display-driver x11 --audio-driver Dummy --rendering-method gl_compatibility --path "$root" \
        --script res://tests/test_entis_story_framebuffer.gd >"$story_pixels" 2>&1 ||
        ! grep -Fxq 'PASS Entis owned Story framebuffer: Start=ink suppressed=missing_ink stale=not_run' "$story_pixels" ||
        ! grep -Eq 'Using Device: Mesa - llvmpipe([[:space:]]|$)' "$story_pixels" ||
        grep -Eiq 'SCRIPT ERROR:|Parse Error:|Failed to load script|Error loading GDExtension' "$story_pixels"; then
        cat "$story_pixels" >&2
        exit 1
    fi
    cat "$story_pixels"
    # Give the two generated display scopes separate deadlines; both
    # must run actual assertions rather than pass through a skipped lane.
    for suite in EntisGeneratedDisplayedStoryTests EntisGeneratedDisplayedPressTests; do
        story_explore="$run/$suite.log"
        [[ "$suite" == EntisGeneratedDisplayedStoryTests ]] && expected=2 || expected=1
        if ! URGAL_ENTIS_STORY_FRAMEBUFFER_CI=1 timeout --kill-after=5s 150s \
            xvfb-run -a -s '-screen 0 640x480x24 +extension GLX +render -noreset' \
            python3 -B -m unittest -v "test_entis_story_framebuffer.$suite" >"$story_explore" 2>&1 ||
            ! grep -Eq "^Ran $expected tests? in [0-9.]+s$" "$story_explore" || ! grep -Fxq 'OK' "$story_explore"; then
            cat "$story_explore" >&2
            exit 1
        fi
        cat "$story_explore"
    done
fi
