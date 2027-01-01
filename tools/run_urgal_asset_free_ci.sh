#!/usr/bin/env bash
# Asset-free checks for the unified Urgal and Kogado entry points.
set -euo pipefail
# Keep the selector inventory in one place. Every named class is discovered
# at runtime, not frozen to the measured methods. The four groups were
# balanced using the actual 2027-01-01 hosted method timings.
generated_suites() {
    case "$1" in
        all)
            local shard
            for shard in generated-0 generated-1 generated-2 generated-3; do
                generated_suites "$shard"
            done
            ;;
        generated-0)
            printf '%s\n' \
                test_compare.HyGeneratedPortChannelTests \
                test_hy_generated_explorer.HyRecordedMediaExplorerTests.test_recorded_visual_cut_and_mix \
                test_entis_generated_explorer.EntisGeneratedOwnedExplorerTests \
                test_hy_title_explore.HyLiveControlAdmissionTests.test_raw_config_readback_without_drag_keeps_ordinary_diff_and_visible_unsupported_track \
                test_hy_title_explore.HyLiveControlAdmissionTests.test_raw_config_audio_profile_continues_into_independent_partial_rhythm \
                test_hy_title_explore.HyLiveControlAdmissionTests.test_raw_shared_title_origin_load_close_no_slot_action \
                test_hy_generated_explorer.HyGeneratedVisualPacketTests \
                test_hy_generated_explorer.HyGeneratedAudioPacketTests \
                test_entis_generated_explorer.EntisGeneratedVisualPacketTests
            ;;
        generated-1)
            printf '%s\n' \
                test_hy_owned_rhythm_occurrences.GeneratedRhythmOccurrenceExplorer \
                test_compare.HyGeneratedStoryContinuationTests \
                test_hy_generated_explorer.HyRecordedMediaExplorerTests.test_recorded_audio_presence_quiet_and_unobserved \
                test_compare.ReplayTypedLiveGeneratedTests.test_fair_generated_hy_and_entis_visit_multiple_parents_with_known_difference \
                test_hy_title_explore.HyLiveControlAdmissionTests.test_raw_config_and_audio_share_real_action_window_with_independent_unknown_domain \
                test_hy_title_explore.HyLiveControlAdmissionTests.test_shared_explorer_drives_actual_generated_right_from_native_contract \
                test_hy_title_explore.HyLiveControlAdmissionTests.test_raw_config_known_arrow_difference_survives_unknown_other_values \
                test_hy_title_explore.HyLiveControlAdmissionTests.test_raw_shared_explorer_ordinary_play_reaches_partial_rhythm
            ;;
        generated-2)
            printf '%s\n' \
                test_hy_generated_explorer.HyGeneratedVisualExplorerTests \
                test_compare.ReplayTypedLiveGeneratedTests.test_actual_generated_hy_and_entis_keep_complete_repeated_ordered_domain_difference \
                test_compare.ReplayTypedLiveGeneratedTests.test_actual_generated_hy_and_entis_keep_known_domain_with_wholly_unknown_peer \
                test_hy_title_explore.HyLiveControlAdmissionTests.test_story_successor_explored_without_authored_route_on_actual_generated_port \
                test_compare.ReplayTypedLiveGeneratedTests.test_actual_generated_hy_and_entis_preserve_independent_known_payload \
                test_hy_retained_natural.NaturalGeneratedPortTests \
                test_hy_title_explore.HyOriginalExplorerTests.test_partial_native_root_does_not_dispatch_or_label_new_live_port_album
            ;;
        generated-3)
            printf '%s\n' \
                test_hy_motion_wire.HyNaturalGeneratedPairTests \
                test_hy_generated_explorer.HyGeneratedOwnedExplorerTests \
                test_entis_generated_explorer.EntisGeneratedAudioExplorerTests \
                test_hy_generated_explorer.HyGeneratedAudioExplorerTests \
                test_entis_generated_explorer.EntisGeneratedVisualExplorerTests \
                test_hy_motion_wire.HyMotionGeneratedPairTests \
                test_hy_title_explore.HyLiveControlAdmissionTests.test_raw_shared_drag_current_field_values_and_real_godot_difference \
                test_entis_generated_explorer.EntisGeneratedVisualTimingTests \
                test_compare.EntisGeneratedPortChannelTests \
                test_hy_title_explore.HyLiveControlAdmissionTests.test_raw_wait_actual_numeric_bgm_start_matches_or_reports_missing \
                test_hy_title_explore.HyLiveControlAdmissionTests.test_raw_audio_native_reference_finds_matching_missing_extra_and_unknown_cues \
                test_compare.ReplayTypedLiveGeneratedTests.test_actual_generated_hy_and_entis_continue_past_unaligned_optional_fields \
                test_hy_title_explore.HyLiveControlAdmissionTests.test_raw_prepared_peer_refusal_closes_real_wrapped_godot
            ;;
        *) echo "Unknown generated shard: $1" >&2; return 2;;
    esac
}

