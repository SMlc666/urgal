#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_ROOT="$(git -C "$SCRIPT_DIR/.." rev-parse --show-toplevel)"
RUNNER="$SCRIPT_DIR/run_native_real_resource_smokes.sh"
STORY_RUNNER="$SCRIPT_DIR/run_story_save_cross_process_smoke.sh"
source "$SCRIPT_DIR/resource_run_root_policy.sh"

MODE="${1:-all}"
if [[ $# -gt 1 ]]; then
  echo "Usage: $0 [--policy-only|--godot-probes-only]" >&2
  exit 2
fi
RUN_GODOT_PROBES=true
RUN_POLICY_GUARDS=true
case "$MODE" in
  all) ;;
  --policy-only) RUN_GODOT_PROBES=false ;;
  --godot-probes-only) RUN_POLICY_GUARDS=false ;;
  *)
    echo "Usage: $0 [--policy-only|--godot-probes-only]" >&2
    exit 2
    ;;
esac

FIXTURE_ROOT="$(y2k_create_resource_run_root "yzk-real-resource-runner-guard" "$REPO_ROOT")"
FIXTURE_FSTYPE="$(stat -f -c '%T' -- "$FIXTURE_ROOT")"
if ! y2k_is_disk_backed_filesystem "$FIXTURE_FSTYPE"; then
  echo "FAIL Guard fixture root filesystem is not on the disk-backed allowlist: $FIXTURE_ROOT ($FIXTURE_FSTYPE)" >&2
  exit 2
fi
echo "PASS runner guard fixture uses an allowlisted disk filesystem ($FIXTURE_FSTYPE)"
if [[ ${Y2K_RUN_PARENT+x} ]]; then
  FIXTURE_PARENT="$(realpath -e -- "$Y2K_RUN_PARENT")"
else
  FIXTURE_PARENT="$(realpath -e -- /home)"
fi
if ! y2k_path_is_within "$FIXTURE_ROOT" "$FIXTURE_PARENT"; then
  echo "FAIL Guard fixture root escaped configured parent: $FIXTURE_ROOT" >&2
  exit 2
fi
chmod 755 "$FIXTURE_ROOT"
GAME_DIR="$FIXTURE_ROOT/game"
RUN_PARENT="$FIXTURE_ROOT/runs"
mkdir -p "$GAME_DIR/system" "$RUN_PARENT"
chmod 755 "$GAME_DIR" "$GAME_DIR/system" "$RUN_PARENT"
printf 'synthetic protected NOA fixture\n' > "$GAME_DIR/data1.noa"
printf 'synthetic protected CSX fixture\n' > "$GAME_DIR/system/yosuga.csx"
printf 'synthetic protected MEI fixture\n' > "$GAME_DIR/opening.mei"

PRESERVED_ROOTS=()
cleanup() {
  local status=$?
  trap - EXIT
  for root in "${PRESERVED_ROOTS[@]}"; do
    if [[ -n "$root" && -d "$root" ]]; then
      chmod -R u+rwX -- "$root" 2>/dev/null || true
      if ! rm -rf -- "$root"; then
        echo "FAIL Could not clean preserved synthetic runner root: $root" >&2
        status=1
      fi
    fi
  done
  chmod -R u+rwX -- "$FIXTURE_ROOT" 2>/dev/null || true
  if ! rm -rf -- "$FIXTURE_ROOT"; then
    echo "FAIL Could not clean synthetic runner fixture: $FIXTURE_ROOT" >&2
    status=1
  fi
  exit "$status"
}
trap cleanup EXIT

if [[ "$RUN_GODOT_PROBES" == true ]]; then
  # Exercise the shared smoke assertion latch: finish_success must not mask a
  # prior shutdown assertion, nor emit a PASS marker.
  GODOT_BIN="${GODOT_BIN:-godot}"
  if ! command -v -- "$GODOT_BIN" >/dev/null 2>&1; then
    echo "FAIL Godot executable not found for shutdown failure injection: $GODOT_BIN" >&2
    exit 2
  fi
  set +e
