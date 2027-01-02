#!/usr/bin/env bash
# Source-only ARM64 Android dynamic core build, no game/fixture inputs.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd -P)"
core="${1:?expected built-in core id}"
case "$core" in siglus|ethornell) ;; *) exit 2 ;; esac
cd "$here/$core"

ndk="${ANDROID_NDK_HOME:?Set ANDROID_NDK_HOME to NDK r28b}"
grep -Eq '^Pkg.Revision[[:space:]]*=[[:space:]]*28\.1\.13356709[[:space:]]*$' "$ndk/source.properties"

[[ "$(uname -s)" == Linux && "$(uname -m)" == x86_64 ]]
toolchain="$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin"
cc="$toolchain/aarch64-linux-android24-clang"
cxx="$toolchain/aarch64-linux-android24-clang++"
ar="$toolchain/llvm-ar"
ranlib="$toolchain/llvm-ranlib"
test -x "$cc"
test -x "$cxx"
test -x "$ar"

target_dir="${CARGO_TARGET_DIR:?Use a separate scratch directory for CARGO_TARGET_DIR}"
export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$cc"
export CARGO_TARGET_AARCH64_LINUX_ANDROID_AR="$ar"
export CARGO_TARGET_AARCH64_LINUX_ANDROID_RUSTFLAGS="-C link-arg=-Wl,-z,max-page-size=16384 -C link-arg=-Wl,-z,common-page-size=16384"
export CC_aarch64_linux_android="$cc"
export CXX_aarch64_linux_android="$cxx"
export CXXSTDLIB_aarch64_linux_android="c++_static"
export AR_aarch64_linux_android="$ar"
export RANLIB_aarch64_linux_android="$ranlib"

cargo build --locked --release --manifest-path Cargo.toml \
  --no-default-features --lib --target aarch64-linux-android --target-dir "$target_dir"

built="$target_dir/aarch64-linux-android/release/liburgal_${core}_core.so"
test -f "$built"

# Validate the new build before placing it at the inspected export path.
# The optional interaction and explicit bitmap work capabilities are
# implemented only by Ethornell; any accidental extra export is a failure.
"$toolchain/llvm-nm" -D --defined-only "$built" |
  awk -v core="$core" '
    $NF=="urgal_core_get_api" { base++ }
    $NF=="urgal_core_get_host_interaction_api" && core=="ethornell" { interaction++ }
    $NF=="urgal_core_get_host_bitmap_work_api" && core=="ethornell" { bitmap_work++ }
    $NF ~ /^urgal_/ && $NF!="urgal_core_get_api" && !(($NF=="urgal_core_get_host_interaction_api" || $NF=="urgal_core_get_host_bitmap_work_api") && core=="ethornell") { bad=1 }
    END {
      if (base!=1 || interaction!=(core=="ethornell" ? 1 : 0) || bitmap_work!=(core=="ethornell" ? 1 : 0) || bad) {
        print "Unexpected/missing Android core C ABI exports for " core > "/dev/stderr"
        exit 1
      }
      printf "ANDROID_NATIVE_CORE_EXPORTS=PASS core=%s base=%d host_interaction=%d bitmap_work=%d\n",core,base,interaction,bitmap_work
    }'
dynamic="$("$toolchain/llvm-readelf" -d "$built")"
if grep -Eq 'lib(c\+\+_shared|stdc\+\+|c\.so\.6|asound|pulse|jack|vulkan|X11|wayland|EGL|GL\.so)' <<<"$dynamic"; then
  echo "Unexpected host or C++ shared library dependency in Android ${core} core" >&2
  exit 1
fi
grep -F '(NEEDED)' <<<"$dynamic"
PYTHONPATH="../../../tools" python3 -B - "$built" <<'PY_ELF'
import sys
from pathlib import Path

from check_urgal_apk import check_elf

lib = Path(sys.argv[1])
check_elf(lib.name, lib.read_bytes())
PY_ELF

out_dir="../../bin/android/arm64-v8a"
mkdir -p "$out_dir"
install -m 755 "$built" "$out_dir/liburgal_${core}_core.so"
