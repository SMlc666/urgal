#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
repo_root="$(cd "$script_dir/../.." && pwd -P)"
real_find="$(command -v find)"
tmp_parent="$(realpath -e -- "${TMPDIR:-/tmp}")"
case "$tmp_parent/" in
  "$repo_root/"*) echo "Smoke temporary directory must be outside the checkout: $tmp_parent" >&2; exit 2 ;;
esac
tmp_root="$(mktemp -d --tmpdir="$tmp_parent" yzk-tone-pixel-guard-smoke.XXXXXX)"
cleanup() { rm -rf -- "$tmp_root"; }
trap cleanup EXIT

fixture="$tmp_root/checkout"
mkdir -p "$fixture/godot_port/tests"
cp -- "$script_dir/run_tone_pixel_ci.sh" "$fixture/godot_port/tests/"
cp -- "$script_dir/asset_free_checkout_guard.sh" "$fixture/godot_port/tests/"
chmod +x "$fixture/godot_port/tests/"*.sh
fake_godot="$tmp_root/fake-godot"
godot_calls="$tmp_root/godot-calls"
cat > "$fake_godot" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${GODOT_CALLS:?}"
exit 97
EOF
chmod +x "$fake_godot"

find_bin="$tmp_root/find-bin"
mkdir -p "$find_bin"
cat > "$find_bin/find" <<'EOF'
#!/usr/bin/env bash
set -u
count_file="${FIND_COUNT_FILE:?}"
count=0
[[ ! -f "$count_file" ]] || read -r count < "$count_file"
count=$((count + 1))
printf '%s\n' "$count" > "$count_file"
if ((count == FIND_FAIL_ON)); then
  echo "simulated find failure" >&2
  exit 73
fi
exec "$REAL_FIND" "$@"
EOF
chmod +x "$find_bin/find"

expect_rejection() {
  local label="$1" diagnostic="$2" status=0 output
  shift 2
  rm -f -- "$godot_calls"
  if output="$(env PATH="$PATH" GODOT_BIN="$fake_godot" GODOT_CALLS="$godot_calls" \
      REAL_FIND="$real_find" YOSUGA_GAME_DIR= RUNNER_TEMP="$tmp_root" \
      "$@" "$fixture/godot_port/tests/run_tone_pixel_ci.sh" 2>&1)"; then
    status=0
  else
    status=$?
  fi
  if ((status == 0)) || [[ "$output" != *"$diagnostic"* ]]; then
    printf 'FAIL %s (exit %s); expected %q, got:\n%s\n' "$label" "$status" "$diagnostic" "$output" >&2
    return 1
  fi
  if [[ -e "$godot_calls" ]]; then
    printf 'FAIL %s invoked a pixel/Godot process:\n' "$label" >&2
    cat "$godot_calls" >&2
    return 1
  fi
  printf 'PASS tone-pixel guard rejects %s before Godot\n' "$label"
}

expect_rejection "non-empty game directory" "YOSUGA_GAME_DIR must be empty" YOSUGA_GAME_DIR=/games/yosuga
expect_rejection "resource scan failure" "Failed to scan the checkout for protected game resources." \
  PATH="$find_bin:$PATH" FIND_COUNT_FILE="$tmp_root/find-resource.count" FIND_FAIL_ON=1
expect_rejection "symlink scan failure" "Failed to scan the checkout for symlinks." \
  PATH="$find_bin:$PATH" FIND_COUNT_FILE="$tmp_root/find-symlink.count" FIND_FAIL_ON=2
: > "$fixture/embedded.CsX"
expect_rejection "protected resource file" "protected game resource file(s) found in checkout:"
rm -- "$fixture/embedded.CsX"
ln -s "$tmp_root" "$fixture/external-resource-link"
expect_rejection "checkout symlink" "checkout symlinks could expose external resources:"
rm -- "$fixture/external-resource-link"
expect_rejection "in-checkout temporary root" "Asset-guard temporary directory must be outside the checkout:" RUNNER_TEMP="$fixture"

printf 'PASS tone-pixel asset isolation guard smoke (6 cases)\n'
