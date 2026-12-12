#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RUNNER="$SCRIPT_DIR/run_story_save_cross_process_smoke.sh"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd -P)"
REPO_ROOT="$(git -C "$PROJECT_DIR" rev-parse --show-toplevel)"
source "$SCRIPT_DIR/resource_run_root_policy.sh"
FIXTURE_ROOT="$(y2k_create_resource_run_root "yzk-asset-readonly-guard" "$REPO_ROOT" "$PROJECT_DIR")"
export Y2K_RUN_PARENT="$FIXTURE_ROOT"
chmod 755 "$FIXTURE_ROOT"
PRESERVED_ROOTS=()

cleanup() {
  local status=$?
  trap - EXIT
  for path in "${PRESERVED_ROOTS[@]}"; do
    if [[ -n "$path" && -d "$path" ]]; then
      # These are test-owned staged copies; the runners deliberately made them
      # read-only before failure, so restore owner write permission for teardown.
      chmod -R u+rwX -- "$path" 2>/dev/null || true
      rm -rf -- "$path"
    fi
  done
  chmod -R u+rwX -- "$FIXTURE_ROOT" 2>/dev/null || true
  rm -rf -- "$FIXTURE_ROOT"
  exit "$status"
}
trap cleanup EXIT

GAME_DIR="$FIXTURE_ROOT/game"
mkdir -p "$GAME_DIR/system"
printf 'synthetic protected NOA fixture\n' > "$GAME_DIR/data1.noa"
printf 'synthetic protected CSX fixture\n' > "$GAME_DIR/system/yosuga.csx"

run_failure_case() {
  local label="$1"
  local godot_bin="$2"
  local expected_error="$3" watchdog_stage="${4:-}"
  local output status run_root log hung_pid
  set +e
  output="$(GODOT_BIN="$godot_bin" Y2K_KEEP_TEST_ARTIFACTS=1 "$RUNNER" "$GAME_DIR" 2>&1)"
  status=$?
  set -e
  run_root="$(printf '%s\n' "$output" | sed -n 's/^Test artifacts preserved at: //p' | tail -n 1)"
  [[ -n "$run_root" ]] && PRESERVED_ROOTS+=("$run_root")

  if [[ "$status" -eq 0 ]]; then
    echo "FAIL Runner unexpectedly succeeded in $label case" >&2
    printf '%s\n' "$output" >&2
    return 1
  fi
  if ! grep -q "$expected_error" <<< "$output"; then
    echo "FAIL Runner did not report expected $label error" >&2
    printf '%s\n' "$output" >&2
    return 1
  fi
  if ! grep -q 'PASS original game asset content unchanged on exit (2 entries;' <<< "$output"; then
    echo "FAIL Runner did not re-hash source assets on $label failure path" >&2
    printf '%s\n' "$output" >&2
    return 1
  fi
  if ! grep -q 'PASS original asset permissions/ownership/identity metadata unchanged on exit.' <<< "$output"; then
    echo "FAIL Runner did not compare source metadata on $label failure path" >&2
    printf '%s\n' "$output" >&2
    return 1
  fi
  if [[ -z "$run_root" || ! -f "$run_root/assets-before.sha256" || ! -f "$run_root/assets-after-exit.sha256" \
      || ! -f "$run_root/asset-metadata-before.tsv" || ! -f "$run_root/asset-metadata-after-exit.tsv" ]]; then
    echo "FAIL Runner did not preserve before/after evidence in $label case" >&2
    printf '%s\n' "$output" >&2
    return 1
  fi
  if ! cmp -s "$run_root/assets-before.sha256" "$run_root/assets-after-exit.sha256" \
      || ! cmp -s "$run_root/asset-metadata-before.tsv" "$run_root/asset-metadata-after-exit.tsv"; then
    echo "FAIL Source content or metadata changed in $label case" >&2
    diff -u "$run_root/assets-before.sha256" "$run_root/assets-after-exit.sha256" >&2 || true
    diff -u "$run_root/asset-metadata-before.tsv" "$run_root/asset-metadata-after-exit.tsv" >&2 || true
    return 1
  fi
  if [[ -n "$watchdog_stage" ]]; then
    case "$watchdog_stage" in
      save) log="$run_root/child1-save.log" ;;
      restore) log="$run_root/child2-restore.log" ;;
    esac
    hung_pid="$(sed -n 's/^SYNTHETIC_HUNG_PID=\([0-9][0-9]*\)$/\1/p' "$log")"
    if [[ -z "$hung_pid" ]] || kill -0 "$hung_pid" 2>/dev/null \
        || grep -Fq 'PASS Story save/restore crossed distinct Godot processes' <<< "$output" \
        || [[ "$watchdog_stage" == save && -e "$run_root/child2-restore.log" ]]; then
      printf 'FAIL watchdog did not stop the expected child before completing the run: %s\n' "$watchdog_stage" >&2
      printf '%s\n' "$output" >&2
      return 1
    fi
  fi
  printf 'PASS %s failure path rechecked unchanged source content and permission/ownership metadata.\n' "$label"
}

fixture_content_manifest() {
  find "$GAME_DIR" -type f -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum
}

