#!/usr/bin/env bash
set -euo pipefail

# Select stable Runtime CI phases from the event type and changed paths.
# Only Markdown-only diffs skip both test jobs; unknown/missing Git history
# fails safe to the full regression suite.
event_name="${EVENT_NAME:?EVENT_NAME is required}"
regression_mode="${REGRESSION_MODE:-full-regression}"
run_quick_guards=false
run_full_regression=false
run_codec_sanitizers=false

select_quick_only() {
  run_quick_guards=true
  run_full_regression=false
}

select_full() {
  run_quick_guards=true
  run_full_regression=true
}

select_full_and_codec() {
  select_full
  run_codec_sanitizers=true
}

case "$event_name" in
  workflow_dispatch)
    case "$regression_mode" in
      quick-guards) select_quick_only ;;
      full-regression) select_full_and_codec ;;
      *)
        echo "Unsupported workflow_dispatch regression_mode: $regression_mode" >&2
        exit 2
        ;;
    esac
    ;;
  pull_request)
    base_sha="${PR_BASE_SHA:-}"
    head_sha="${PR_HEAD_SHA:-}"
    ;;
  push)
    base_sha="${PUSH_BEFORE_SHA:-}"
    head_sha="${PUSH_AFTER_SHA:-}"
    ;;
  *)
    echo "Unsupported Runtime CI event: $event_name" >&2
    exit 2
    ;;
esac

if [[ "$event_name" != workflow_dispatch ]]; then
  if [[ -z "$base_sha" || -z "$head_sha" || "$base_sha" =~ ^0+$ ]] || \
     ! git cat-file -e "$base_sha^{commit}" 2>/dev/null || \
     ! git cat-file -e "$head_sha^{commit}" 2>/dev/null; then
    echo 'Changed-file history is unavailable; selecting full regression.' >&2
    select_full_and_codec
  else
    compare_base="$base_sha"
    # PRs should be classified by what the branch changes, not by unrelated
    # commits on the base branch. Pushes still use their exact old/new tips.
    if [[ "$event_name" == pull_request ]]; then
      if ! compare_base="$(git merge-base --all "$base_sha" "$head_sha")" || \
         [[ -z "$compare_base" || "$compare_base" == *$'\n'* ]]; then
        echo 'A unique PR merge base is unavailable; selecting full regression.' >&2
        compare_base=''
        select_full_and_codec
      fi
    fi

    if [[ -n "$compare_base" ]]; then
      git diff --check "$compare_base" "$head_sha" --
      if ! changed_path_file="$(mktemp -- "${TMPDIR:-/tmp}/runtime-ci-scope.XXXXXX")"; then
        echo 'Could not stage the changed-file list; selecting full regression.' >&2
        select_full_and_codec
      else
        trap 'rm -f -- "$changed_path_file"' EXIT
        # A code file renamed to Markdown still removes runtime code. Disable
        # rename folding for classification so both paths are considered.
        if ! git diff --no-renames --name-only -z "$compare_base" "$head_sha" -- > "$changed_path_file" || \
           ! mapfile -d '' -t changed_paths < "$changed_path_file"; then
          echo 'Could not enumerate changed files; selecting full regression.' >&2
          select_full_and_codec
        elif ((${#changed_paths[@]} == 0)); then
          echo 'No changed paths; selecting no test phases.'
        else
          all_markdown=true
          codec_changed=false
          for path in "${changed_paths[@]}"; do
            # Preserve classification of relocated Entis files in monorepo diffs.
            path="${path#apps/entis/}"
            case "$path" in
              *.md) ;;
              *) all_markdown=false ;;
            esac
            case "$path" in
              *.md) ;;
              .github/workflows/asset-free-runtime.yml|godot_port/tools/runtime_ci_scope.sh|\
              godot_port/tools/codec*|godot_port/tools/yzk_codec.cc|\
              godot_port/tools/build_codec_extension.sh|godot_port/codec/*|\
              godot_port/tests/run_asset_free_ci_smoke.sh|\
              godot_port/tests/native_codec*|godot_port/tests/native_mei_background*|\
              godot_port/tests/codec_decode_worker_test.cc|godot_port/tests/codec_mei_prefetch_test.cc|\
              godot_port/tests/run_native_media_worker_smoke.sh|godot_port/tests/native_save_writer_smoke.gd|godot_port/tests/mio_pcm8_playback_smoke.gd*|\
              godot_port/tests/codec_defined_integer_test.cc|godot_port/tests/codec_asan_loader.c|\
              godot_port/tests/codec_mei_*_test.cc|godot_port/tests/codec_mei_highway_targets.h|\
              godot_port/tests/run_asset_free_ci_smoke.sh|\
              godot_port/tests/codec_golden/*)
                codec_changed=true ;;
            esac
          done
          if [[ "$all_markdown" == true ]]; then
            echo 'Markdown-only change; selecting no heavy Runtime CI phases.'
          else
            select_full
            run_codec_sanitizers="$codec_changed"
          fi
        fi
      fi
    fi
  fi
fi

printf 'run_quick_guards=%s\n' "$run_quick_guards"
printf 'run_full_regression=%s\n' "$run_full_regression"
printf 'run_codec_sanitizers=%s\n' "$run_codec_sanitizers"
if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  printf 'run_quick_guards=%s\n' "$run_quick_guards" >> "$GITHUB_OUTPUT"
  printf 'run_full_regression=%s\n' "$run_full_regression" >> "$GITHUB_OUTPUT"
  printf 'run_codec_sanitizers=%s\n' "$run_codec_sanitizers" >> "$GITHUB_OUTPUT"
fi