if [[ "${1:-}" == --list-generated-suites ]]; then
    [[ $# == 2 ]] || { echo 'usage: --list-generated-suites {all,generated-0,generated-1,generated-2,generated-3}' >&2; exit 2; }
    generated_suites "$2"
    exit
fi
phase="${2:-all}"
if [[ $# -gt 2 || ! "$phase" =~ ^(all|direct|generated-[0-3])$ ]]; then
    echo 'usage: run_urgal_asset_free_ci.sh [godot] [all|direct|generated-0|generated-1|generated-2|generated-3]' >&2
    exit 2
fi
root="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$root"
godot="$(command -v -- "${1:-godot}")"
godot="$(realpath -- "$godot")"
export URGAL_SR_DIR='' KOGADO_SR_DIR='' YOSUGA_GAME_DIR=''

bash tools/asset_free_ci_guard.sh
python3 tools/prepare_entis_player.py
python3 tools/prepare_entis_player.py --check
if [[ "$phase" == all || "$phase" == direct ]]; then
    python3 -B -m unittest discover -s tools -p test_run_codec_method_batch.py -q
    python3 -B -m unittest discover -s tools/runtime_compare -q
fi

# Isolate Godot caches and save fixtures from the checkout and subsequent runs.
run="$(mktemp -d -- "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/urgal-asset-free.XXXXXXXX")"
trap 'rm -rf -- "$run"' EXIT
export HOME="$run/home" XDG_CACHE_HOME="$run/cache" XDG_CONFIG_HOME="$run/config"
export XDG_DATA_HOME="$run/data" XDG_STATE_HOME="$run/state"
mkdir -p "$HOME" "$XDG_CACHE_HOME" "$XDG_CONFIG_HOME" "$XDG_DATA_HOME" "$XDG_STATE_HOME"
# Authored from mathematical input generators, not a game/movie download.
# Name it as the engine expects, under the external disposable test root.
if [[ "$phase" == all || "$phase" == direct ]]; then
    command -v ffmpeg >/dev/null || { echo "ffmpeg is required for generated MPEG-1/MP2 coverage." >&2; exit 2; }
    timeout --kill-after=5s 30s ffmpeg -v error -nostdin \
        -f lavfi -i 'testsrc2=size=160x120:rate=30' \
        -f lavfi -i 'sine=frequency=641:sample_rate=44100' \
        -t 2 -c:v mpeg1video -pix_fmt yuv420p -g 1 -bf 0 -threads 1 \
        -c:a mp2 -b:a 128k -ac 2 -f mpeg "$run/SROP.mpg"
fi


# The current headless editor can abort on shutdown with this extension loaded.
# A stale native extension before import means this is not the clean CI path.
if [[ -e native/bin/linux/liburgal_native.so ]]; then
    echo 'Use a clean checkout without a prebuilt Urgal extension.' >&2
    exit 1
fi
timeout --kill-after=5s 120s "$godot" --headless --audio-driver Dummy --editor --path "$root" --quit
bash native/build_linux.sh
if [[ "$phase" == all || "$phase" == direct ]]; then
    ctest --test-dir native/build --no-tests=error --output-on-failure
fi

# Generated checks each use an isolated test lane after the clean import/build.
# In local all-mode direct tests start only after all generated shards join.
stop_generated_children() {
    local -a active=()
    trap '' INT TERM
    mapfile -t active < <(jobs -pr)
    if ((${#active[@]})); then kill -TERM "${active[@]}" 2>/dev/null || :; fi
    wait || :
    exit "$1"
}

run_generated_lane() {
    # This function runs as one background job. Its parent owns shared cleanup.
    trap - EXIT
    trap 'stop_generated_children 143' TERM
    local lane="$1" suite case status
    local lane_root="$run/generated-$lane"
    shift
    export HOME="$lane_root/home" XDG_CACHE_HOME="$lane_root/cache" XDG_CONFIG_HOME="$lane_root/config"
    export XDG_DATA_HOME="$lane_root/data" XDG_STATE_HOME="$lane_root/state" TMPDIR="$lane_root/tmp"
    mkdir -p "$HOME" "$XDG_CACHE_HOME" "$XDG_CONFIG_HOME" "$XDG_DATA_HOME" "$XDG_STATE_HOME" "$TMPDIR"
    local log="$lane_root/test.log" cases="$lane_root/cases.list"
    for suite in "$@"; do
        # The class may gain independent layouts. Discover runnable methods
        # and bound each one, so a growing class cannot starve later tests.
        URGAL_GENERATED_CHANNEL_GODOT="$godot" PYTHONPATH="$root/tools/runtime_compare" \
            timeout --kill-after=5s 120s python3 -B - "$suite" >"$cases" <<'PYCODE' &
import sys
import unittest

def methods(suite):
    for case in suite:
        if isinstance(case, unittest.TestSuite):
            yield from methods(case)
        else:
            yield case.id()

loader = unittest.TestLoader()
names = tuple(methods(loader.loadTestsFromName(sys.argv[1])))
if loader.errors or not names or len(names) != len(set(names)):
    raise SystemExit(f"Invalid generated suite {sys.argv[1]}: {loader.errors}")
print(*names, sep="\n")
PYCODE
        wait "$!"
        [[ -s "$cases" ]] || { echo "No generated tests for $suite" >&2; exit 1; }
        while IFS= read -r case; do
            status=0
            # Wait on the timeout process so cancellation reaches its case's
            # process group, including any Godot children it has started.
            URGAL_GENERATED_CHANNEL_GODOT="$godot" PYTHONPATH="$root/tools/runtime_compare" \
                timeout --kill-after=5s 120s python3 -B -m unittest -v "$case" >"$log" 2>&1 &
            wait "$!" || status=$?
            (
                flock -x 9
                printf '\n--- Generated %s: %s ---\n' "$lane" "$case"
                cat "$log"
            ) 9>>"$run/generated-log.lock"
            if ((status)); then return "$status"; fi
        done < "$cases"
    done
}

# Discover every selected method once across all shards in the direct
# phase, rejecting accidental overlapping selectors or unloaded/empty
# suites. This uses the same loader and normal test modules as each worker.
verify_generated_inventory() {
    generated_suites all | URGAL_GENERATED_CHANNEL_GODOT="$godot" PYTHONPATH="$root/tools/runtime_compare" \
        timeout --kill-after=5s 120s python3 -B -c '
import sys
import unittest

def methods(suite):
    for case in suite:
        if isinstance(case, unittest.TestSuite):
            yield from methods(case)
        else:
            yield case.id()

seen = set()
for selector in map(str.strip, sys.stdin):
    loader = unittest.TestLoader()
    names = tuple(methods(loader.loadTestsFromName(selector)))
    if loader.errors or not names or len(names) != len(set(names)):
        raise SystemExit(f"Invalid generated suite {selector}: {loader.errors}")
    duplicates = seen.intersection(names)
    if duplicates:
        raise SystemExit(f"Overlapping generated suites: {sorted(duplicates)}")
    seen.update(names)
if not seen:
    raise SystemExit("Empty generated method inventory")
print(f"Generated CI inventory verified: {len(seen)} unique methods")
'
}
if [[ "$phase" == all || "$phase" == direct ]]; then
    verify_generated_inventory
fi

# Separate CI runners never share generated state. The local all-mode keeps
# at most two concurrent workers, as before, and still runs every shard.
run_generated_wave() {
    local shard pid suites
    local -a ids=() selected=()
    trap 'stop_generated_children 130' INT
    trap 'stop_generated_children 143' TERM
    for shard in "$@"; do
        suites="$(generated_suites "$shard")"
        mapfile -t selected <<< "$suites"
        [[ -n "$suites" ]] || { echo "Empty generated shard: $shard" >&2; stop_generated_children 1; }
        run_generated_lane "$shard" "${selected[@]}" &
        ids+=("$!")
    done
    wait -n "${ids[@]}" || stop_generated_children "$?"
    for pid in "${ids[@]}"; do
        wait "$pid" || stop_generated_children "$?"
    done
    trap - INT TERM
}

case "$phase" in
    all)
        run_generated_wave generated-0 generated-1
        run_generated_wave generated-2 generated-3
        ;;
    generated-*)
        run_generated_wave "$phase"
        exit
        ;;
esac


direct_tests=(\
    tests/test_core_contracts.gd \
    tests/test_urgal_pcm_generator_sink.gd \
    tests/test_multi_engine_registry.gd \
    tests/test_virtual_reader.gd \
    tests/test_urgal_native_local_files.gd \
    tests/test_urgal_patch_vfs.gd \
    tests/test_urgal_render_ir.gd \
    tests/test_urgal_core_host.gd \
    tests/test_urgal_launcher_siglus_patches.gd \
    tests/test_mobile_launcher.gd \
    tests/test_mobile_phase1.gd \
    tests/test_mobile_phase2.gd \
    tests/test_mobile_phase3.gd \
    tests/test_mobile_phase4.gd \
    tests/test_vulkan_dual_backend.gd \
    tests/test_mobile_fonts.gd \
    tests/test_hy_perf_probe.gd \
    tests/test_gdext_hy_codec.gd \
    tests/kogado_hy/test_hy_generic_architecture.gd \
    tests/kogado_hy/test_hy_component_tree.gd \
    tests/kogado_hy/test_hy_extra_tree.gd \
    tests/kogado_hy/test_hy_backlog_pointer.gd \
    tests/test_hy_dfm_musicu.gd \
    tests/kogado_hy/test_hy_audio_routes.gd \
    tests/kogado_hy/test_hy_audio_mixer.gd \
    tests/kogado_hy/test_hy_cold_wait_rain.gd \
    tests/kogado_hy/test_hy_ui_sounds.gd \
    tests/kogado_hy/test_hy_rain_audio.gd \
    tests/kogado_hy/test_hy_source_placement.gd \
    tests/kogado_hy/test_hy_text_position.gd \
    tests/kogado_hy/test_hy_novel_cells.gd \
    tests/kogado_hy/test_hy_mes_tiles.gd \
    tests/kogado_hy/test_hy_meswin_x_crop.gd \
    tests/kogado_hy/test_hy_visible_mode_switch.gd \
    tests/kogado_hy/test_hy_message_visibility.gd \
    tests/kogado_hy/test_hy_menu_policy.gd \
    tests/kogado_hy/test_hy_escape_phases.gd \
    tests/kogado_hy/test_hy_title_return.gd \
    tests/kogado_hy/test_hy_music_rows.gd \
    tests/kogado_hy/test_hy_judgment_interval.gd \
    tests/kogado_hy/test_hy_rhythm_playback.gd \
    tests/kogado_hy/test_hy_timer_partition.gd \
    tests/kogado_hy/test_hy_musicu_visible_range.gd \
    tests/kogado_hy/test_hy_musicu_anime_zero.gd \
    tests/kogado_hy/test_hy_owned_rhythm_occurrences.gd \
    tests/kogado_hy/test_hy_owned_natural_window.gd \
    tests/kogado_hy/test_hy_keysound_polyphony.gd \
    tests/kogado_hy/test_hy_musicu_visual_gaps.gd \
    tests/kogado_hy/test_hy_composite_trace.gd \
    tests/test_owned_canvas_window.gd \
    tests/test_hy_owned_action_pcm.gd \
    tests/kogado_hy/test_hy_musicu_same_frame_clock.gd \
    tests/kogado_hy/test_hy_musicu_lyric_quality.gd \
    tests/kogado_hy/test_hy_freeplay_windmill.gd \
    tests/kogado_hy/test_hy_freeplay_swirl.gd \
    tests/kogado_hy/test_hy_rhythm_result.gd \
    tests/kogado_hy/test_hy_vm_scheduler.gd \
    tests/kogado_hy/test_hy_reveal_wait.gd \
    tests/kogado_hy/test_hy_reveal_dirty.gd \
    tests/kogado_hy/test_hy_mes_text_cache.gd \
    tests/kogado_hy/test_hy_ctrl_hold_skip.gd \
    tests/kogado_hy/test_hy_pointer_suspend.gd \
    tests/kogado_hy/test_hy_authored_read.gd \
    tests/kogado_hy/test_hy_native_text_speed.gd \
    tests/kogado_hy/test_hy_config_auto_delay.gd \
    tests/kogado_hy/test_hy_opening_fallback.gd \
    tests/kogado_hy/test_hy_config_drag.gd \
    tests/kogado_hy/test_hy_config_recovery.gd \
    tests/kogado_hy/test_hy_song_select_pointer.gd \
    tests/kogado_hy/test_hy_local_ranking.gd \
    tests/kogado_hy/test_hy_ranking_capacity.gd \
    tests/kogado_hy/test_hy_media_resume.gd \
    tests/kogado_hy/test_hy_srsys_flags.gd \
    tests/kogado_hy/test_hy_album_unlocks.gd \
    tests/kogado_hy/test_hy_album_noop.gd \
    tests/kogado_hy/test_hy_desktop_mode.gd \
    tests/kogado_hy/test_hy_dispatch_override.gd \
    tests/kogado_hy/test_hy_stage_layers.gd \
    tests/kogado_hy/test_hy_outgoing_weather.gd \
    tests/kogado_hy/test_hy_unmasked_weather.gd \
    tests/kogado_hy/test_hy_actor_motion.gd \
    tests/kogado_hy/test_hy_actor_only_stage.gd \
    tests/kogado_hy/test_hy_motion_matrix.gd \
    tests/kogado_hy/test_hy_actor_geometry.gd \
    tests/kogado_hy/test_hy_stage_selectors.gd \
    tests/kogado_hy/test_hy_stage_water.gd \
    tests/kogado_hy/test_hy_stage_halo.gd \
    tests/kogado_hy/test_hy_weekday.gd \
    tools/sr_runtime_observer/test_sr01_checkpoint_inventory.gd \
    tests/kogado_hy/test_hy_script_calendar.gd \
    tests/kogado_hy/test_hy_place_label.gd \
    tests/test_entis_hosted_player.gd \
    tests/test_entis_native_button_lifecycle.gd \
    tests/test_entis_input_filter_lifecycle.gd \
    tests/test_entis_standard_virtual_keys.gd \
    tests/test_entis_scoped_filter_lifecycle.gd \
    tests/test_runtime_trace.gd \
    tests/kogado_hy/test_hy_profile_letter_trace.gd \
    tests/kogado_hy/test_hy_standalone_entry.gd \
    tests/test_hy_native_text.gd \
    tests/test_hy_vm_resume.gd \
    tests/test_hy_portable_save.gd \
    tests/kogado_hy/test_hy_save_refusal_view.gd \
    tests/test_hy_choice_resume.gd \
    tests/test_hy_map_result.gd \
    tests/test_hy_map_resume.gd \
    tests/test_hy_map_save.gd \
    tests/test_hy_map_menu.gd \
    tests/test_hy_char_commit.gd \
    tests/test_hy_external_call.gd \
    tests/test_hy_dfm_exit_menu.gd \
    tests/test_hy_dfm_root_menu.gd \
    tests/test_hy_dfm_menuwin.gd \
    tests/test_hy_dfm_save_menu.gd \
    tests/test_hy_save_scrollbar.gd \
    tests/test_hy_title_music_visibility.gd \
    tests/test_hy_title_keyboard.gd \
    tests/kogado_hy/test_hy_launcher.gd \
    tests/kogado_hy/prove_hy_a01_live_event_order.gd \
    tests/kogado_hy/test_slice_g_mpeg1_srop.gd)


run_direct_child() {
    # Keep the existing timeout/process group and an interruptible wait.
    "$@" &
    wait "$!"
}

run_direct_case() {
    local test="$1" case_root="$2"
    local log="$case_root/${test##*/}.log"
    local -a script_args=()
    if [[ "$test" == tests/kogado_hy/test_hy_musicu_visual_gaps.gd ]]; then
        script_args=(-- --require-native-visuals --require-note-trajectory)
    fi
    if [[ "$test" == tests/kogado_hy/test_slice_g_mpeg1_srop.gd ]]; then
        script_args=(-- --generated "$case_root/SROP.mpg")
    fi
    if [[ "$test" == tests/kogado_hy/test_hy_motion_matrix.gd ]]; then
        script_args=(-- --generated-phase-report "$case_root/hy-actor-phases.json")
    fi
    if [[ "$test" == tests/test_hy_owned_action_pcm.gd ]]; then
        script_args=(-- --generated-menu-cue-report "$case_root/hy-menu-cues.json")
    fi
    if ! run_direct_child timeout --kill-after=5s 60s "$godot" --headless --audio-driver Dummy --path "$root" \
        --script "res://$test" "${script_args[@]}" > "$log" 2>&1; then
        cat "$log"
        return 1
    fi
    cat "$log" || return "$?"
    if [[ "$test" == tests/kogado_hy/test_hy_motion_matrix.gd ]]; then
        # Reuse the single owned Godot launch and validate its private report.
        URGAL_GENERATED_PHASE_REPORT="$case_root/hy-actor-phases.json" PYTHONPATH="$root/tools/runtime_compare" \
            run_direct_child timeout --kill-after=5s 15s python3 -B -m unittest -v \
                test_canvas_phase_window.GeneratedActorPhaseContract || return "$?"
    fi
    if [[ "$test" == tests/test_hy_owned_action_pcm.gd ]]; then
        URGAL_GENERATED_MENU_CUE_REPORT="$case_root/hy-menu-cues.json" PYTHONPATH="$root/tools/runtime_compare" \
            run_direct_child timeout --kill-after=5s 15s python3 -B -m unittest -v test_closed_audio_cues.GeneratedMenuCueEpisode || return "$?"
    fi
    if [[ "$test" == tests/kogado_hy/test_hy_owned_rhythm_occurrences.gd ]]; then
        URGAL_GENERATED_NOTE_REPORT="$log" PYTHONPATH="$root/tools/runtime_compare" \
            run_direct_child timeout --kill-after=5s 15s python3 -B -m unittest -v test_hy_owned_rhythm_occurrences.GeneratedOwnedNoteOccurrences || return "$?"
    fi
    if [[ "$test" == tests/test_mobile_launcher.gd ]] && ! grep -q '^PASS mobile launcher:' "$log"; then
        echo 'Mobile launch test exited before final teardown.' >&2
        return 1
    fi
    # A hosted player must not quit the entire tree with exit code 0.
    if [[ "$test" == tests/test_entis_hosted_player.gd ]] && ! grep -q '^PASS entis_hosted_player:' "$log"; then
        echo 'Entis test exited before final teardown.' >&2
        return 1
    fi
    if [[ "$test" == tests/test_entis_native_button_lifecycle.gd ]] && ! grep -q '^PASS entis_native_button_lifecycle:' "$log"; then
        echo 'Entis native button lifecycle test exited before final teardown.' >&2
        return 1
    fi
    if [[ "$test" == tests/test_entis_input_filter_lifecycle.gd ]] && ! grep -q '^PASS entis_input_filter_lifecycle:' "$log"; then
        echo 'Entis input filter lifecycle test exited before final teardown.' >&2
        return 1
    fi
    if [[ "$test" == tests/test_entis_standard_virtual_keys.gd ]] && ! grep -q '^PASS entis_standard_virtual_keys:' "$log"; then
      echo 'Entis standard keyboard mapping did not reach its final authored input checks.' >&2
      exit 1
    fi
    if [[ "$test" == tests/test_entis_scoped_filter_lifecycle.gd ]] && ! grep -q '^PASS entis_scoped_filter_lifecycle:' "$log"; then
        echo 'Entis scoped filter lifecycle test exited before final teardown.' >&2
        return 1
    fi
    if [[ "$test" == tests/test_urgal_native_local_files.gd ]] && ! grep -q '^PASS urgal_native_local_files:' "$log"; then
        echo 'Native file contract did not complete.' >&2
        return 1
    fi
    if [[ "$test" == tests/test_urgal_patch_vfs.gd ]] && ! grep -q '^PASS urgal_patch_vfs:' "$log"; then
        echo 'Urgal patch VFS test exited before completing.' >&2
        return 1
    fi
    if [[ "$test" == tests/test_urgal_render_ir.gd ]] && ! grep -q '^PASS urgal_render_ir:' "$log"; then
        echo 'Urgal render IR test exited before completing.' >&2
        return 1
    fi
    if [[ "$test" == tests/test_urgal_core_host.gd ]] && ! grep -q '^PASS urgal_core_host:' "$log"; then
        echo 'Urgal core host E2E test exited before completing.' >&2
        return 1
    fi
    if [[ "$test" == tests/test_urgal_launcher_siglus_patches.gd ]] && ! grep -q '^PASS urgal_launcher_siglus_patches:' "$log"; then
        echo 'Urgal launcher siglus patches test exited before completing.' >&2
        return 1
    fi
    if [[ "$test" == tests/test_hy_portable_save.gd ]] && ! grep -q '^PASS hy_portable_save:' "$log"; then
        echo 'Hy portable save test exited before completing.' >&2
        return 1
    fi
    if [[ "$test" == tests/kogado_hy/test_hy_save_refusal_view.gd ]] && \
            { ! grep -Fxq 'HY_SAVE_REFUSAL failures=0' "$log" || grep -Eq 'SCRIPT ERROR|Parse Error' "$log"; }; then
        echo 'Hy ordinary Save refusal test did not complete.' >&2
        return 1
    fi
    if [[ "$test" == tests/kogado_hy/test_hy_musicu_visible_range.gd ]] && \
            { ! grep -Fxq 'HY_VISIBLE_RANGE failures=0' "$log" || grep -Eq 'SCRIPT ERROR|Parse Error' "$log"; }; then
        echo 'Generated Musicu visible-range case did not complete.' >&2
        return 1
    fi
    if [[ "$test" == tests/kogado_hy/test_hy_musicu_visual_gaps.gd ]]; then
        if ! grep -Fxq 'Hy Musicu visual probes: failure count=0' "$log" ||
                [[ $(grep -c '^Musicu measured PASS: ' "$log") != 4 ]] ||
                ! grep -Fxq 'Musicu measured PASS: fresh submitted note pixels are 16,12,8,4,0' "$log"; then
            echo 'Musicu visual probes did not complete all four strict checks.' >&2
            return 1
        fi
    fi
    if [[ "$test" == tests/kogado_hy/test_hy_composite_trace.gd ]] &&
            { ! grep -Fxq 'Hy CPU composite trace generated controls: PASS' "$log" || grep -Eq 'SCRIPT ERROR|Parse Error' "$log"; }; then
        echo 'Generated Hy composite trace controls did not complete.' >&2
        return 1
    fi
    if [[ "$test" == tests/kogado_hy/test_hy_musicu_anime_zero.gd ]] && \
            { ! grep -Fxq 'HY_ANIME_ZERO actual ordinary roles=8 failures=0' "$log" || grep -Eq 'SCRIPT ERROR|Parse Error' "$log"; }; then
        echo 'Generated MusicAnime ordinary-path checks did not complete.' >&2
        return 1
    fi
    if [[ "$test" == tests/kogado_hy/test_hy_musicu_lyric_quality.gd ]] && \
            { ! grep -Fxq 'Musicu lyric quality: failures=0' "$log" || grep -Eq 'SCRIPT ERROR|Parse Error' "$log"; }; then
        echo 'Musicu lyric quality test exited before completing.'
        return 1
    fi
    if [[ "$test" == tests/kogado_hy/test_hy_musicu_same_frame_clock.gd ]] &&
            { ! grep -Fxq 'GENERATED_MUSICU_SAME_FRAME_CLOCK=PASS CPU_SUBMIT=OBSERVED CONTROLLER_CLOCK=MODELED PHYSICAL_DRAW=NOT_RUN ORIGINAL=NOT_RUN NATIVE_MISS=NOT_VERIFIED' "$log" ||
              grep -Eq 'SCRIPT ERROR|Parse Error' "$log"; }; then
        echo 'Musicu same-frame clock did not complete the generated ownership and aperture controls.' >&2
        return 1
    fi
    if [[ "$test" == tests/kogado_hy/test_hy_escape_phases.gd ]] && ! grep -q '^A15 Escape phases: trials=3 failures=0$' "$log"; then
        echo 'Hy Escape timing witness exited before all controls.' >&2
        return 1
    fi
    if [[ "$test" == tests/kogado_hy/test_hy_keysound_polyphony.gd ]] &&
            ! grep -Fxq 'Hy keysound polyphony: observations=9 failures=0' "$log"; then
        echo 'Hy keysound polyphony did not complete all software PCM observations.' >&2
        return 1
    fi
    if [[ "$test" == tools/sr_runtime_observer/test_sr01_checkpoint_inventory.gd ]] &&
            ! grep -Fxq 'SR01_INVENTORY_GENERATED_TEST failures=0' "$log"; then
        echo 'SR01 checkpoint inventory did not finish all generated controls.' >&2
        return 1
    fi
    if [[ "$test" == tests/kogado_hy/prove_hy_a01_live_event_order.gd ]] &&
            ! grep -Fxq 'PORT_A01_LIVE_EVENT_ORDER=PASS' "$log"; then
        echo 'Hy A01 live event parser did not finish the generated controls.' >&2
        return 1
    fi
    if [[ "$test" == tests/kogado_hy/test_slice_g_mpeg1_srop.gd ]] &&
            { ! grep -Fxq 'PASS slice_g_mpeg1 generated: CPU_FRAME=CHANGED MP2_PCM=NONZERO SOFTWARE_MIXER=RAN MOUSE_SKIP=RELEASED ORIGINAL=NOT_RUN' "$log" ||
              grep -Eq 'ObjectDB.*leaked|Leaked instance:' "$log"; }; then
        echo 'Slice G did not actually decode generated MPEG-1/MP2, submit a changed framebuffer, and finish teardown without leaks.' >&2
        return 1
    fi
    # Godot may log a script failure without returning a nonzero process code.
    if grep -Eiq 'SCRIPT ERROR:|Parse Error:|Failed to load script' "$log"; then
        return 1
    fi
}

run_direct_lane() {
    trap - EXIT
    trap 'stop_generated_children 143' TERM
    local lane="$1" case_root="$run" test status
    shift
    if [[ "$lane" == owned ]]; then
        case_root="$run/direct-owned"
        export HOME="$case_root/home" XDG_CACHE_HOME="$case_root/cache" XDG_CONFIG_HOME="$case_root/config"
        export XDG_DATA_HOME="$case_root/data" XDG_STATE_HOME="$case_root/state" TMPDIR="$case_root/tmp"
        mkdir -p "$HOME" "$XDG_CACHE_HOME" "$XDG_CONFIG_HOME" "$XDG_DATA_HOME" "$XDG_STATE_HOME" "$TMPDIR"
    fi
    local output="$case_root/direct-capture.log"
    for test in "$@"; do
        status=0
        run_direct_case "$test" "$case_root" >"$output" 2>&1 || status=$?
        (
            flock -x 9
            printf '\n--- Running %s ---\n' "$test"
            cat "$output"
        ) 9>>"$run/direct-log.lock"
        if ((status)); then return "$status"; fi
    done
}

# Only these reviewed generated fixtures can commute with the serial list.
# Rhythm/audio own unique game/save roots and bound their report validators
# to their own output; the Mes test builds its images in memory. None writes
# the imported project or shares an input/output with another direct test.
direct_owned=()
direct_regular=()
for test in "${direct_tests[@]}"; do
    case "$test" in
        tests/kogado_hy/test_hy_owned_rhythm_occurrences.gd|\
        tests/test_hy_owned_action_pcm.gd|\
        tests/kogado_hy/test_hy_mes_text_cache.gd) direct_owned+=("$test");;
        *) direct_regular+=("$test");;
    esac
done

trap 'stop_generated_children 130' INT
trap 'stop_generated_children 143' TERM
run_direct_lane regular "${direct_regular[@]}" &
direct_regular_pid=$!
run_direct_lane owned "${direct_owned[@]}" &
direct_owned_pid=$!
wait -n "$direct_regular_pid" "$direct_owned_pid" || stop_generated_children "$?"
wait "$direct_regular_pid" || stop_generated_children "$?"
wait "$direct_owned_pid" || stop_generated_children "$?"
trap - INT TERM