fixture_metadata_manifest() {
  find "$GAME_DIR" -printf '%P\t%y\t%m\t%U\t%G\t%s\t%T@\t%C@\t%D\t%i\t%n\n' | LC_ALL=C sort
}

run_symlink_path_case() {
  local direct_path="$FIXTURE_ROOT/game-link"
  local parent_path="$FIXTURE_ROOT/parent-link/game"
  local label input_path content_before metadata_before content_after metadata_after output status run_root
  ln -s "$GAME_DIR" "$direct_path"
  ln -s "$FIXTURE_ROOT" "$FIXTURE_ROOT/parent-link"

  for label in direct parent-component; do
    if [[ "$label" == "direct" ]]; then
      input_path="$direct_path"
    else
      input_path="$parent_path"
    fi
    content_before="$(fixture_content_manifest)"
    metadata_before="$(fixture_metadata_manifest)"
    set +e
    output="$(GODOT_BIN="/definitely/missing/godot" Y2K_KEEP_TEST_ARTIFACTS=1 "$RUNNER" "$input_path" 2>&1)"
    status=$?
    set -e
    run_root="$(printf '%s\n' "$output" | sed -n 's/^Test artifacts preserved at: //p' | tail -n 1)"
    [[ -n "$run_root" ]] && PRESERVED_ROOTS+=("$run_root")
    content_after="$(fixture_content_manifest)"
    metadata_after="$(fixture_metadata_manifest)"

    if [[ "$status" -eq 0 ]] || ! grep -Fq 'FAIL Refusing symlinked game-directory path component:' <<< "$output" \
        || grep -q 'Test artifacts preserved at:' <<< "$output" \
        || grep -q 'PASS original game asset content unchanged on exit' <<< "$output"; then
      echo "FAIL $label symlinked game-directory path was not rejected before baseline/runtime setup" >&2
      printf '%s\n' "$output" >&2
      return 1
    fi
    if [[ "$content_before" != "$content_after" || "$metadata_before" != "$metadata_after" ]]; then
      echo "FAIL $label symlink rejection changed the synthetic target tree" >&2
      diff -u <(printf '%s\n' "$content_before") <(printf '%s\n' "$content_after") >&2 || true
      diff -u <(printf '%s\n' "$metadata_before") <(printf '%s\n' "$metadata_after") >&2 || true
      return 1
    fi
    printf 'PASS %s symlinked game-directory input rejected before runtime; synthetic target content and metadata unchanged.\n' "$label"
  done
}

run_failure_case "missing-Godot preflight" "/definitely/missing/godot" "Godot executable not found"

# Model a clean checkout: the isolated project contains no generated .godot cache.
CLEAN_ROOT="$FIXTURE_ROOT/clean-checkout"
mkdir -p "$CLEAN_ROOT/project/tests" "$FIXTURE_ROOT/clean-runs"
cp "$RUNNER" "$CLEAN_ROOT/project/tests/run_story_save_cross_process_smoke.sh"
cp "$SCRIPT_DIR/resource_run_root_policy.sh" "$CLEAN_ROOT/project/tests/resource_run_root_policy.sh"
git -C "$CLEAN_ROOT" init -q
set +e
clean_output="$(GODOT_BIN="/bin/true" Y2K_RUN_PARENT="$FIXTURE_ROOT/clean-runs" \
  Y2K_KEEP_TEST_ARTIFACTS=1 "$CLEAN_ROOT/project/tests/run_story_save_cross_process_smoke.sh" "$GAME_DIR" 2>&1)"
clean_status=$?
set -e
clean_run_root="$(printf '%s\n' "$clean_output" | sed -n 's/^Test artifacts preserved at: //p' | tail -n 1)"
[[ -n "$clean_run_root" ]] && PRESERVED_ROOTS+=("$clean_run_root")
if [[ "$clean_status" -eq 0 || ! -d "$clean_run_root/project/.godot" ]] \
    || ! grep -Fq 'Story save child exited with status' <<< "$clean_output"; then
  echo 'FAIL Clean-checkout story staging did not create its writable .godot cache' >&2
  printf '%s\n' "$clean_output" >&2
  exit 1
fi
printf 'PASS clean-checkout story staging creates absent copied .godot cache before permissions.\n'

# An explicit parent is authoritative: protected, nonexistent, and uncreatable choices fail closed.
for candidate in "$REPO_ROOT" "$PROJECT_DIR" "$GAME_DIR" "/tmp" "$FIXTURE_ROOT/missing-parent"; do
  set +e
  output="$(Y2K_RUN_PARENT="$candidate" Y2K_KEEP_TEST_ARTIFACTS=1 "$RUNNER" "$GAME_DIR" 2>&1)"
  status=$?
  set -e
  if [[ "$status" -eq 0 ]] || ! grep -Eq 'FAIL (Y2K_RUN_PARENT|Resource smoke run parent)' <<< "$output"; then
    echo "FAIL Explicit unsafe Y2K_RUN_PARENT was not rejected: $candidate" >&2
    printf '%s\n' "$output" >&2
    exit 1
  fi
  if grep -q 'Test artifacts preserved at:' <<< "$output"; then
    echo "FAIL Unsafe Y2K_RUN_PARENT created a run root: $candidate" >&2
    printf '%s\n' "$output" >&2
    exit 1
  fi