shutdown_output="$(cd -- "$SCRIPT_DIR/.." && "$GODOT_BIN" --headless --path . --script res://tests/smoke_shutdown_failure_smoke.gd 2>&1)"
shutdown_status=$?
set -e
if [[ "$shutdown_status" -eq 0 ]] || grep -Eq '(^|[[:space:]])PASS[[:space:]]' <<< "$shutdown_output"; then
  echo "FAIL smoke shutdown assertion was masked (status=$shutdown_status)" >&2
  printf '%s\\n' "$shutdown_output" >&2
  exit 1
fi
if ! grep -Fq 'synthetic runtime shutdown failure' <<< "$shutdown_output"; then
  echo "FAIL shutdown injection did not reach smoke_test_base.expect" >&2
  printf '%s\\n' "$shutdown_output" >&2
  exit 1
fi
printf 'PASS smoke shutdown failure exits nonzero without PASS marker\\n'

# Exercise Bustup's failed initialization with an empty synthetic CSX and NOA.
# The project copy and all Godot user/cache paths stay under this scratch root.
INVALID_PROJECT="$FIXTURE_ROOT/invalid-project"
INVALID_GAME="$FIXTURE_ROOT/invalid-game"
INVALID_HOME="$FIXTURE_ROOT/invalid-home"
mkdir -p "$INVALID_PROJECT" "$INVALID_GAME/system" "$INVALID_HOME" \
  "$FIXTURE_ROOT/invalid-xdg-config" "$FIXTURE_ROOT/invalid-xdg-data" \
  "$FIXTURE_ROOT/invalid-xdg-cache" "$FIXTURE_ROOT/invalid-xdg-state" "$FIXTURE_ROOT/invalid-tmp"
cp -a "$SCRIPT_DIR/.."/. "$INVALID_PROJECT"/
printf '' > "$INVALID_GAME/system/yosuga.csx"
printf '' > "$INVALID_GAME/data1.noa"
# Bustup now verifies all four hashed paths before starting the player; provide
# empty synthetic voice/sound archives so this probe reaches initialization.
printf '' > "$INVALID_GAME/voice.noa"
printf '' > "$INVALID_GAME/sound.noa"
set +e
invalid_output="$(cd -- "$INVALID_PROJECT" && env HOME="$INVALID_HOME" \
  XDG_CONFIG_HOME="$FIXTURE_ROOT/invalid-xdg-config" \
  XDG_DATA_HOME="$FIXTURE_ROOT/invalid-xdg-data" \
  XDG_CACHE_HOME="$FIXTURE_ROOT/invalid-xdg-cache" \
  XDG_STATE_HOME="$FIXTURE_ROOT/invalid-xdg-state" TMPDIR="$FIXTURE_ROOT/invalid-tmp" \
  YOSUGA_GAME_DIR="$INVALID_GAME" GODOT_SILENCE_ROOT_WARNING=1 \
  "$GODOT_BIN" --headless --audio-driver Dummy --path "$INVALID_PROJECT" \
  --script res://tests/bustup_smoke.gd -- "$INVALID_GAME" 2>&1)"
invalid_status=$?
set -e
if [[ "$invalid_status" -eq 0 ]] || grep -Eq '(^|[[:space:]])PASS[[:space:]]' <<< "$invalid_output" \
    || ! grep -Fq 'FAIL AdvPlayer failed to initialize' <<< "$invalid_output"; then
  echo "FAIL synthetic invalid-game Bustup probe did not fail safely (status=$invalid_status)" >&2
  printf '%s\\n' "$invalid_output" >&2
  exit 1
