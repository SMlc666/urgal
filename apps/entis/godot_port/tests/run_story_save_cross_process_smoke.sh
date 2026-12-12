#!/usr/bin/env bash
set -euo pipefail

MODE=smoke
if [[ ${1:-} == --release-route ]]; then
  MODE=route
  shift
fi
if [[ $# -ne 1 ]]; then
  echo "Usage: $0 [--release-route] <original-game-directory>" >&2
  echo "Y2K_STORY_CHILD_TIMEOUT_SECONDS bounds each child (smoke: 1-900 s, default 900; release-route: 1-3600 s, default 2700)." >&2
  exit 2
fi

# Validate the budget before reserving disk or copying original assets.
CHILD_TIMEOUT_DEFAULT=900
CHILD_TIMEOUT_MAX=900
if [[ "$MODE" == route ]]; then
  CHILD_TIMEOUT_DEFAULT=2700
  CHILD_TIMEOUT_MAX=3600
fi
CHILD_TIMEOUT_SECONDS="${Y2K_STORY_CHILD_TIMEOUT_SECONDS-$CHILD_TIMEOUT_DEFAULT}"


GAME_ARG="$1"
GAME_INPUT_SYMLINK=""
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
GAME_DIR="$(realpath -e -- "$GAME_ARG")"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd -P)"
GODOT_BIN="${GODOT_BIN:-godot}"
KEEP_ARTIFACTS="${Y2K_KEEP_TEST_ARTIFACTS:-0}"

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

cleanup() {
  local status=$?
  local assets_after=""
  local metadata_after=""
  local evidence_write_failed=0
  trap - EXIT

  if [[ -n "$ASSETS_BEFORE" ]]; then
    if assets_after="$(asset_manifest_value "$GAME_DIR" 2>/dev/null)"; then
      if [[ "$RUN_ROOT" && -d "$RUN_ROOT" ]]; then
        if ! printf '%s\n' "$assets_after" > "$RUN_ROOT/assets-after-exit.sha256"; then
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
        if [[ "$RUN_ROOT" && -f "$RUN_ROOT/assets-before.sha256" && -f "$RUN_ROOT/assets-after-exit.sha256" ]]; then
          diff -u "$RUN_ROOT/assets-before.sha256" "$RUN_ROOT/assets-after-exit.sha256" >&2 || true
        else
          printf '%s\n---\n%s\n' "$ASSETS_BEFORE" "$assets_after" >&2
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
        if ! printf '%s\n' "$metadata_after" > "$RUN_ROOT/asset-metadata-after-exit.tsv"; then
          echo "FAIL Could not write source asset metadata exit manifest" >&2
          status=1
          evidence_write_failed=1
        fi
      fi
      if [[ "$metadata_after" == "$METADATA_BEFORE" && "$evidence_write_failed" -eq 0 ]]; then
        echo "PASS original asset permissions/ownership/identity metadata unchanged on exit."
      elif [[ "$metadata_after" != "$METADATA_BEFORE" ]]; then
        echo "FAIL Original game asset metadata changed on exit" >&2
        if [[ "$RUN_ROOT" && -f "$RUN_ROOT/asset-metadata-before.tsv" && -f "$RUN_ROOT/asset-metadata-after-exit.tsv" ]]; then
          diff -u "$RUN_ROOT/asset-metadata-before.tsv" "$RUN_ROOT/asset-metadata-after-exit.tsv" >&2 || true
        else
          printf '%s\n---\n%s\n' "$METADATA_BEFORE" "$metadata_after" >&2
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
trap cleanup EXIT

# Baseline and trap are established before Godot/user preflight and staging, so
# dependency/setup failures after a valid source-tree check still verify assets.
if ! ASSETS_BEFORE="$(asset_manifest_value "$GAME_DIR")"; then
  echo "FAIL Could not create original game asset content baseline" >&2
  exit 2
fi
if ! METADATA_BEFORE="$(asset_metadata_value "$GAME_DIR")"; then
  echo "FAIL Could not create original game asset metadata baseline" >&2
  exit 2
fi
ASSET_COUNT="$(wc -l <<< "$ASSETS_BEFORE" | tr -d ' ')"
if [[ "$ASSET_COUNT" -eq 0 ]]; then
  echo "FAIL No protected game assets found under $GAME_DIR" >&2
  exit 1
fi

REPO_ROOT="$(git -C "$PROJECT_DIR" rev-parse --show-toplevel)"
REPO_ROOT="$(cd "$REPO_ROOT" && pwd -P)"
if ! RUN_ROOT="$(y2k_create_resource_run_root "yzk-story-save-cross-process" "$REPO_ROOT" "$GAME_DIR" "$PROJECT_DIR")"; then
  exit 2
fi
if ! chmod 700 "$RUN_ROOT"; then
  echo "FAIL Could not secure run root: $RUN_ROOT" >&2
  exit 2
fi
if ! printf '%s\n' "$ASSETS_BEFORE" > "$RUN_ROOT/assets-before.sha256"; then
  echo "FAIL Could not write source asset baseline" >&2
  exit 2
fi
if ! printf '%s\n' "$METADATA_BEFORE" > "$RUN_ROOT/asset-metadata-before.tsv"; then
  echo "FAIL Could not write source asset metadata baseline" >&2
  exit 2
fi

if [[ ! "$CHILD_TIMEOUT_SECONDS" =~ ^[1-9][0-9]{0,3}$ ]] || ((CHILD_TIMEOUT_SECONDS > CHILD_TIMEOUT_MAX)); then
  echo "FAIL Y2K_STORY_CHILD_TIMEOUT_SECONDS must be an integer from 1 through $CHILD_TIMEOUT_MAX in $MODE mode" >&2
  exit 2
fi

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
  echo "FAIL Godot executable not found: $GODOT_BIN" >&2
  exit 2
fi
GODOT_BIN="$(realpath -e -- "$(command -v "$GODOT_BIN")")"

if ! TIMEOUT_BIN="$(command -v timeout)"; then
  echo "FAIL GNU timeout is required" >&2
  exit 2
fi
TEST_USER=""
TEST_UID="$(id -u)"
TEST_GID="$(id -g)"
RUN_AS_UNPRIVILEGED=0
if [[ "$EUID" -eq 0 ]]; then
  if ! command -v runuser >/dev/null 2>&1; then
    echo "FAIL Root execution requires runuser to enforce read-only asset access" >&2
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
  chgrp "$TEST_GID" "$RUN_ROOT"
  chmod 750 "$RUN_ROOT"
  if ! runuser -u "$TEST_USER" -- test -x "$RUN_ROOT"; then
    echo "FAIL Sandbox run root is not accessible to test user $TEST_USER: $RUN_ROOT" >&2
    exit 2
  fi
  RUN_AS_UNPRIVILEGED=1
fi

GAME_COPY="$RUN_ROOT/game"
PROJECT_COPY="$RUN_ROOT/project"
SCRIPT_COPY="$PROJECT_COPY/tests/native_story_save_cross_process_smoke.gd"
if [[ "$MODE" == route ]]; then
  SCRIPT_COPY="$PROJECT_COPY/tests/native_story_release_route.gd"
fi

# Ordinary/reflink copies prevent any test-side operation (including chmod)
# from changing source files or their inode metadata.
cp -a --reflink=auto -- "$GAME_DIR" "$GAME_COPY"
cp -a --reflink=auto -- "$PROJECT_DIR" "$PROJECT_COPY"
mkdir -p "$PROJECT_COPY/.godot"
chmod -R a-w -- "$GAME_COPY" "$PROJECT_COPY"
if [[ "$EUID" -eq 0 ]]; then
  chown -R "$TEST_UID:$TEST_GID" "$PROJECT_COPY/.godot"
fi
chmod -R u+rwX -- "$PROJECT_COPY/.godot"
mkdir -p "$RUN_ROOT/home" "$RUN_ROOT/xdg-config" "$RUN_ROOT/xdg-data" "$RUN_ROOT/xdg-cache"
chmod 700 "$RUN_ROOT/home" "$RUN_ROOT/xdg-config" "$RUN_ROOT/xdg-data" "$RUN_ROOT/xdg-cache"
if [[ "$EUID" -eq 0 ]]; then
  chown -R "$TEST_UID:$TEST_GID" "$RUN_ROOT/home" "$RUN_ROOT/xdg-config" "$RUN_ROOT/xdg-data" "$RUN_ROOT/xdg-cache"
fi

if ! asset_manifest_value "$GAME_COPY" > "$RUN_ROOT/assets-staged.sha256"; then
  echo "FAIL Could not write staged asset manifest" >&2
  exit 2
fi
if ! cmp -s "$RUN_ROOT/assets-before.sha256" "$RUN_ROOT/assets-staged.sha256"; then
  echo "FAIL Staged game resources do not match the original asset manifest" >&2
  diff -u "$RUN_ROOT/assets-before.sha256" "$RUN_ROOT/assets-staged.sha256" >&2 || true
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
  echo "FAIL Could not verify staged game permissions as the test process; refusing to run" >&2
  exit 1
elif [[ -n "$writable_path" ]]; then
  echo "FAIL Staged game copy is writable by the test process; refusing to run: $writable_path" >&2
  exit 1
fi
if ! writable_path="$(run_as_test_user find "$PROJECT_COPY" -path "$PROJECT_COPY/.godot" -prune -o -writable -print -quit)"; then
  echo "FAIL Could not verify staged project permissions as the test process; refusing to run" >&2
  exit 1
elif [[ -n "$writable_path" ]]; then
  echo "FAIL Staged project source is writable by the test process; refusing to run: $writable_path" >&2
  exit 1
fi
for writable_dir in "$RUN_ROOT/home" "$RUN_ROOT/xdg-config" "$RUN_ROOT/xdg-data" "$RUN_ROOT/xdg-cache" "$PROJECT_COPY/.godot"; do
  if ! run_as_test_user test -w "$writable_dir"; then
    echo "FAIL Test process cannot write its isolated runtime directory: $writable_dir" >&2
    exit 1
  fi
done
if [[ "$RUN_AS_UNPRIVILEGED" -eq 1 ]]; then
  printf 'RUNNER_SECURITY child_user=%s root=%s staged_game_readonly=true source_metadata_guard=true\n' \
    "$TEST_USER" "$RUN_ROOT"
else
  printf 'RUNNER_SECURITY child_user=%s staged_game_readonly=true source_metadata_guard=true (original install remains isolated by copy)\n' \
    "$(id -un)"
fi

SAVE_DIR="user://test_saves/story_cross_process_$$"
LAST_CHILD_PID=""
run_child() {
  local stage="$1"
  local log_path="$2"
  if ! : > "$log_path"; then
    echo "FAIL Could not create child log: $log_path" >&2
    return 1
  fi
  local -a command_line=(
    env HOME="$RUN_ROOT/home"
    XDG_CONFIG_HOME="$RUN_ROOT/xdg-config"
    XDG_DATA_HOME="$RUN_ROOT/xdg-data"
    XDG_CACHE_HOME="$RUN_ROOT/xdg-cache"
    GODOT_SILENCE_ROOT_WARNING=1
    "$TIMEOUT_BIN" --signal=TERM --kill-after=10s "${CHILD_TIMEOUT_SECONDS}s"
    "$GODOT_BIN" --headless --audio-driver Dummy --path "$PROJECT_COPY"
    --script "$SCRIPT_COPY" -- "$stage" "$GAME_COPY" "$SAVE_DIR"
  )
  if [[ "$RUN_AS_UNPRIVILEGED" -eq 1 ]]; then
    command_line=(runuser -u "$TEST_USER" -- "${command_line[@]}")
  fi
  (
    cd -- "$PROJECT_COPY" || exit 125
    exec "${command_line[@]}"
  ) > "$log_path" 2>&1 &
  LAST_CHILD_PID=$!
}

fail_with_log() {
  local label="$1"
  local log_path="$2"
  echo "FAIL $label; log: $log_path" >&2
  if [[ -f "$log_path" ]]; then
    if [[ "$MODE" == route ]]; then
      grep -E '^(FAIL route:|PASS STORY_|ROUTE_|SCRIPT ERROR:)' "$log_path" >&2 || true
    else
      cat "$log_path" >&2
    fi
  fi
  exit 1
}

CHILD1_LOG="$RUN_ROOT/child1-save.log"
run_child save "$CHILD1_LOG"
CHILD1_RUNNER_PID="$LAST_CHILD_PID"
set +e
wait "$CHILD1_RUNNER_PID"
CHILD1_STATUS=$?
set -e
if [[ "$CHILD1_STATUS" -eq 124 ]]; then
  fail_with_log "Story save child exceeded its ${CHILD_TIMEOUT_SECONDS}s watchdog" "$CHILD1_LOG"
fi
if [[ "$CHILD1_STATUS" -ne 0 ]] || ! grep -q '^PASS STORY_SAVE_CHILD ' "$CHILD1_LOG"; then
  fail_with_log "Story save child exited with status $CHILD1_STATUS" "$CHILD1_LOG"
fi
CHILD1_REPORTED_PID="$(grep -m1 -o 'CHILD_PID=[0-9]*' "$CHILD1_LOG" | cut -d= -f2)"
if [[ -z "$CHILD1_REPORTED_PID" ]]; then
  fail_with_log "Child 1 did not report its Godot process ID" "$CHILD1_LOG"
fi
SAVE_ABS="$(grep -m1 '^CHILD1_SAVE_ABS=' "$CHILD1_LOG" | cut -d= -f2-)"
EXPECTED_ABS="$(grep -m1 '^CHILD1_EXPECTED=' "$CHILD1_LOG" | cut -d= -f2-)"
if [[ -z "$SAVE_ABS" || -z "$EXPECTED_ABS" ]]; then
  fail_with_log "Child 1 did not report its persistent save paths" "$CHILD1_LOG"
fi
SAVE_ABS="$(realpath -e -- "$SAVE_ABS")"
EXPECTED_ABS="$(realpath -e -- "$EXPECTED_ABS")"
case "$SAVE_ABS/" in
  "$RUN_ROOT/xdg-data/"*) ;;
  *) fail_with_log "Child 1 save path escaped the isolated XDG data root: $SAVE_ABS" "$CHILD1_LOG" ;;
