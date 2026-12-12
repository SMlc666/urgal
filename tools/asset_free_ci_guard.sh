#!/usr/bin/env bash
# Fail closed if the current Git index contains game assets or filesystem links.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$root"

index="$(mktemp -- "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/urgal-index.XXXXXXXX")"
trap 'rm -f -- "$index"' EXIT
git ls-files --stage -z > "$index"

status=0
while IFS= read -r -d '' entry; do
    mode="${entry%% *}"
    path="${entry#*$'\t'}"
    case "$mode" in
        120000|160000)
            printf '[FAIL] Symlink or gitlink in asset-free index: %q\n' "$path" >&2
            status=1
            ;;
    esac
    case "${path,,}" in
        *.pak|*.noa|*.ypf|*.arc|*.adp|*.bmp|*.eri|*.mei|*.mio|*.csx|*.sav|*.exe|*.dll|*.ogg|*.wav|*.mp3|*.flac|*.mpg|*.mpeg|*.zip|*.7z|*.rar|*.iso)
            printf '[FAIL] Protected game asset suffix in index: %q\n' "$path" >&2
            status=1
            ;;
    esac
done < "$index"
((status == 0)) || exit "$status"
printf '[PASS] Asset-free Git index\n'