fi
save_dir_ready="$(printf '%s\\n' "$invalid_output" | sed -n 's/^BUSTUP_TEST_SAVE_DIR_READY=//p' | tail -n 1)"
if [[ -z "$save_dir_ready" || "$save_dir_ready" != /* ]]; then
  echo 'FAIL synthetic invalid-game Bustup probe did not emit an absolute save-directory-ready marker' >&2
  printf '%s\\n' "$invalid_output" >&2
  exit 1
fi
save_dir_isolated=false
for isolated_root in "$INVALID_HOME" "$FIXTURE_ROOT/invalid-xdg-config" "$FIXTURE_ROOT/invalid-xdg-data" \
    "$FIXTURE_ROOT/invalid-xdg-cache" "$FIXTURE_ROOT/invalid-xdg-state"; do
  case "$save_dir_ready" in
    "$isolated_root"/*) save_dir_isolated=true; break ;;
  esac
done
if [[ "$save_dir_isolated" != true ]]; then
  echo "FAIL save-directory marker escaped isolated HOME/XDG roots: $save_dir_ready" >&2
  exit 1
fi
if [[ -e "$save_dir_ready" ]]; then
  echo "FAIL synthetic invalid-game Bustup probe left its created save directory: $save_dir_ready" >&2
  exit 1
fi
if find "$INVALID_HOME" "$FIXTURE_ROOT/invalid-xdg-data" "$INVALID_PROJECT" \
    -path '*/test_saves/bustup_*' -print -quit | grep -q .; then
  echo 'FAIL synthetic invalid-game Bustup probe left an isolated save directory' >&2
  exit 1
fi
  printf 'PASS synthetic invalid-game Bustup probe exits nonzero without PASS and removes created save dir: %s\\n' "$save_dir_ready"
  printf 'PASS Godot-backed runner failure-safety probes\\n'
fi

if [[ "$RUN_POLICY_GUARDS" != true ]]; then
  exit 0
fi

FAKE_SUCCESS="$FIXTURE_ROOT/godot-success"
FAKE_FAILURE="$FIXTURE_ROOT/godot-failure"
write_fake_godot() {
  local path="$1"
  cat > "$path" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == "--version" ]]; then
  printf '4.7.stable.official.synthetic\n'
  exit 0
fi
printf 'FAKE_GAME_ENV=%s\n' "${YOSUGA_GAME_DIR:-<unset>}"
printf 'FAKE_ARGS='
printf '<%s>' "$@"
printf '\n'
if [[ "${0##*/}" == 'godot-failure' ]]; then
  printf 'FAIL synthetic process exit\n'
  exit 1
fi
printf 'PASS synthetic process\n'
EOF
  chmod 755 "$path"
}
write_fake_godot "$FAKE_SUCCESS"
write_fake_godot "$FAKE_FAILURE"

fixture_manifest() {
  ( cd "$GAME_DIR"; find . -type f -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum )
}
fixture_metadata() {
  ( cd "$GAME_DIR"; find . -printf '%P\t%y\t%m\t%U\t%G\t%s\t%T@\t%C@\t%D\t%i\t%n\n' | LC_ALL=C sort )
}

require_failure() {
  local label="$1"
  local expected="$2"
  shift 2
  local output status
  set +e
  output="$("$@" 2>&1)"
  status=$?
  set -e
  if [[ "$status" -eq 0 ]] || ! grep -Fq -- "$expected" <<< "$output"; then
    echo "FAIL $label did not fail as expected (status=$status, expected='$expected')" >&2
    printf '%s\n' "$output" >&2
    return 1
  fi
  printf 'PASS %s\n' "$label"
  printf '%s\n' "$output"
}

remember_runner_root() {
  local root="$1"
  [[ -n "$root" ]] || return 0
  case "$root" in
    "$RUN_PARENT"/yzk-native-real-resource.*) PRESERVED_ROOTS+=("$root") ;;
    *)
      echo "FAIL Refusing to clean runner artifact outside synthetic fixture: $root" >&2
      return 1
      ;;
  esac
}

if ! grep -Fq 'source "$SCRIPT_DIR/resource_run_root_policy.sh"' "$STORY_RUNNER" \
    || ! grep -Fq 'y2k_create_resource_run_root "yzk-story-save-cross-process"' "$STORY_RUNNER"; then
  echo "FAIL Story save runner does not use the shared disk-backed run-root policy" >&2
  exit 1
fi
printf 'PASS story-save runner shares the disk-backed run-root policy\n'

