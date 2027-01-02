#!/usr/bin/env bash
set -euo pipefail

readonly script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
readonly scope_script="$script_dir/../tools/runtime_ci_scope.sh"
readonly temp_root="$(mktemp -d -- "${TMPDIR:-/tmp}/runtime-ci-scope-smoke.XXXXXX")"
trap 'rm -rf -- "$temp_root"' EXIT

repo="$temp_root/repo"
mkdir -p "$repo"
git -C "$repo" init -q
git -C "$repo" config user.name 'Runtime CI scope smoke'
git -C "$repo" config user.email 'runtime-ci-scope@example.invalid'
printf 'fixture\n' > "$repo/README.md"
git -C "$repo" add README.md
git -C "$repo" commit -qm 'base'
base_sha="$(git -C "$repo" rev-parse HEAD)"

printf 'docs only\n' > "$repo/CHANGELOG.md"
git -C "$repo" add CHANGELOG.md
git -C "$repo" commit -qm 'docs only'
docs_sha="$(git -C "$repo" rev-parse HEAD)"

printf 'extends runtime\n' > "$repo/runtime.gd"
git -C "$repo" add runtime.gd
git -C "$repo" commit -qm 'runtime change'
code_sha="$(git -C "$repo" rev-parse HEAD)"

git -C "$repo" mv runtime.gd renamed.md
git -C "$repo" commit -qm 'rename code to docs'
renamed_sha="$(git -C "$repo" rev-parse HEAD)"

git -C "$repo" checkout -q --detach "$base_sha"
printf 'independent docs\n' > "$repo/notes.md"
git -C "$repo" add notes.md
git -C "$repo" commit -qm 'independent docs'
diverged_docs_sha="$(git -C "$repo" rev-parse HEAD)"

git -C "$repo" checkout -q --detach "$code_sha"
mkdir -p "$repo/godot_port/tools/codec"
printf 'codec fixture\n' > "$repo/godot_port/tools/codec/CMakeLists.txt"
git -C "$repo" add godot_port/tools/codec/CMakeLists.txt
git -C "$repo" commit -qm 'codec change'
codec_sha="$(git -C "$repo" rev-parse HEAD)"

printf 'codec documentation\n' > "$repo/godot_port/tools/codec/README.md"
git -C "$repo" add godot_port/tools/codec/README.md
git -C "$repo" commit -qm 'codec docs only'
codec_docs_sha="$(git -C "$repo" rev-parse HEAD)"

printf 'unrelated runtime change\n' >> "$repo/runtime.gd"
git -C "$repo" commit -qam 'runtime and codec documentation'
codec_docs_and_runtime_sha="$(git -C "$repo" rev-parse HEAD)"

mkdir -p "$repo/godot_port/tests"
printf 'loader fixture\n' > "$repo/godot_port/tests/codec_asan_loader.c"
git -C "$repo" add godot_port/tests/codec_asan_loader.c
git -C "$repo" commit -qm 'sanitizer loader change'
codec_asan_loader_sha="$(git -C "$repo" rev-parse HEAD)"

printf 'highway test fixture\n' > "$repo/godot_port/tests/codec_mei_prediction_test.cc"
git -C "$repo" add godot_port/tests/codec_mei_prediction_test.cc
git -C "$repo" commit -qm 'ARM64 kernel test only'
codec_arm_test_sha="$(git -C "$repo" rev-parse HEAD)"

# Force only name enumeration to fail, proving it cannot silently become an
# empty diff while the real merge-base and whitespace checks still succeed.
real_git="$(command -v git)"
shim_dir="$temp_root/bin"
mkdir -p "$shim_dir"
cat > "$shim_dir/git" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == diff ]]; then
  for option in "$@"; do
    if [[ "$option" == --name-only ]]; then
      exit 79
    fi
  done
fi
exec "$REAL_GIT" "$@"
EOF
chmod +x "$shim_dir/git"

run_case() {
  local label="$1" expected_quick="$2" expected_full="$3" expected_sanitizer="$4"
  shift 4
  local output="$temp_root/${label//[^A-Za-z0-9_-]/_}.out"
  : > "$output"
  (
    cd "$repo"
    env GITHUB_OUTPUT="$output" "$@" bash "$scope_script" >/dev/null
  )
  grep -Fxq "run_quick_guards=$expected_quick" "$output"
  grep -Fxq "run_full_regression=$expected_full" "$output"
  grep -Fxq "run_codec_sanitizers=$expected_sanitizer" "$output"
  printf 'PASS scope selection: %s\n' "$label"
}

run_case 'markdown-only pull request' false false false \
  EVENT_NAME=pull_request REGRESSION_MODE=full-regression \
  PR_BASE_SHA="$base_sha" PR_HEAD_SHA="$docs_sha" PUSH_BEFORE_SHA= PUSH_AFTER_SHA=
run_case 'mixed pull request (no codec)' true true false \
  EVENT_NAME=pull_request REGRESSION_MODE=full-regression \
  PR_BASE_SHA="$base_sha" PR_HEAD_SHA="$code_sha" PUSH_BEFORE_SHA= PUSH_AFTER_SHA=
run_case 'code push (no codec)' true true false \
  EVENT_NAME=push REGRESSION_MODE= \
  PR_BASE_SHA= PR_HEAD_SHA= PUSH_BEFORE_SHA="$docs_sha" PUSH_AFTER_SHA="$code_sha"
