#!/usr/bin/env bash
# One policy for Urgal and Entis. Check the index AND all materialized files,
# including ignored files and populated, reviewed engine gitlinks.
set -euo pipefail
after_build=false
if [[ "${1:-}" == --after-build ]]; then
  after_build=true
  shift
fi
if (($# != 2)); then
  echo "Usage: asset_free_checkout_guard.sh [--after-build] CHECKOUT SCAN_ROOT" >&2
  exit 2
fi
for name in YOSUGA_GAME_DIR URGAL_SR_DIR KOGADO_SR_DIR; do
  if [[ -n "${!name:-}" ]]; then
    printf '%s must be empty for asset-free CI.\n' "$name" >&2
    exit 2
  fi
done

if ! checkout="$(realpath -e -- "$1")" || [[ ! -d "$checkout" || "$checkout" == / ]]; then
  echo "Unable to canonicalize the asset-free checkout." >&2
  exit 2
fi
if ! scan_root="$(realpath -e -- "$2")" || [[ ! -d "$scan_root" ]]; then
  echo "Unable to canonicalize the asset-guard temporary directory." >&2
  exit 2
fi
case "$scan_root/" in
  "$checkout/"*)
    echo "Asset-guard temporary directory must be outside the checkout: $scan_root" >&2
    exit 2
    ;;
esac

if ! scan_output="$(mktemp --tmpdir="$scan_root" urgal-asset-free-guard.XXXXXX)"; then
  echo "Unable to create the asset-guard scan file outside the checkout." >&2
  exit 2
fi
trap 'rm -f -- "$scan_output"' EXIT

# Keep index and checkout extension policies identical and ASCII-only.
export LC_ALL=C
suffixes=(pak noa ypf arc adp bmp eri mei mio csx sav exe dll dylib ogg wav mp3 flac mpg mpeg zip 7z rar iso bgm pck png mp4 bin so jpg jpeg gif webp webm avi mkv wma apk aab)
suffix_expression=()
blocked_suffixes=:
for suffix in "${suffixes[@]}"; do
  if ((${#suffix_expression[@]})); then suffix_expression+=(-o); fi
  suffix_expression+=(-iname "*.$suffix")
  blocked_suffixes+="$suffix:"
done

# The Ethornell core's upstream audio unit test uses a generated 440 Hz sine
# (10,007 frames), not game audio. Permit precisely that immutable public
# fixture in the vendor worktree, with its reviewed digest. The Urgal index
# still rejects all .ogg files; a new/replaced fixture requires explicit review.
allowed_vendor_fixture() {
  [[ "$1" == third_party/ethornell-rs/crates/ethornell-vm/testdata/sine-440hz-10007-frames.ogg ]] || return 1
  local digest
  digest="$(sha256sum -- "$2")" || return 1
  [[ "${digest%% *}" == 2fffea1406534113711883b13680a38218a3ee9d61d1ef34ebd42a3496914e99 ]]
}

# Never allow a prebuilt library in the index. These exceptions exist only for a
# re-scan immediately AFTER a reviewed local compiler build/editor import.
allowed_build_output() {
  [[ "$after_build" == true ]] || return 1
  case "$1" in
    .godot/uid_cache.bin|apps/entis/godot_port/.godot/uid_cache.bin|godot_port/.godot/uid_cache.bin|\
    native/bin/linux/liburgal_native.so|native/build/liburgal_mock_core.so|native/bin/android/arm64-v8a/liburgal_native.so|native/bin/android/arm64-v8a/liburgal_siglus_core.so|\
    native/bin/linux/liburgal_ethornell_core.so|native/bin/windows/urgal_native.dll|native/bin/windows/urgal_ethornell_core.dll|native/bin/android/arm64-v8a/liburgal_ethornell_core.so|\
    apps/entis/godot_port/tools/bin/linux/libyzk_codec.so|apps/entis/godot_port/android/libs/arm64-v8a/libyzk_codec.so|\
    godot_port/tools/bin/linux/libyzk_codec.so|godot_port/android/libs/arm64-v8a/libyzk_codec.so|\
    engines/entis_gls/generated/tools/bin/linux/libyzk_codec.so|engines/entis_gls/generated/android/libs/arm64-v8a/libyzk_codec.so)
      return 0
      ;;
  esac
  [[ "$1" =~ ^native/build/(android-arm64/)?CMakeFiles/[0-9]+\.[0-9]+\.[0-9]+/CMakeDetermineCompilerABI_CXX\.bin$ ]]
}

if [[ -L "$checkout/.git" || -L "$checkout/third_party/siglus_rs/.git" ||
      -L "$checkout/third_party/ethornell-rs/.git" ]]; then
  echo "Refusing asset-free tests; checkout symlinks could expose external resources:" >&2
  exit 1
fi
if [[ -e "$checkout/.git" ]]; then
  if ! git -C "$checkout" ls-files --stage -z > "$scan_output"; then
    echo "Failed to scan asset-free Git index." >&2
    exit 1
  fi
  index_status=0
  while IFS= read -r -d '' entry; do
    mode="${entry%% *}"
    path="${entry#*$'\t'}"
    case "$mode" in
      120000)
        printf '[FAIL] Symlink in asset-free index: %q\n' "$path" >&2
        index_status=1
        ;;
      160000)
        if [[ "$path" != third_party/siglus_rs && "$path" != third_party/ethornell-rs ]]; then
          printf '[FAIL] Unexpected gitlink in asset-free index: %q\n' "$path" >&2
          index_status=1
        fi
        ;;
    esac
    ext="${path##*.}"
    if [[ "$ext" =~ ^[A-Za-z0-9]+$ && "$blocked_suffixes" == *":${ext,,}:"* ]]; then
      printf '[FAIL] Protected game asset suffix in index: %q\n' "$path" >&2
      index_status=1
    fi
  done < "$scan_output"
  ((index_status == 0)) || exit "$index_status"
fi

if ! find -P "$checkout" -path "$checkout/.git" -prune -o \
  -path "$checkout/third_party/siglus_rs/.git" -prune -o \
  -path "$checkout/third_party/ethornell-rs/.git" -prune -o \
  \( -type f -o -type l \) \( "${suffix_expression[@]}" \) -print0 > "$scan_output"; then
  echo "Failed to scan the checkout for protected game resources." >&2
  exit 1
fi
status=0
while IFS= read -r -d '' file; do
  path="${file#"$checkout"/}"
  if [[ ! -L "$file" ]] && { allowed_build_output "$path" || allowed_vendor_fixture "$path" "$file"; }; then
    continue
  fi
  if ((status == 0)); then
    printf 'Refusing asset-free tests; protected game resource file(s) found in checkout:\n' >&2
  fi
  printf '  %q\n' "$path" >&2
  status=1
done < "$scan_output"
((status == 0)) || exit "$status"

if ! find -P "$checkout" -path "$checkout/.git" -prune -o \
  -path "$checkout/third_party/siglus_rs/.git" -prune -o \
  -path "$checkout/third_party/ethornell-rs/.git" -prune -o -type l -print0 > "$scan_output"; then
  echo "Failed to scan the checkout for symlinks." >&2
  exit 1
fi
mapfile -d '' -t checkout_symlinks < "$scan_output"
if ((${#checkout_symlinks[@]})); then
  printf 'Refusing asset-free tests; checkout symlinks could expose external resources:\n' >&2
  printf '  %q\n' "${checkout_symlinks[@]}" >&2
  exit 1
fi
printf '[PASS] Asset-free Git index and materialized checkout (including third_party)\n'
