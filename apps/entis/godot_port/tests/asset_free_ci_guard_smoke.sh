#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
repo_root="$(git -C "$script_dir/../.." rev-parse --show-toplevel)"
repo_root="$(cd "$repo_root" && pwd -P)"
runner_source="$script_dir/run_asset_free_ci_smoke.sh"
real_find="$(command -v find)"
tmp_parent="$(realpath -m -- "${TMPDIR:-/tmp}")"
case "$tmp_parent/" in
  "$repo_root/"*)
    echo "Guard-smoke temporary directory must be outside the checkout: $tmp_parent" >&2
    exit 2
    ;;
esac
if [[ ! -d "$tmp_parent" ]]; then
  echo "Guard-smoke temporary directory does not exist: $tmp_parent" >&2
  exit 2
fi
tmp_root="$(mktemp -d --tmpdir="$tmp_parent" yzk-asset-free-guard-smoke.XXXXXX)"
repo="$tmp_root/repo"
cleanup() {
  rm -rf -- "$tmp_root"
}
trap cleanup EXIT

mkdir -p "$repo/godot_port/tests"
cp -- "$runner_source" "$repo/godot_port/tests/run_asset_free_ci_smoke.sh"
chmod +x "$repo/godot_port/tests/run_asset_free_ci_smoke.sh"
git -C "$repo" init -q
git -C "$repo" config user.name "Asset-free guard smoke"
git -C "$repo" config user.email "asset-free-guard@example.invalid"
git -C "$repo" add godot_port/tests/run_asset_free_ci_smoke.sh
git -C "$repo" commit -qm "Create isolated guard test fixture"

fake_godot="$tmp_root/godot"
cat > "$fake_godot" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "--version" ]]; then
  echo "4.7.stable.official.guard-smoke"
  exit 0
fi
echo "Asset guard failed open and invoked Godot unexpectedly: $*" >&2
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
if [[ -f "$count_file" ]]; then
  read -r count < "$count_file"
fi
count=$((count + 1))
printf '%s\n' "$count" > "$count_file"
if ((count == FIND_FAIL_ON)); then
  echo "simulated find failure" >&2
  exit 73
fi
exec "$REAL_FIND" "$@"
EOF
chmod +x "$find_bin/find"

expect_guard_rejection() {
  local label="$1" expected="$2" status output
  shift 2
  if output="$(env \
    GODOT_BIN="$fake_godot" \
    YOSUGA_GAME_DIR= \
    RUNNER_TEMP="$tmp_root" \
    REAL_FIND="$real_find" \
    "$@" \
    "$repo/godot_port/tests/run_asset_free_ci_smoke.sh" --extension-free 2>&1)"; then
    status=0
  else
    status=$?
  fi
  if ((status == 0)) || [[ "$output" != *"$expected"* ]]; then
    printf 'FAIL %s (exit %s); expected guard diagnostic %q; output:\n%s\n' \
      "$label" "$status" "$expected" "$output" >&2
    return 1
  fi
  printf 'PASS asset-free guard rejects %s\n' "$label"
}

expect_guard_rejection \
  "resource scan errors" \
  "Failed to scan the checkout for protected game resources." \
  PATH="$find_bin:$PATH" FIND_COUNT_FILE="$tmp_root/find-resource.count" FIND_FAIL_ON=1
expect_guard_rejection \
  "symlink scan errors" \
  "Failed to scan the checkout for symlinks." \
  PATH="$find_bin:$PATH" FIND_COUNT_FILE="$tmp_root/find-symlink.count" FIND_FAIL_ON=2

: > "$repo/synthetic.NOa"
expect_guard_rejection \
  "protected game-resource suffixes" \
  "Refusing asset-free tests; protected game resource file(s) found in checkout:"
rm -- "$repo/synthetic.NOa"
ln -s "$tmp_root" "$repo/external-link"
expect_guard_rejection \
  "checkout symlinks" \
  "Refusing asset-free tests; checkout symlinks could expose external resources:"
rm -- "$repo/external-link"
expect_guard_rejection \
  "in-checkout temporary paths" \
  "Asset-guard temporary directory must be outside the checkout:" \
  RUNNER_TEMP="$repo"

printf 'PASS asset-free CI guard failure smoke (5 cases)\n'