# Bad CLI and symlinked source paths must reject before staging or invoking Godot.
require_failure "missing argument" "Usage:" "$RUNNER"

# Explicit parent values never fall back to a default external location.
ln -s -- "$REPO_ROOT" "$FIXTURE_ROOT/protected-parent-link"
ln -s -- /tmp "$FIXTURE_ROOT/temporary-parent-link"
for candidate in "$REPO_ROOT" "$SCRIPT_DIR/.." "$GAME_DIR" "/tmp" "$FIXTURE_ROOT/missing-parent" \
                 "$FIXTURE_ROOT/protected-parent-link" "$FIXTURE_ROOT/temporary-parent-link"; do
  require_failure "explicit unsafe run parent ($candidate)" "FAIL" \
    env GODOT_BIN="$FAKE_SUCCESS" Y2K_RUN_PARENT="$candidate" "$RUNNER" "$GAME_DIR"
done

# Inject stat failure in the protected-asset metadata scan; the loop's printf must not mask it.
REAL_STAT="$(command -v stat)"
STAT_BIN="$FIXTURE_ROOT/stat-bin"
mkdir -p "$STAT_BIN"
cat > "$STAT_BIN/stat" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-c" ]]; then
  echo 'synthetic stat failure' >&2
  exit 73
fi
exec "$REAL_STAT" "$@"
EOF
chmod 755 "$STAT_BIN/stat"
require_failure "native runner injected stat failure" "Could not create original game asset metadata baseline" \
  env PATH="$STAT_BIN:$PATH" REAL_STAT="$REAL_STAT" GODOT_BIN="$FAKE_SUCCESS" \
    Y2K_RUN_PARENT="$RUN_PARENT" "$RUNNER" "$GAME_DIR"
TMPFS_STAT_BIN="$FIXTURE_ROOT/tmpfs-stat-bin"
mkdir -p "$TMPFS_STAT_BIN"
cat > "$TMPFS_STAT_BIN/stat" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-f" ]]; then
  printf '%s\n' tmpfs
  exit 0
fi
exec "$REAL_STAT" "$@"
EOF
chmod 755 "$TMPFS_STAT_BIN/stat"
require_failure "tmpfs resource run-parent rejection" "not on the disk-backed allowlist" \
  env PATH="$TMPFS_STAT_BIN:$PATH" REAL_STAT="$REAL_STAT" GODOT_BIN="$FAKE_SUCCESS" \
    Y2K_RUN_PARENT="$RUN_PARENT" "$RUNNER" "$GAME_DIR"
OVERLAY_STAT_BIN="$FIXTURE_ROOT/overlay-stat-bin"
mkdir -p "$OVERLAY_STAT_BIN"
cat > "$OVERLAY_STAT_BIN/stat" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-f" ]]; then
  printf '%s\n' overlay
  exit 0
fi
exec "$REAL_STAT" "$@"
EOF
chmod 755 "$OVERLAY_STAT_BIN/stat"
require_failure "unknown overlay resource run-parent rejection" "not on the disk-backed allowlist" \
  env PATH="$OVERLAY_STAT_BIN:$PATH" REAL_STAT="$REAL_STAT" GODOT_BIN="$FAKE_SUCCESS" \
    Y2K_RUN_PARENT="$RUN_PARENT" "$RUNNER" "$GAME_DIR"
ln -s "$GAME_DIR" "$FIXTURE_ROOT/game-link"
require_failure "symlinked source component" "Refusing symlinked game-directory path component" \
  env GODOT_BIN="$FAKE_SUCCESS" Y2K_RUN_PARENT="$RUN_PARENT" "$RUNNER" "$FIXTURE_ROOT/game-link"

REAL_FIND="$(command -v find)"
FIND_BIN="$FIXTURE_ROOT/find-bin"
mkdir -p "$FIND_BIN"
cat > "$FIND_BIN/find" <<'EOF'
#!/usr/bin/env bash
set -u
count_file="${FIND_COUNT_FILE:?}"
count=0
if [[ -f "$count_file" ]]; then
  read -r count < "$count_file"
