#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: run_native_real_resource_smokes.sh [--profile-lifecycle | --ui-matrix] <original-game-directory>

Runs the fixed real-resource native runtime smoke allowlist against an isolated,
read-only staged copy of the game and Godot project. The original game directory
is used only to validate/copy resources and compare before/after manifests.
With --profile-lifecycle, replace the normal allowlist with bounded Story
lifecycle rounds and report Godot memory counters plus Linux RSS/PSS samples.
With --ui-matrix, run the original modal, focus, transition, and menu routes
against the same guarded staged fixture.

Set GODOT_BIN to select Godot 4.7. Run roots default to disk-backed /home;
Y2K_RUN_PARENT can explicitly select a writable, allowlisted disk directory
outside the checkout, game, and temporary directories. Y2K_TEST_USER selects
the unprivileged child when run as root; Y2K_KEEP_TEST_ARTIFACTS=1 retains artifacts.
EOF
}

PROFILE_LIFECYCLE=false
UI_MATRIX=false
case "${1:-}" in
  --profile-lifecycle) PROFILE_LIFECYCLE=true; shift ;;
  --ui-matrix) UI_MATRIX=true; shift ;;
esac
if (($# != 1)); then
  usage >&2
  exit 2
fi

GAME_ARG="$1"
find_symlink_component() {
  local path="$1"
  local current="/"
  local component
  local -a components=()
  if [[ "$path" != /* ]]; then
    path="$(pwd -P)/$path"
  fi
  local IFS='/'
  read -r -a components <<< "${path#/}"
  for component in "${components[@]}"; do
    case "$component" in
      ""|.) continue ;;
      ..)
        current="${current%/*}"
        [[ -n "$current" ]] || current="/"
        continue
        ;;
    esac
    if [[ "$current" == "/" ]]; then
      current="/$component"
    else
      current="$current/$component"
    fi
    if [[ -L "$current" ]]; then
      printf '%s\n' "$current"
      return 0
    fi
  done
  return 1
}
if GAME_INPUT_SYMLINK="$(find_symlink_component "$GAME_ARG")"; then
  echo "FAIL Refusing symlinked game-directory path component: $GAME_INPUT_SYMLINK" >&2
  exit 2
fi
if ! GAME_DIR="$(realpath -e -- "$GAME_ARG")" || [[ ! -d "$GAME_DIR" ]]; then
  echo "FAIL Game directory does not exist or is not a directory: $GAME_ARG" >&2
  exit 2
fi
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd -P)"
REPO_ROOT="$(git -C "$PROJECT_DIR" rev-parse --show-toplevel)"
REPO_ROOT="$(cd "$REPO_ROOT" && pwd -P)"
if [[ ! -f "$GAME_DIR/system/yosuga.csx" || ! -f "$GAME_DIR/data1.noa" ]]; then
  echo "FAIL Not an original game resource directory: $GAME_DIR" >&2
  exit 2
fi
if ! GAME_TREE_SYMLINK="$(find "$GAME_DIR" -type l -print -quit)"; then
  echo "FAIL Could not scan the game directory for symlinks: $GAME_DIR" >&2
  exit 2
elif [[ -n "$GAME_TREE_SYMLINK" ]]; then
  echo "FAIL Refusing a game directory containing symlinks: $GAME_TREE_SYMLINK" >&2
  exit 2
fi
if ! PROJECT_TREE_SYMLINK="$(find "$PROJECT_DIR" -type l -print -quit)"; then
  echo "FAIL Could not scan the project tree for symlinks: $PROJECT_DIR" >&2
  exit 2
elif [[ -n "$PROJECT_TREE_SYMLINK" ]]; then
  echo "FAIL Refusing a project tree containing symlinks: $PROJECT_TREE_SYMLINK" >&2
  exit 2
fi

asset_manifest_value() {
  local root="$1"
  (
    cd "$root"
    find . -type f \( -iname '*.noa' -o -iname '*.csx' -o -iname '*.mei' -o -iname '*.eri' -o -iname '*.mio' \) -print0 \
      | LC_ALL=C sort -z \
      | xargs -0 -r sha256sum
  )
}

asset_metadata_value() {
  local root="$1"
  (
    cd "$root"
    find . -type f \( -iname '*.noa' -o -iname '*.csx' -o -iname '*.mei' -o -iname '*.eri' -o -iname '*.mio' \) -print0 \
      | LC_ALL=C sort -z \
      | while IFS= read -r -d '' path; do
          if ! metadata="$(stat -c '%a %u %g %s %y %z %d %i %h' -- "$path")"; then
            echo "FAIL Could not stat protected asset: $path" >&2
            exit 1
          fi
          printf '%s\t%q\n' "$metadata" "$path"
        done
  )
}

path_is_within() {
  local path="${1%/}/"
  local parent="${2%/}/"
  [[ "$path" == "$parent"* ]]
}
source "$SCRIPT_DIR/resource_run_root_policy.sh"

ASSETS_BEFORE=""
METADATA_BEFORE=""
RUN_ROOT=""
KEEP_ARTIFACTS="${Y2K_KEEP_TEST_ARTIFACTS:-0}"
if [[ "$KEEP_ARTIFACTS" != "0" && "$KEEP_ARTIFACTS" != "1" ]]; then
  echo "FAIL Y2K_KEEP_TEST_ARTIFACTS must be 0 or 1" >&2
  exit 2
fi

cleanup() {
  local status=$?
  local assets_after=""
  local metadata_after=""
  local evidence_write_failed=0
  trap - EXIT

  if [[ -n "$ASSETS_BEFORE" ]]; then
    if assets_after="$(asset_manifest_value "$GAME_DIR" 2>/dev/null)"; then
      if [[ "$RUN_ROOT" && -d "$RUN_ROOT" ]]; then
        if ! printf '%s\n' "$assets_after" > "$RUN_ROOT/reports/source-assets.after.sha256"; then
          echo "FAIL Could not write source asset exit manifest" >&2
          status=1
          evidence_write_failed=1
        fi
      fi
      if [[ "$assets_after" == "$ASSETS_BEFORE" && "$evidence_write_failed" -eq 0 ]]; then
        printf 'PASS original game asset content unchanged on exit (%s entries; manifest sha256 %s).\n' \
          "$(wc -l <<< "$ASSETS_BEFORE" | tr -d ' ')" \
          "$(printf '%s\n' "$ASSETS_BEFORE" | sha256sum | cut -d' ' -f1)"
      elif [[ "$assets_after" != "$ASSETS_BEFORE" ]]; then
        echo "FAIL Original game asset content manifest changed on exit" >&2
        if [[ "$RUN_ROOT" && -f "$RUN_ROOT/reports/source-assets.before.sha256" \
            && -f "$RUN_ROOT/reports/source-assets.after.sha256" ]]; then
          diff -u "$RUN_ROOT/reports/source-assets.before.sha256" "$RUN_ROOT/reports/source-assets.after.sha256" >&2 || true
        fi
        status=1
      fi
    else
      echo "FAIL Could not re-hash original game assets on exit" >&2
      status=1
    fi
  else
    echo "FAIL Original asset baseline unavailable; runtime was not started" >&2
    status=1
  fi

  if [[ -n "$METADATA_BEFORE" ]]; then
    if metadata_after="$(asset_metadata_value "$GAME_DIR" 2>/dev/null)"; then
      if [[ "$RUN_ROOT" && -d "$RUN_ROOT" ]]; then
        if ! printf '%s\n' "$metadata_after" > "$RUN_ROOT/reports/source-assets.metadata.after.tsv"; then
          echo "FAIL Could not write source asset metadata exit manifest" >&2
          status=1
          evidence_write_failed=1
        fi
      fi
      if [[ "$metadata_after" == "$METADATA_BEFORE" && "$evidence_write_failed" -eq 0 ]]; then
        echo "PASS original asset permissions/ownership/identity metadata unchanged on exit."
      elif [[ "$metadata_after" != "$METADATA_BEFORE" ]]; then
        echo "FAIL Original game asset metadata changed on exit" >&2
        if [[ "$RUN_ROOT" && -f "$RUN_ROOT/reports/source-assets.metadata.before.tsv" \
            && -f "$RUN_ROOT/reports/source-assets.metadata.after.tsv" ]]; then
          diff -u "$RUN_ROOT/reports/source-assets.metadata.before.tsv" \
            "$RUN_ROOT/reports/source-assets.metadata.after.tsv" >&2 || true
        fi
        status=1
      fi
    else
      echo "FAIL Could not re-stat original game assets on exit" >&2
      status=1
    fi
  else
    echo "FAIL Original asset metadata baseline unavailable; runtime was not started" >&2
    status=1
  fi

  if [[ "$RUN_ROOT" && -d "$RUN_ROOT" ]]; then
    if [[ "$status" -eq 0 && "$KEEP_ARTIFACTS" != "1" ]]; then
      if ! chmod -R u+rwX -- "$RUN_ROOT"; then
        echo "FAIL Could not make the staged run root cleanup-writable: $RUN_ROOT" >&2
        status=1
      fi
      if [[ "$status" -eq 0 ]] && ! rm -rf -- "$RUN_ROOT"; then
        echo "FAIL Could not remove successful staged run root: $RUN_ROOT" >&2
        status=1
      fi
    fi
    if [[ -d "$RUN_ROOT" ]]; then
      printf 'Test artifacts preserved at: %s\n' "$RUN_ROOT" >&2
    fi
  fi
  exit "$status"
}

if ! ASSETS_BEFORE="$(asset_manifest_value "$GAME_DIR")"; then
  echo "FAIL Could not create original game asset content baseline" >&2
  exit 2
fi
if [[ -z "$ASSETS_BEFORE" ]]; then
  echo "FAIL No protected game assets found under $GAME_DIR" >&2
  exit 2
fi
if ! METADATA_BEFORE="$(asset_metadata_value "$GAME_DIR")"; then
  echo "FAIL Could not create original game asset metadata baseline" >&2
  exit 2
fi
trap cleanup EXIT
ASSET_COUNT="$(wc -l <<< "$ASSETS_BEFORE" | tr -d ' ')"

GODOT_BIN="${GODOT_BIN:-godot}"
if ! command -v -- "$GODOT_BIN" >/dev/null 2>&1; then
  echo "FAIL Godot executable not found: $GODOT_BIN" >&2
  exit 2
fi
GODOT_BIN="$(realpath -e -- "$(command -v -- "$GODOT_BIN")")"
if ! GODOT_VERSION="$("$GODOT_BIN" --version 2>&1)"; then
  echo "FAIL Could not query Godot version: $GODOT_BIN" >&2
  exit 2
fi
if [[ "$GODOT_VERSION" != 4.7.stable.official* ]]; then
  echo "FAIL Expected Godot 4.7 stable, got: $GODOT_VERSION" >&2
  exit 2
fi
if ! command -v timeout >/dev/null 2>&1; then
  echo "FAIL timeout is required" >&2
  exit 2
fi

TEST_USER=""
TEST_UID="$(id -u)"
TEST_GID="$(id -g)"
RUN_AS_UNPRIVILEGED=0
if [[ "$EUID" -eq 0 ]]; then
  if ! command -v runuser >/dev/null 2>&1; then
    echo "FAIL Root execution requires runuser to enforce read-only staged resources" >&2
    exit 2
  fi
  TEST_USER="${Y2K_TEST_USER:-nobody}"
  if ! id "$TEST_USER" >/dev/null 2>&1; then
    echo "FAIL Test user does not exist: $TEST_USER" >&2
    exit 2
  fi
  TEST_UID="$(id -u "$TEST_USER")"
  TEST_GID="$(id -g "$TEST_USER")"
  if [[ "$TEST_UID" -eq 0 ]]; then
    echo "FAIL Y2K_TEST_USER must be an unprivileged account" >&2
    exit 2
  fi
  if ! runuser -u "$TEST_USER" -- test -x "$GODOT_BIN"; then
    echo "FAIL Godot executable is not accessible to test user $TEST_USER: $GODOT_BIN" >&2
    exit 2
  fi
  RUN_AS_UNPRIVILEGED=1
fi

if ! RUN_ROOT="$(y2k_create_resource_run_root "yzk-native-real-resource" "$REPO_ROOT" "$GAME_DIR" "$PROJECT_DIR")"; then
  exit 2
fi
chmod 700 "$RUN_ROOT"
mkdir -p "$RUN_ROOT/reports" "$RUN_ROOT/tmp" "$RUN_ROOT/home" "$RUN_ROOT/xdg-config" \
  "$RUN_ROOT/xdg-data" "$RUN_ROOT/xdg-cache" "$RUN_ROOT/xdg-state"
if ! printf '%s\n' "$ASSETS_BEFORE" > "$RUN_ROOT/reports/source-assets.before.sha256"; then
  echo "FAIL Could not write source asset baseline" >&2
  exit 2
fi
if ! printf '%s\n' "$METADATA_BEFORE" > "$RUN_ROOT/reports/source-assets.metadata.before.tsv"; then
  echo "FAIL Could not write source asset metadata baseline" >&2
  exit 2
fi
if ! printf 'Godot: %s\nProtected source assets: %s\n' "$GODOT_VERSION" "$ASSET_COUNT" \
    > "$RUN_ROOT/reports/summary.txt"; then
  echo "FAIL Could not write runner summary baseline" >&2
  exit 2
fi

if [[ "$RUN_AS_UNPRIVILEGED" -eq 1 ]]; then
  chgrp "$TEST_GID" "$RUN_ROOT"
  chmod 750 "$RUN_ROOT"
  if ! runuser -u "$TEST_USER" -- test -x "$RUN_ROOT"; then
    echo "FAIL Run root is not accessible to test user $TEST_USER: $RUN_ROOT" >&2
    exit 2
  fi
  chown -R "$TEST_UID:$TEST_GID" "$RUN_ROOT/home" "$RUN_ROOT/xdg-config" "$RUN_ROOT/xdg-data" \
    "$RUN_ROOT/xdg-cache" "$RUN_ROOT/xdg-state" "$RUN_ROOT/tmp"
  chmod 700 "$RUN_ROOT/home" "$RUN_ROOT/xdg-config" "$RUN_ROOT/xdg-data" \
    "$RUN_ROOT/xdg-cache" "$RUN_ROOT/xdg-state" "$RUN_ROOT/tmp"
else
  chmod 700 "$RUN_ROOT/home" "$RUN_ROOT/xdg-config" "$RUN_ROOT/xdg-data" \
    "$RUN_ROOT/xdg-cache" "$RUN_ROOT/xdg-state" "$RUN_ROOT/tmp"
fi

GAME_COPY="$RUN_ROOT/game"
PROJECT_COPY="$RUN_ROOT/project"
cp -a --reflink=auto -- "$GAME_DIR" "$GAME_COPY"
cp -a --reflink=auto -- "$PROJECT_DIR" "$PROJECT_COPY"
if [[ -L "$PROJECT_COPY/.godot" ]]; then
  echo "FAIL Staged .godot must not be a symlink" >&2
  exit 2
fi
if [[ ! -f "$PROJECT_COPY/tools/bin/linux/libyzk_codec.so" ]]; then
  echo "FAIL Build the Linux yzk_codec extension before running real-resource tests" >&2
  exit 2
fi
mkdir -p "$PROJECT_COPY/.godot"
# --script does not discover GDExtensions in a clean Godot checkout.
# Initialize only the staged registry, replacing rather than following any
# existing cache link. Original project/runtime files stay untouched.
extension_registry="$(mktemp --tmpdir="$PROJECT_COPY/.godot" extension-list.XXXXXX)"
printf '%s\n' 'res://tools/yzk_codec.gdextension' > "$extension_registry"
mv -fT -- "$extension_registry" "$PROJECT_COPY/.godot/extension_list.cfg"
chmod -R a+rX,a-w -- "$GAME_COPY" "$PROJECT_COPY"
if [[ "$RUN_AS_UNPRIVILEGED" -eq 1 ]]; then
  chown -R "$TEST_UID:$TEST_GID" "$PROJECT_COPY/.godot"
fi
chmod -R u+rwX -- "$PROJECT_COPY/.godot"

if ! asset_manifest_value "$GAME_COPY" > "$RUN_ROOT/reports/assets-staged.sha256"; then
  echo "FAIL Could not write staged asset manifest" >&2
  exit 2
fi
if ! cmp -s "$RUN_ROOT/reports/source-assets.before.sha256" "$RUN_ROOT/reports/assets-staged.sha256"; then
  echo "FAIL Staged game resources do not match the original source manifest" >&2
  diff -u "$RUN_ROOT/reports/source-assets.before.sha256" "$RUN_ROOT/reports/assets-staged.sha256" >&2 || true
  exit 1
fi

run_as_test_user() {
  if [[ "$RUN_AS_UNPRIVILEGED" -eq 1 ]]; then
    runuser -u "$TEST_USER" -- "$@"
  else
    "$@"
  fi
}
if ! writable_path="$(run_as_test_user find "$GAME_COPY" -writable -print -quit)"; then
  echo "FAIL Could not verify staged game permissions as the test process" >&2
  exit 1
elif [[ -n "$writable_path" ]]; then
  echo "FAIL Staged game copy is writable by the test process: $writable_path" >&2
  exit 1
fi
if ! writable_path="$(run_as_test_user find "$PROJECT_COPY" -path "$PROJECT_COPY/.godot" -prune -o -writable -print -quit)"; then
  echo "FAIL Could not verify staged project permissions as the test process" >&2
  exit 1
elif [[ -n "$writable_path" ]]; then
  echo "FAIL Staged project source is writable by the test process: $writable_path" >&2
  exit 1
fi
for writable_dir in "$PROJECT_COPY/.godot" "$RUN_ROOT/home" "$RUN_ROOT/xdg-config" \
    "$RUN_ROOT/xdg-data" "$RUN_ROOT/xdg-cache" "$RUN_ROOT/xdg-state" "$RUN_ROOT/tmp"; do
  if ! run_as_test_user test -w "$writable_dir"; then
    echo "FAIL Test process cannot write isolated runtime directory: $writable_dir" >&2
    exit 1
  fi
done

if [[ "$RUN_AS_UNPRIVILEGED" -eq 1 ]]; then
  printf 'RUNNER_SECURITY child_user=%s staged_game_readonly=true staged_project_source_readonly=true staged_godot_cache_writable=true source_metadata_guard=true\n' "$TEST_USER"
else
  printf 'RUNNER_SECURITY child_user=%s staged_game_readonly_by_mode=true staged_project_source_readonly_by_mode=true staged_godot_cache_writable=true source_metadata_guard=true; same-owner chmod is possible\n' "$(id -un)"
fi
if [[ "$PROFILE_LIFECYCLE" == true ]]; then
  if ! command -v python3 >/dev/null 2>&1; then
    echo "FAIL Python 3 is required for the lifecycle profiler" >&2
    exit 2
  fi
  profile_report="$RUN_ROOT/reports/story-lifecycle-profile.log"
  if run_as_test_user bash -c 'cd -- "$1" || exit 125; shift; exec "$@"' _ "$PROJECT_COPY" \
      env HOME="$RUN_ROOT/home" TMPDIR="$RUN_ROOT/tmp" \
      XDG_CONFIG_HOME="$RUN_ROOT/xdg-config" XDG_DATA_HOME="$RUN_ROOT/xdg-data" \
      XDG_CACHE_HOME="$RUN_ROOT/xdg-cache" XDG_STATE_HOME="$RUN_ROOT/xdg-state" \
      YOSUGA_GAME_DIR="$GAME_COPY" GODOT_SILENCE_ROOT_WARNING=1 PYTHONDONTWRITEBYTECODE=1 \
      timeout --signal=TERM --kill-after=10s 330s \
      python3 tests/profile_story_lifecycle.py "$GODOT_BIN" "$GAME_COPY" > "$profile_report" 2>&1; then
    cat -- "$profile_report"
    printf 'PASS isolated Story lifecycle profiling rounds.\n' >> "$RUN_ROOT/reports/summary.txt"
    exit 0
  else
    profile_status=$?
    cat -- "$profile_report" >&2
    printf 'FAIL Story lifecycle profiler exited %d; report: %s\n' "$profile_status" "$profile_report" >&2
    exit 1
  fi
fi

tests=(native_title_player native_story_compositor native_story_selection native_story_config native_adv_screen_sprite mei_fullstream bustup)
if [[ "$UI_MATRIX" == true ]]; then
  tests=(native_modal_focus native_gallery_receiver_scope title_saveload native_scroll_appearance native_dialogue_reveal native_story_body_input native_story_history_scroll native_quick_load_mask native_save_slot_layout native_save_window_thumbnail native_save_scroll_position native_story_config story_window_frame_batch ui_route_config ui_route_save ui_route_load ui_route_history native_story_surface_contract native_runtime_replay native_authored_font native_window_cursor authored_group_mask_lr authored_group_mask_circle)
fi
status=0
for name in "${tests[@]}"; do
  log="$RUN_ROOT/reports/$name.log"
  script="res://tests/${name}_smoke.gd"
  declare -a extra_args=()
  declare -a godot_args=()
  route=""
  if [[ "$UI_MATRIX" == true ]]; then
    godot_args=(--max-fps 90)
    case "$name" in
      story_window_frame_batch) extra_args=(--measure-close) ;;
      native_quick_load_mask) extra_args=(--title) ;;
      authored_group_mask_lr) script=res://tests/native_authored_group_mask_smoke.gd; extra_args=(00_A001) ;;
      authored_group_mask_circle) script=res://tests/native_authored_group_mask_smoke.gd; extra_args=(00_A003) ;;
      ui_route_config) route=ID_CONFIG ;;
      ui_route_save) route=ID_SAVE ;;
      ui_route_load) route=ID_LOAD ;;
      ui_route_history) route=ID_HISTORY ;;
    esac
    if [[ -n "$route" ]]; then
      script="res://tests/native_story_menu_routing_smoke.gd"
    fi
  fi
  if ! : > "$log"; then
    echo "FAIL Could not create smoke log: $log" >&2
    exit 2
  fi
  printf 'Running %s\n' "$script"
  if run_as_test_user bash -c 'cd -- "$1" || exit 125; shift; exec "$@"' _ "$PROJECT_COPY" \
      env HOME="$RUN_ROOT/home" TMPDIR="$RUN_ROOT/tmp" \
      XDG_CONFIG_HOME="$RUN_ROOT/xdg-config" XDG_DATA_HOME="$RUN_ROOT/xdg-data" \
      XDG_CACHE_HOME="$RUN_ROOT/xdg-cache" XDG_STATE_HOME="$RUN_ROOT/xdg-state" \
      YOSUGA_GAME_DIR="$GAME_COPY" GODOT_SILENCE_ROOT_WARNING=1 Y2K_STORY_MENU_TEST_COMMAND="$route" \
      timeout --signal=TERM --kill-after=10s 900s \
      "$GODOT_BIN" --headless --audio-driver Dummy "${godot_args[@]}" --path "$PROJECT_COPY" --script "$script" -- "$GAME_COPY" "${extra_args[@]}" \
      > "$log" 2>&1; then
    if grep -Eq '(^|[[:space:]])FAIL([:[:space:]]|$)' "$log" \
        || ! grep -Eq '(^|[[:space:]])PASS[[:space:]]' "$log"; then
      echo "FAIL $name did not produce a clean PASS marker; log=$log" >&2
      tail -80 "$log" >&2 || true
      status=1
      break
    fi
    printf 'PASS %s\n' "$name"
    if ! printf 'PASS %s\n' "$name" >> "$RUN_ROOT/reports/summary.txt"; then
      echo "FAIL Could not append $name result to runner summary" >&2
      exit 2
    fi
  else
    exit_code=$?
    echo "FAIL $name exited $exit_code; log=$log" >&2
    tail -100 "$log" >&2 || true
    status=1
    break
  fi
done
if [[ "$status" -ne 0 ]]; then
  exit "$status"
fi
printf 'PASS real-resource native smoke allowlist (%s tests).\n' "${#tests[@]}"
if ! printf 'PASS real-resource native smoke allowlist (%s tests).\n' "${#tests[@]}" \
    >> "$RUN_ROOT/reports/summary.txt"; then
  echo "FAIL Could not append allowlist result to runner summary" >&2
  exit 2
fi
if [[ "$KEEP_ARTIFACTS" == "1" ]]; then
  printf 'Test artifacts retained at: %s\n' "$RUN_ROOT"
fi