done
printf 'PASS protected and nonexistent explicit Y2K_RUN_PARENT values rejected before staging.\n'

# Force stat to fail only for the runner metadata query. A successful printf after it
# must not mask the metadata pipeline failure.
STAT_BIN="$FIXTURE_ROOT/stat-bin"
mkdir -p "$STAT_BIN"
REAL_STAT="$(command -v stat)"
cat > "$STAT_BIN/stat" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-c" ]]; then
  echo 'synthetic stat failure' >&2
  exit 73
fi
exec "$REAL_STAT" "$@"
EOF
chmod 755 "$STAT_BIN/stat"
set +e
output="$(PATH="$STAT_BIN:$PATH" REAL_STAT="$REAL_STAT" Y2K_RUN_PARENT="$FIXTURE_ROOT" \
  Y2K_KEEP_TEST_ARTIFACTS=1 "$RUNNER" "$GAME_DIR" 2>&1)"
status=$?
set -e
if [[ "$status" -eq 0 ]] || ! grep -Fq 'Could not create original game asset metadata baseline' <<< "$output"; then
  echo 'FAIL Story runner accepted injected stat failure' >&2
  printf '%s\n' "$output" >&2
  exit 1
fi
printf 'PASS story runner rejects injected stat failure.\n'
run_failure_case "child-exit" "/bin/false" "Story save child exited with status"

# Inert stand-ins block at each stage, with a finite fallback in case the
# runner loses its watchdog. The restore case supplies only synthetic markers
# and nonempty placeholder files to reach the second process.
for stage in save restore; do
  stalled="$FIXTURE_ROOT/godot-stalled-$stage"
  {
    printf '#!/usr/bin/env bash\nset -euo pipefail\nhang_stage=%q\n' "$stage"
    cat <<'STALLED'
stage="${@: -3:1}"
if [[ "$stage" == "$hang_stage" ]]; then
  printf 'SYNTHETIC_HUNG_PID=%s\n' "$$"
  exec sleep 4
fi
[[ "$stage" == save ]]
save_dir="$XDG_DATA_HOME/synthetic-save"
mkdir -p -- "$save_dir"
for file in Save003.dat system.dat story-save-expected.json; do
  printf 'synthetic\n' > "$save_dir/$file"
done
printf 'PASS STORY_SAVE_CHILD CHILD_PID=%s\nCHILD1_SAVE_ABS=%s\nCHILD1_EXPECTED=%s/story-save-expected.json\n' \
  "$$" "$save_dir" "$save_dir"
STALLED
  } > "$stalled"
  chmod 755 "$stalled"
  Y2K_STORY_CHILD_TIMEOUT_SECONDS=1 run_failure_case "$stage watchdog" "$stalled" \
    "Story $stage child exceeded its 1s watchdog" "$stage"
done
Y2K_STORY_CHILD_TIMEOUT_SECONDS=0 run_failure_case "invalid watchdog configuration" "/bin/true" \
  "Y2K_STORY_CHILD_TIMEOUT_SECONDS must be an integer from 1 through 900"
run_symlink_path_case
if [[ "$EUID" -eq 0 ]]; then
  set +e
  output="$(Y2K_TEST_USER=__yzk_missing_user__ Y2K_KEEP_TEST_ARTIFACTS=1 "$RUNNER" "$GAME_DIR" 2>&1)"
  status=$?
  set -e
  run_root="$(printf '%s\n' "$output" | sed -n 's/^Test artifacts preserved at: //p' | tail -n 1)"
  [[ -n "$run_root" ]] && PRESERVED_ROOTS+=("$run_root")
  if [[ "$status" -eq 0 ]] || ! grep -q 'Test user does not exist' <<< "$output" \
      || ! grep -q 'PASS original game asset content unchanged on exit (2 entries;' <<< "$output" \
      || ! grep -q 'PASS original asset permissions/ownership/identity metadata unchanged on exit.' <<< "$output"; then
    echo "FAIL Missing-test-user preflight did not preserve/check the source asset baseline" >&2
    printf '%s\n' "$output" >&2
    exit 1
  fi
  if [[ -z "$run_root" || ! -f "$run_root/assets-before.sha256" || ! -f "$run_root/assets-after-exit.sha256" \
      || ! -f "$run_root/asset-metadata-before.tsv" || ! -f "$run_root/asset-metadata-after-exit.tsv" ]] \
      || ! cmp -s "$run_root/assets-before.sha256" "$run_root/assets-after-exit.sha256" \
      || ! cmp -s "$run_root/asset-metadata-before.tsv" "$run_root/asset-metadata-after-exit.tsv"; then
    echo "FAIL Missing-test-user preflight did not preserve identical source manifests" >&2
    printf '%s\n' "$output" >&2
    exit 1
  fi
  printf 'PASS missing-test-user preflight rechecked unchanged source content and metadata.\n'
fi