esac
# The GDScript child validates the manifest-referenced thumbnail; its basename is not fixed here.
for file in Save003.dat system.dat story-save-expected.json; do
  if [[ ! -s "$SAVE_ABS/$file" ]]; then
    fail_with_log "Child 1 artifact missing or empty: $SAVE_ABS/$file" "$CHILD1_LOG"
  fi
done
if [[ "$EXPECTED_ABS" != "$SAVE_ABS/story-save-expected.json" ]]; then
  fail_with_log "Child 1 expected-state path mismatch" "$CHILD1_LOG"
fi
printf 'CHILD1_EXITED godot_pid=%s runner_pid=%s save_dir=%s\n' "$CHILD1_REPORTED_PID" "$CHILD1_RUNNER_PID" "$SAVE_ABS"

CHILD2_LOG="$RUN_ROOT/child2-restore.log"
run_child restore "$CHILD2_LOG"
CHILD2_RUNNER_PID="$LAST_CHILD_PID"
set +e
wait "$CHILD2_RUNNER_PID"
CHILD2_STATUS=$?
set -e
if [[ "$CHILD2_STATUS" -eq 124 ]]; then
  fail_with_log "Story restore child exceeded its ${CHILD_TIMEOUT_SECONDS}s watchdog" "$CHILD2_LOG"
