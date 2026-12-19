#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: run_asset_free_ci_smoke.sh --extension-free|--native-codec|--native-codec-sanitized

Runs an explicit, asset-free Godot 4.7 smoke allowlist. No game directory or
original game resources are accepted. CI logs and Godot user data stay outside
the checkout.
--native-codec-sanitized requires Linux GCC, binutils and a codec built with
YOSUGA_CODEC_SANITIZERS=1. Address/UB checks cover the extension, not Godot.
EOF
}

if (($# != 1)); then
  usage >&2
  exit 2
fi
mode="$1"
case "$mode" in
  --extension-free)
    tests=(
      android_import
      platform_font_launcher
      custom_font_profile
      audio_host_contract
      cg_catalog_source
      native_ui_exclusive
      host_command_queue
      host_flush_integration
      host_sprite_release_lifecycle
      host_unsupported_api
      host_window_projection
      mei_catchup_budget
      mei_presented_sample_clock
      mei_pcm_adaptive_watermarks
      mei_pcm_generator
      mei_consumed_clock_mixer
      mei_pcm_loop_stitch
      mei_pcm_short_loop
      mei_pcm_short_loop:single
      native_alpha_mask_contract
      native_application_lifecycle
      native_input_cancel
      native_save_context
      native_numbered_profile
      native_profile_merge
      native_save_writer
      native_message_rendering
      native_message_font_escape
      native_sprite_error_contract
      native_bitmap_compositor
      native_window_bitmap_readback
      native_window_cursor
      native_canvas_layout
      native_render_projection
      native_crossing_angle
      native_sprite_methods
      native_sprite_pointer_hit
      native_texture_opacity
      native_text_style
      native_glyph_fallback
      portable_format_fixture
      resource_lifecycle
      resource_read_limits
      runtime_entry
      native_runtime_kernel
      modal_surface_group
      save_result_contract
      save_storage_contract
      sprite_activation
      sprite_effect
      sprite_tree_contract
      thumbnail_bounds
      test_save_cleanup
      tone_filter_native
      vfs_collision
      vm_cooperative_sleep
      vm_safety
      vm_sync_call
      window_detach_lifecycle
      native_window_script_root_lifetime
    )
    ;;
  --native-codec|--native-codec-sanitized)
    tests=(native_codec native_shading_filter native_save_writer native_numbered_profile native_profile_merge mio_pcm8_playback)
    if [[ "$mode" == --native-codec ]]; then
      tests+=(urgal_contract mei_pcm_pack_transport mei_pcm_short_loop:native-pack)
    fi
    ;;
  *)
    usage >&2
    exit 2
    ;;
esac

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
project_dir="$(cd "$script_dir/.." && pwd -P)"
repo_root="$(git -C "$project_dir" rev-parse --show-toplevel)"
repo_root="$(cd "$repo_root" && pwd -P)"
godot_bin="${GODOT_BIN:-godot}"

if ! command -v -- "$godot_bin" >/dev/null 2>&1; then
  echo "Godot executable not found: $godot_bin" >&2
  exit 2
fi
version_output="$("$godot_bin" --version)"
if [[ "$version_output" != 4.7.stable.official* ]]; then
  echo "Expected pinned Godot 4.7 stable, got: $version_output" >&2
  exit 2
fi
if [[ -n "${YOSUGA_GAME_DIR:-}" ]]; then
  echo "YOSUGA_GAME_DIR must be empty for asset-free CI." >&2
  exit 2
fi
export YOSUGA_GAME_DIR=""

