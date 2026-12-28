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
cp -- "$runner_source" "$script_dir/asset_free_checkout_guard.sh" "$repo/godot_port/tests/"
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

: > "$repo/staged-audio.bgm"
git -C "$repo" add -f staged-audio.bgm
rm -- "$repo/staged-audio.bgm"
expect_guard_rejection "index-only protected resource" "Protected game asset suffix in index"
git -C "$repo" rm --cached -q staged-audio.bgm

mkdir -p "$repo/third_party/siglus_rs" "$repo/native/bin/linux"
for suffix in bgm pck png mp4 bin so; do
  marker="$repo/third_party/siglus_rs/generated.$suffix"
  : > "$marker"
  expect_guard_rejection "materialized vendor .$suffix" "protected game resource file(s)"
  rm -- "$marker"
done

# A reviewed gitlink admits source, not an arbitrary vendor or audio file.
revision="$(git -C "$repo" rev-parse HEAD)"
git -C "$repo" update-index --add --cacheinfo 160000,"$revision",third_party/ethornell-rs
"$repo/godot_port/tests/asset_free_checkout_guard.sh" "$repo" "$tmp_root"
git -C "$repo" update-index --add --cacheinfo 160000,"$revision",third_party/unknown-engine
expect_guard_rejection "unreviewed vendor gitlink" "Unexpected gitlink in asset-free index"
git -C "$repo" rm --cached -q third_party/unknown-engine
tone="$repo/third_party/ethornell-rs/crates/ethornell-vm/testdata/sine-440hz-10007-frames.ogg"
mkdir -p "$(dirname "$tone")"
printf 'not the pinned synthetic fixture' > "$tone"
expect_guard_rejection "substituted vendor sine fixture" "protected game resource file(s)"
rm -- "$tone"
ln -s "$tmp_root" "$tone"
expect_guard_rejection "symlinked vendor sine fixture" "protected game resource file(s)"
rm -- "$tone"

expect_guard_rejection "external original directory" "URGAL_SR_DIR must be empty" URGAL_SR_DIR=/games/sr
library="$repo/native/bin/linux/liburgal_native.so"
: > "$library"
guard="$repo/godot_port/tests/asset_free_checkout_guard.sh"
if "$guard" "$repo" "$tmp_root" >/dev/null 2>&1; then
  echo "FAIL source guard accepted an existing native library" >&2
  exit 1
fi
"$guard" --after-build "$repo" "$tmp_root"
git -C "$repo" add -f native/bin/linux/liburgal_native.so
expect_guard_rejection "staged native output despite post-build mode" "Protected game asset suffix in index"
rm -- "$library"
git -C "$repo" rm --cached -q native/bin/linux/liburgal_native.so

# An exact new native core output is allowed only after a reviewed build,
# never at checkout or in the Git index.
eth="$repo/native/bin/linux/liburgal_ethornell_core.so"
: > "$eth"
if "$guard" "$repo" "$tmp_root" >/dev/null 2>&1; then
  echo "FAIL source guard accepted an existing Ethornell native core" >&2
  exit 1
fi
"$guard" --after-build "$repo" "$tmp_root"
git -C "$repo" add -f native/bin/linux/liburgal_ethornell_core.so
expect_guard_rejection "staged Ethornell native output" "Protected game asset suffix in index"
git -C "$repo" rm --cached -q native/bin/linux/liburgal_ethornell_core.so
rm -- "$eth"
printf 'PASS asset-free CI guard failure smoke (21 cases)\n'