fi
if [[ "$CHILD2_STATUS" -ne 0 ]] || ! grep -q '^PASS STORY_RESTORE_CHILD ' "$CHILD2_LOG"; then
  fail_with_log "Story restore child exited with status $CHILD2_STATUS" "$CHILD2_LOG"
fi
CHILD2_REPORTED_PID="$(grep -m1 -o 'CHILD_PID=[0-9]*' "$CHILD2_LOG" | cut -d= -f2)"
if [[ -z "$CHILD2_REPORTED_PID" ]]; then
  fail_with_log "Child 2 did not report its Godot process ID" "$CHILD2_LOG"
fi
if [[ "$CHILD1_REPORTED_PID" == "$CHILD2_REPORTED_PID" ]]; then
  fail_with_log "Story restore did not use a distinct Godot process" "$CHILD2_LOG"
fi

if [[ "$MODE" == route ]]; then
  if ! grep -q '^PASS ROUTE_TERMINAL ' "$CHILD2_LOG"; then
    fail_with_log "Release route did not return normally to Title" "$CHILD2_LOG"
  fi
  grep -E '^(ROUTE_SCENE|ROUTE_CHOICE|PASS STORY_SAVE_CHILD route_checkpoint|PASS ROUTE_TERMINAL) ' "$CHILD1_LOG" "$CHILD2_LOG" | sed 's|^[^:]*:||'
fi
printf 'PASS Story save/restore crossed distinct Godot processes (%s -> %s); child 1 exited before child 2 launched.\n' \
  "$CHILD1_REPORTED_PID" "$CHILD2_REPORTED_PID"
printf 'PASS Save003.dat, manifest-referenced thumbnail, system.dat and restored ScenarioLoop state verified.\n'
printf 'PASS %s byte-identical original resources staged into a read-only test copy.\n' "$ASSET_COUNT"
if [[ "$KEEP_ARTIFACTS" == "1" ]]; then
  printf 'Artifacts: %s\n' "$RUN_ROOT"
fi