assert_no_original_game_assets() {
  local marker
  for marker in \
    "$project_dir/assets/system/yosuga.csx" \
    "$project_dir/assets/data1.noa"; do
    if [[ -e "$marker" ]]; then
      echo "Refusing asset-free tests with game resource present: $marker" >&2
      return 1
    fi
  done

  local -a protected_files=() checkout_symlinks=()
  local scan_root="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
  if ! scan_root="$(realpath -m -- "$scan_root")"; then
    echo "Unable to resolve the asset-guard temporary directory." >&2
    return 1
  fi
  case "$scan_root/" in
    "$repo_root/"*)
      echo "Asset-guard temporary directory must be outside the checkout: $scan_root" >&2
      return 1
      ;;
  esac
  if [[ ! -d "$scan_root" ]]; then
    echo "Asset-guard temporary directory does not exist: $scan_root" >&2
    return 1
  fi
  local scan_output
  if ! scan_output="$(mktemp --tmpdir="$scan_root" yzk2godot-asset-guard.XXXXXX)"; then
    echo "Unable to create the asset-guard scan file outside the checkout." >&2
    return 1
  fi

  local scan_status=0
  if ! find "$repo_root" -path "$repo_root/.git" -prune -o \
    \( -type f -o -type l \) \
    \( -iname '*.noa' -o -iname '*.csx' -o -iname '*.mei' -o -iname '*.eri' -o -iname '*.mio' \) \
    -print0 > "$scan_output"; then
    echo "Failed to scan the checkout for protected game resources." >&2
    scan_status=1
  else
    mapfile -d '' -t protected_files < "$scan_output"
    if ((${#protected_files[@]} > 0)); then
      printf 'Refusing asset-free tests; protected game resource file(s) found in checkout:\n' >&2
      printf '  %s\n' "${protected_files[@]}" >&2
      scan_status=1
    fi
  fi

  if ((scan_status == 0)); then
    if ! find "$repo_root" -path "$repo_root/.git" -prune -o -type l -print0 > "$scan_output"; then
      echo "Failed to scan the checkout for symlinks." >&2
      scan_status=1
    else
      mapfile -d '' -t checkout_symlinks < "$scan_output"
      if ((${#checkout_symlinks[@]} > 0)); then
        printf 'Refusing asset-free tests; checkout symlinks could expose external resources:\n' >&2
        printf '  %s\n' "${checkout_symlinks[@]}" >&2
        scan_status=1
      fi
    fi
  fi

  rm -f -- "$scan_output"
  return "$scan_status"
}

assert_no_original_game_assets

godot_command=("$godot_bin")
if [[ "$mode" == "--native-codec-sanitized" ]]; then
  codec_so="$project_dir/tools/bin/linux/libyzk_codec.so"
  codec_dynamic="$(readelf -d -- "$codec_so")"
  asan_soname="$(sed -n 's/.*Shared library: \[\(libasan\.so\.[0-9]\+\)\].*/\1/p' <<< "$codec_dynamic")"
  if [[ -z "$asan_soname" ]] || ! grep -Eq 'Shared library: \[libubsan\.so\.[0-9]+\]' <<< "$codec_dynamic"; then
    echo 'Sanitizer smoke requires a codec linked with both ASan and UBSan.' >&2
    exit 2
  fi
  asan_runtime="$(c++ -print-file-name="$asan_soname")"
  if [[ "$asan_runtime" != /* || ! -f "$asan_runtime" ]]; then
    echo "Cannot locate the sanitizer build's ASan runtime: $asan_soname" >&2
    exit 2
  fi
  cxx_runtime="$(c++ -print-file-name=libstdc++.so.6)"
  if [[ "$cxx_runtime" != /* || ! -f "$cxx_runtime" ]]; then
    echo "Cannot locate the sanitizer build's libstdc++ runtime." >&2
    exit 2
  fi
fi

ci_parent="${YOSUGA_CI_TEMP_ROOT:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}/yzk2godot-asset-free}"
ci_parent="$(realpath -m -- "$ci_parent")"
case "$ci_parent/" in
  "$repo_root/"*)
    echo "CI temp root must be outside the checkout: $ci_parent" >&2
    exit 2
    ;;
esac
mkdir -p "$ci_parent"
run_root="$ci_parent/${mode#--}-$$"
mkdir -p "$run_root" "$run_root/reports" "$run_root/tmp" \
  "$run_root/home" "$run_root/xdg-cache" "$run_root/xdg-config" \
  "$run_root/xdg-data" "$run_root/xdg-state"

if [[ "$mode" == "--native-codec-sanitized" ]]; then
  # The official Linux Godot uses RTLD_DEEPBIND. Put a tiny test-only
  # interceptor before ASan to strip that flag for the exact codec path;
  # it verifies that the next call actually enters ASan's dlopen.
  asan_loader="$run_root/codec_asan_loader.so"
  cc -std=c11 -O2 -fPIC -shared -Wall -Wextra -Werror -Wl,-z,defs \
    "$script_dir/codec_asan_loader.c" -ldl -o "$asan_loader"
  # LD_PRELOAD uses whitespace and colons as separators and cannot escape them.
  if [[ "$asan_loader$asan_runtime$cxx_runtime" =~ [[:space:]:] ]]; then
    echo 'Sanitizer loader/runtime paths cannot contain whitespace or colons.' >&2
    exit 2
  fi
  # Scope preloading to Godot. The intentional shim-first order requires
  # verify_asan_link_order=0; halt-on-error remains enabled for ASan/UBSan.
  # libstdc++ must already be present when ASan initializes __cxa_throw:
  # the official Godot executable has no dynamic dependency on libstdc++.
  # This is not a leak test of the uninstrumented Godot process.
  godot_command=(env "LD_PRELOAD=$asan_loader:$asan_runtime:$cxx_runtime" \
    "YZK_TEST_ASAN_CODEC_PATH=$codec_so" \
    ASAN_OPTIONS=verify_asan_link_order=0:halt_on_error=1:detect_leaks=0 \
    UBSAN_OPTIONS=halt_on_error=1:print_stacktrace=1 "$godot_bin" --disable-crash-handler)
fi

export HOME="$run_root/home"
export TMPDIR="$run_root/tmp"
export XDG_CACHE_HOME="$run_root/xdg-cache"
export XDG_CONFIG_HOME="$run_root/xdg-config"
export XDG_DATA_HOME="$run_root/xdg-data"
export XDG_STATE_HOME="$run_root/xdg-state"

snapshot_status() {
  git -C "$repo_root" status --porcelain=v1 --untracked-files=all
}

snapshot_tracked_hashes() {
  (
    cd "$repo_root"
    while IFS= read -r -d '' path; do
      if [ -f "$path" ]; then
        sha256sum -- "$path"
      fi
    done < <(git ls-files -z)
  )
}

snapshot_status > "$run_root/status.before"
snapshot_tracked_hashes > "$run_root/tracked.before"

suite_status=0
editor_import_result="not-run"
test_results=()
asset_guard_result="PASS"
status_unchanged="PASS"
tracked_hashes_unchanged="PASS"
assert_sanitized_codec_loaded() {
  local log_path="$1"
  if [[ "$mode" == "--native-codec-sanitized" ]] &&
      ! grep -Fxq 'YZK_CODEC_ASAN_LOAD' "$log_path"; then
    echo "FAIL no instrumented codec load was observed; log: $log_path" >&2
    cat "$log_path" >&2
    return 1
  fi
}

run_test() {
  local test_name="$1"
  local log_path="$run_root/reports/${test_name}.log"
  # Run short-loop variants in separate processes with distinct reports.
  local script_path="res://tests/${test_name%%:*}_smoke.gd"
  local args=()
  case "$test_name" in
    mei_pcm_short_loop:single) args=(-- --single) ;;
    mei_pcm_short_loop:native-pack) args=(-- --native-pack) ;;
    *:*) echo "Unknown fixture variant: $test_name" >&2; return 1 ;;
  esac
  printf 'Running %s\n' "$script_path"
  if timeout --signal=TERM --kill-after=10s 180s \
    "${godot_command[@]}" --headless --audio-driver Dummy --path "$project_dir" \
      --script "$script_path" "${args[@]}" >"$log_path" 2>&1; then
    assert_sanitized_codec_loaded "$log_path" || return 1
    if ! grep -Eq '(^|[[:space:]])PASS[[:space:]]' "$log_path"; then
      echo "FAIL $script_path exited 0 without a PASS marker; log: $log_path" >&2
      cat "$log_path" >&2
      return 1
    fi
    if grep -Eq '(^|[[:space:]])FAIL[[:space:]]' "$log_path"; then
      echo "FAIL $script_path printed a FAIL marker; log: $log_path" >&2
      cat "$log_path" >&2
      return 1
    fi
    echo "PASS $test_name"
    return 0
  else
    local exit_code=$?
    echo "FAIL $script_path exited $exit_code; log: $log_path" >&2
    cat "$log_path" >&2
    return 1
  fi
}

if [[ "$mode" == --native-codec* ]]; then
  editor_log="$run_root/reports/editor-import.log"
  echo "Importing Godot project with the built Linux codec extension"
  if timeout --signal=TERM --kill-after=10s 180s \
    "${godot_command[@]}" --headless --audio-driver Dummy --editor --path "$project_dir" --quit >"$editor_log" 2>&1; then
    if assert_sanitized_codec_loaded "$editor_log"; then
      echo "PASS Godot headless editor import"
      editor_import_result="PASS"
    else
      editor_import_result="FAIL"
      suite_status=1
    fi
  else
    editor_status=$?
    echo "FAIL Godot headless editor import exited $editor_status; log: $editor_log" >&2
    cat "$editor_log" >&2
    editor_import_result="FAIL"
    suite_status=1
  fi
fi

for test_name in "${tests[@]}"; do
  if run_test "$test_name"; then
    test_results+=("$test_name: PASS")
  else
    test_results+=("$test_name: FAIL")
    suite_status=1
  fi
done

if ! assert_no_original_game_assets; then
  asset_guard_result="FAIL"
  suite_status=1
fi
snapshot_status > "$run_root/status.after"
snapshot_tracked_hashes > "$run_root/tracked.after"
if ! cmp -s "$run_root/status.before" "$run_root/status.after"; then
  echo "FAIL Git working-tree status changed during smoke tests:" >&2
  diff -u "$run_root/status.before" "$run_root/status.after" >&2 || true
  status_unchanged="FAIL"
  suite_status=1
fi
if ! cmp -s "$run_root/tracked.before" "$run_root/tracked.after"; then
  echo "FAIL tracked repository content changed during smoke tests:" >&2
  diff -u "$run_root/tracked.before" "$run_root/tracked.after" >&2 || true
  tracked_hashes_unchanged="FAIL"
  suite_status=1
fi

if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
  {
    printf '\n## Asset-free Godot smoke suite: %s\n' "$mode"
    printf -- '- Godot: `%s`\n' "$version_output"
    printf -- '- Protected-resource guard: %s\n' "$asset_guard_result"
    printf -- '- Tracked-file hashes: %s\n' "$tracked_hashes_unchanged"
    printf -- '- Git working-tree status: %s\n' "$status_unchanged"
    printf -- '- Editor import: %s\n' "$editor_import_result"
    printf -- '- Test results (%d):\n' "${#tests[@]}"
    for result in "${test_results[@]}"; do
      printf '  - `%s`\n' "$result"
    done
    if ((suite_status == 0)); then
      printf -- '- Suite result: PASS\n'
    else
      printf -- '- Suite result: FAIL\n'
    fi
  } >> "$GITHUB_STEP_SUMMARY"
fi

if ((suite_status != 0)); then
  echo "Asset-free smoke suite failed; reports: $run_root/reports" >&2
  exit 1
fi
printf 'PASS asset-free suite %s (%d tests); logs: %s\n' \
  "$mode" "${#tests[@]}" "$run_root/reports"