fi
count=$((count + 1))
printf '%s\n' "$count" > "$count_file"
if ((count == FIND_FAIL_ON)); then
  echo 'simulated find failure' >&2
  exit 73
fi
exec "$REAL_FIND" "$@"
EOF
chmod 755 "$FIND_BIN/find"
require_failure "game symlink scan errors" "Could not scan the game directory for symlinks:" \
  env GODOT_BIN="$FAKE_SUCCESS" Y2K_RUN_PARENT="$RUN_PARENT" \
    PATH="$FIND_BIN:$PATH" REAL_FIND="$REAL_FIND" FIND_FAIL_ON=1 \
    FIND_COUNT_FILE="$FIXTURE_ROOT/find-game.count" "$RUNNER" "$GAME_DIR"
require_failure "project symlink scan errors" "Could not scan the project tree for symlinks:" \
  env GODOT_BIN="$FAKE_SUCCESS" Y2K_RUN_PARENT="$RUN_PARENT" \
    PATH="$FIND_BIN:$PATH" REAL_FIND="$REAL_FIND" FIND_FAIL_ON=2 \
    FIND_COUNT_FILE="$FIXTURE_ROOT/find-project.count" "$RUNNER" "$GAME_DIR"

source_content_before="$(fixture_manifest)"
source_metadata_before="$(fixture_metadata)"

# The fake Godot checks staging without loading a codec. Supply the runner's
# required file in a disposable project so CI and the real checkout stay clean.
fixture_repo="$FIXTURE_ROOT/project-fixture"
fixture_project="$fixture_repo/godot_port"
mkdir -p "$fixture_project/tests" "$fixture_project/tools/bin/linux"
git -C "$fixture_repo" init -q
cp -- "$RUNNER" "$SCRIPT_DIR/resource_run_root_policy.sh" "$fixture_project/tests/"
touch "$fixture_project/tools/bin/linux/libyzk_codec.so"
RUNNER="$fixture_project/tests/run_native_real_resource_smokes.sh"

# Success path: a fake Godot records its received environment/arguments into all seven runner logs.
set +e
success_output="$(GODOT_BIN="$FAKE_SUCCESS" Y2K_RUN_PARENT="$RUN_PARENT" Y2K_KEEP_TEST_ARTIFACTS=1 \
  "$RUNNER" "$GAME_DIR" 2>&1)"
success_status=$?
set -e
success_root="$(printf '%s\n' "$success_output" | sed -n 's/^Test artifacts preserved at: //p' | tail -n 1)"
remember_runner_root "$success_root"
if [[ "$success_status" -ne 0 ]] || ! grep -Fq 'PASS real-resource native smoke allowlist (7 tests).' <<< "$success_output" \
    || ! grep -Eq 'staged_project_source_readonly(_by_mode)?=true staged_godot_cache_writable=true' <<< "$success_output"; then
  echo 'FAIL runner success path' >&2
  printf '%s\n' "$success_output" >&2
  exit 1
fi
logs=("$success_root"/reports/native_title_player.log "$success_root"/reports/native_story_compositor.log \
  "$success_root"/reports/native_story_selection.log "$success_root"/reports/native_story_config.log \
  "$success_root"/reports/native_adv_screen_sprite.log "$success_root"/reports/mei_fullstream.log \
  "$success_root"/reports/bustup.log)
for log in "${logs[@]}"; do
  if [[ ! -s "$log" ]] || ! grep -Fq "FAKE_GAME_ENV=$success_root/game" "$log" \
      || ! grep -Fq "<$success_root/project>" "$log" \
      || ! grep -Fq "<$success_root/game>" "$log" \
      || ! grep -Fq 'PASS synthetic process' "$log" \
      || grep -Fq "$GAME_DIR" "$log"; then
    echo "FAIL runner did not isolate a success invocation: $log" >&2
    [[ -f "$log" ]] && printf '%s\n' "$(<"$log")" >&2
    exit 1
  fi