run_case 'empty push diff' false false false \
  EVENT_NAME=push REGRESSION_MODE= \
  PR_BASE_SHA= PR_HEAD_SHA= PUSH_BEFORE_SHA="$base_sha" PUSH_AFTER_SHA="$base_sha"
run_case 'initial push without base' true true true \
  EVENT_NAME=push REGRESSION_MODE= \
  PR_BASE_SHA= PR_HEAD_SHA= PUSH_BEFORE_SHA=0000000000000000000000000000000000000000 PUSH_AFTER_SHA="$code_sha"
run_case 'manual quick guards' true false false \
  EVENT_NAME=workflow_dispatch REGRESSION_MODE=quick-guards \
  PR_BASE_SHA= PR_HEAD_SHA= PUSH_BEFORE_SHA= PUSH_AFTER_SHA=
run_case 'manual full regression' true true true \
  EVENT_NAME=workflow_dispatch REGRESSION_MODE=full-regression \
  PR_BASE_SHA= PR_HEAD_SHA= PUSH_BEFORE_SHA= PUSH_AFTER_SHA=
if (
  cd "$repo"
  env EVENT_NAME=workflow_dispatch REGRESSION_MODE=unexpected \
    PR_BASE_SHA= PR_HEAD_SHA= PUSH_BEFORE_SHA= PUSH_AFTER_SHA= \
    bash "$scope_script" >/dev/null 2>&1
); then
  echo 'FAIL unsupported manual mode was accepted' >&2
  exit 1
fi
printf 'PASS scope selection: unsupported manual mode fails closed\n'
run_case 'missing history fails safe' true true true \
  EVENT_NAME=pull_request REGRESSION_MODE=full-regression \
  PR_BASE_SHA=1111111111111111111111111111111111111111 PR_HEAD_SHA="$code_sha" \
  PUSH_BEFORE_SHA= PUSH_AFTER_SHA=

run_case 'docs PR after independent base code change' false false false \
  EVENT_NAME=pull_request PR_BASE_SHA="$code_sha" PR_HEAD_SHA="$diverged_docs_sha"
run_case 'rename from code to Markdown runs regression' true true false \
  EVENT_NAME=pull_request PR_BASE_SHA="$code_sha" PR_HEAD_SHA="$renamed_sha"
run_case 'failed name enumeration fails safe' true true true \
  EVENT_NAME=pull_request PR_BASE_SHA="$base_sha" PR_HEAD_SHA="$code_sha" \
  PATH="$shim_dir:$PATH" REAL_GIT="$real_git"

run_case 'codec pull request selects sanitizers' true true true \
  EVENT_NAME=pull_request PR_BASE_SHA="$code_sha" PR_HEAD_SHA="$codec_sha"
run_case 'codec documentation alone skips sanitizers' false false false \
  EVENT_NAME=push PUSH_BEFORE_SHA="$codec_sha" PUSH_AFTER_SHA="$codec_docs_sha"
run_case 'codec docs and unrelated runtime code skip sanitizers' true true false \
  EVENT_NAME=pull_request PR_BASE_SHA="$codec_sha" PR_HEAD_SHA="$codec_docs_and_runtime_sha"
run_case 'sanitizer loader change selects sanitizers' true true true \
  EVENT_NAME=pull_request PR_BASE_SHA="$codec_docs_and_runtime_sha" PR_HEAD_SHA="$codec_asan_loader_sha"

run_case 'ARM64 codec test-only change selects native codec checks' true true true \
  EVENT_NAME=pull_request PR_BASE_SHA="$codec_asan_loader_sha" PR_HEAD_SHA="$codec_arm_test_sha"

git -C "$repo" checkout -q --detach "$codec_arm_test_sha"
mkdir -p "$repo/apps/entis/godot_port/tools/codec"
printf 'relocated codec fixture\n' > "$repo/apps/entis/godot_port/tools/codec/CMakeLists.txt"
git -C "$repo" add apps/entis/godot_port/tools/codec/CMakeLists.txt
git -C "$repo" commit -qm 'relocated codec change'
monorepo_codec_sha="$(git -C "$repo" rev-parse HEAD)"
run_case 'monorepo Entis codec change selects sanitizers' true true true \
  EVENT_NAME=pull_request PR_BASE_SHA="$codec_arm_test_sha" PR_HEAD_SHA="$monorepo_codec_sha"

# CI scope/route authority changes must never select only a documentation or
# shallow check. Each control-plane path retains all native runtime gates.
for policy in tools/ci_route.py tools/ci_route_policy.json tools/check_ci_layout.py tools/test_ci_route.py; do
  git -C "$repo" checkout -q --detach "$base_sha"
  mkdir -p "$repo/tools"
  printf 'route policy fixture\n' > "$repo/$policy"
  git -C "$repo" add "$policy"
  git -C "$repo" commit -qm "policy change: $policy"
  policy_sha="$(git -C "$repo" rev-parse HEAD)"
  run_case "policy control change selects full: $policy" true true true \
    EVENT_NAME=pull_request PR_BASE_SHA="$base_sha" PR_HEAD_SHA="$policy_sha"
done

printf 'PASS Runtime CI scope smoke (22 cases)\n'
