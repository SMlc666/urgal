#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
repo_root="$(cd "$script_dir/../.." && pwd -P)"
launcher="$repo_root/play.sh"
project="$repo_root/godot_port"
temp="$(mktemp -d -- "${TMPDIR:-/tmp}/entis-launcher-smoke.XXXXXX")"
trap 'rm -rf -- "$temp"' EXIT

export LAUNCH_ARGS="$temp/args"
export YOSUGA_GAME_DIR="$temp/game with spaces"
export FAKE_GODOT_VERSION=4.7.stable.official.fixture
fake="$temp/godot with spaces"
cat > "$fake" <<'GODOT'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == --version ]]; then
    printf '%s\n' "$FAKE_GODOT_VERSION"
    exit 0
fi
printf '%s\0' "$@" > "$LAUNCH_ARGS"
GODOT
chmod +x "$fake"
ln -s "$fake" "$temp/godot"

check_args() {
    printf '%s\0' "$@" > "$temp/expected"
    if ! cmp -s -- "$LAUNCH_ARGS" "$temp/expected"; then
        printf 'FAIL launcher argument mismatch\n' >&2
        exit 1
    fi
    rm -f -- "$LAUNCH_ARGS"
}
check_rejected() {
    local marker="$1"
    shift
    if "$@" > "$temp/error" 2>&1; then
        printf 'FAIL launcher accepted invalid Godot selection\n' >&2
        exit 1
    fi
    grep -Fq -- "$marker" "$temp/error"
    [[ ! -e "$LAUNCH_ARGS" ]]
}

for help in --help -h; do
    PATH="$temp/no-path" GODOT_BIN="$temp/bogus" "$BASH" "$launcher" "$help" > "$temp/help"
    grep -Fq -- '--inspector' "$temp/help"
done
check_rejected "$temp/does not exist" \
    env PATH="$temp:$PATH" GODOT_BIN="$temp/does not exist" "$launcher" --title
check_rejected '4.7' env GODOT_BIN="$fake" FAKE_GODOT_VERSION=4.6.stable.official "$launcher" --title
check_rejected '4.7' env GODOT_BIN="$fake" FAKE_GODOT_VERSION=unknown "$launcher" --title

GODOT_BIN="$fake" "$launcher" >/dev/null
check_args --path "$project" res://scenes/adv_player.tscn -- --title "$YOSUGA_GAME_DIR"
GODOT_BIN="$fake" "$launcher" --game >/dev/null
check_args --path "$project" res://scenes/adv_player.tscn -- "$YOSUGA_GAME_DIR"
GODOT_BIN="$fake" "$launcher" --scenario 00_A020 >/dev/null
check_args --path "$project" res://scenes/adv_player.tscn -- --scenario 00_A020 "$YOSUGA_GAME_DIR"
GODOT_BIN="$fake" "$launcher" --inspector >/dev/null
check_args --path "$project" res://scenes/archive_inspector.tscn -- "$YOSUGA_GAME_DIR"
GODOT_BIN="$fake" FAKE_GODOT_VERSION=4.10.stable.fixture "$launcher" --editor >/dev/null
check_args -e --path "$project"
PATH="$temp:$PATH" GODOT_BIN='' "$launcher" --title >/dev/null
check_args --path "$project" res://scenes/adv_player.tscn -- --title "$YOSUGA_GAME_DIR"

printf 'PASS launcher: help without Godot, selection, minimum version, and argument forwarding.\n'