done
if ! cmp -s "$success_root/reports/source-assets.before.sha256" "$success_root/reports/source-assets.after.sha256" \
    || ! cmp -s "$success_root/reports/source-assets.metadata.before.tsv" "$success_root/reports/source-assets.metadata.after.tsv" \
    || ! cmp -s "$success_root/reports/source-assets.before.sha256" "$success_root/reports/assets-staged.sha256"; then
  echo 'FAIL runner success path content/metadata/staging manifests differ' >&2
  exit 1
fi
printf 'PASS success path staged-project/game isolation, fixed seven invocations, and before/after guards\n'

# A normal successful run must remove its read-only stage even for a non-root owner.
roots_before="$(find "$RUN_PARENT" -mindepth 1 -maxdepth 1 -type d -name 'yzk-native-real-resource.*' | wc -l | tr -d ' ')"
set +e
cleanup_output="$(GODOT_BIN="$FAKE_SUCCESS" Y2K_RUN_PARENT="$RUN_PARENT" "$RUNNER" "$GAME_DIR" 2>&1)"
cleanup_status=$?
set -e
roots_after="$(find "$RUN_PARENT" -mindepth 1 -maxdepth 1 -type d -name 'yzk-native-real-resource.*' | wc -l | tr -d ' ')"
if [[ "$cleanup_status" -ne 0 || "$roots_after" != "$roots_before" ]] \
    || ! grep -Fq 'PASS real-resource native smoke allowlist (7 tests).' <<< "$cleanup_output" \
    || grep -Fq 'Test artifacts preserved at:' <<< "$cleanup_output"; then
  echo 'FAIL successful default cleanup did not remove its staged run root' >&2
  printf '%s\n' "$cleanup_output" >&2
  exit 1
fi
printf 'PASS success path removes read-only staging without retaining artifacts\n'

# Failure path must retain evidence and still verify source content and metadata.
set +e
failure_output="$(GODOT_BIN="$FAKE_FAILURE" Y2K_RUN_PARENT="$RUN_PARENT" \
  "$RUNNER" "$GAME_DIR" 2>&1)"
failure_status=$?
set -e
failure_root="$(printf '%s\n' "$failure_output" | sed -n 's/^Test artifacts preserved at: //p' | tail -n 1)"
remember_runner_root "$failure_root"
if [[ "$failure_status" -eq 0 ]] || ! grep -Fq 'FAIL native_title_player exited' <<< "$failure_output" \
    || ! grep -Fq 'PASS original game asset content unchanged on exit (3 entries;' <<< "$failure_output" \
    || ! grep -Fq 'PASS original asset permissions/ownership/identity metadata unchanged on exit.' <<< "$failure_output"; then
  echo 'FAIL runner failure path did not preserve status/manifests' >&2
  printf '%s\n' "$failure_output" >&2
  exit 1
fi
failure_logs=("$failure_root"/reports/*.log)
if [[ -z "$failure_root" || ${#failure_logs[@]} -ne 1 \
    || "${failure_logs[0]##*/}" != 'native_title_player.log' \
    || ! -f "$failure_root/reports/native_title_player.log" \
    || ! -f "$failure_root/reports/source-assets.before.sha256" \
    || ! -f "$failure_root/reports/source-assets.after.sha256" \
    || ! -f "$failure_root/reports/source-assets.metadata.before.tsv" \
    || ! -f "$failure_root/reports/source-assets.metadata.after.tsv" ]] \
    || ! cmp -s "$failure_root/reports/source-assets.before.sha256" "$failure_root/reports/source-assets.after.sha256" \
    || ! cmp -s "$failure_root/reports/source-assets.metadata.before.tsv" "$failure_root/reports/source-assets.metadata.after.tsv"; then
  echo 'FAIL runner failure path did not retain identical evidence' >&2
  exit 1
fi

# Source fixture itself must remain unchanged across both runner processes.
[[ "$(fixture_manifest)" == "$source_content_before" ]]
[[ "$(fixture_metadata)" == "$source_metadata_before" ]]
printf 'PASS failure path retained logs/manifests and source fixture remained unchanged\n'
if [[ "$MODE" == --policy-only ]]; then
  printf 'PASS runner policy isolation guard suite\n'
fi
