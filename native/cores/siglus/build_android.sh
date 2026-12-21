#!/usr/bin/env bash
# Pinned ARM64 Android cross-build for liburgal_siglus_core.so (16 KiB page aligned).
set -euo pipefail
cd "$(dirname "$0")"

ndk="${ANDROID_NDK_HOME:?Set ANDROID_NDK_HOME to NDK r28b}"
grep -Eq '^Pkg.Revision[[:space:]]*=[[:space:]]*28\.1\.13356709[[:space:]]*$' "$ndk/source.properties"

host_tag="linux-x86_64"
if [[ "$(uname -s)" == "Darwin" ]]; then
  host_tag="darwin-x86_64"
fi
toolchain="$ndk/toolchains/llvm/prebuilt/$host_tag/bin"
cc="$toolchain/aarch64-linux-android24-clang"
cxx="$toolchain/aarch64-linux-android24-clang++"
ar="$toolchain/llvm-ar"
ranlib="$toolchain/llvm-ranlib"
test -x "$cc"
test -x "$cxx"
test -x "$ar"

target_dir="${CARGO_TARGET_DIR:-$PWD/target-android}"
export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$cc"
export CARGO_TARGET_AARCH64_LINUX_ANDROID_AR="$ar"
export CARGO_TARGET_AARCH64_LINUX_ANDROID_RUSTFLAGS="-C link-arg=-Wl,-z,max-page-size=16384 -C link-arg=-Wl,-z,common-page-size=16384"
export CC_aarch64_linux_android="$cc"
export CXX_aarch64_linux_android="$cxx"
export CXXSTDLIB_aarch64_linux_android="c++_static"
export AR_aarch64_linux_android="$ar"
export RANLIB_aarch64_linux_android="$ranlib"

cargo build --locked --release --manifest-path Cargo.toml   --no-default-features --lib   --target aarch64-linux-android   --target-dir "$target_dir"

built="$target_dir/aarch64-linux-android/release/liburgal_siglus_core.so"
test -f "$built"

out_dir="../../bin/android/arm64-v8a"
mkdir -p "$out_dir"
lib="$out_dir/liburgal_siglus_core.so"
install -m 755 "$built" "$lib"

readelf -h "$lib" | grep -E '^ *Machine: *AArch64$'
nm -D --defined-only "$lib" | awk '$NF=="urgal_core_get_api"{found=1} END{exit !found}'
if readelf -d "$lib" | grep -E 'lib(c\+\+_shared|stdc\+\+|c\.so\.6|asound|pulse|jack|vulkan|X11|wayland|EGL|GL\.so)'; then
  echo "Unexpected host or C++ shared library dependency in $lib" >&2
  exit 1
fi
python3 - "$lib" <<'PY'
import struct, sys
from pathlib import Path

elf = Path(sys.argv[1]).read_bytes()
offset, = struct.unpack_from("<Q", elf, 32)
stride, count = struct.unpack_from("<HH", elf, 54)
loads = 0
for i in range(count):
    kind, _, pos, addr, _, size, _, align = struct.unpack_from("<IIQQQQQQ", elf, offset + i * stride)
    if kind == 1:
        loads += 1
        if align < 16384 or (addr - pos) % 16384:
            raise SystemExit(f"Unaligned PT_LOAD segment in {sys.argv[1]}: align={align}")
if not loads:
    raise SystemExit(f"No PT_LOAD segments in {sys.argv[1]}")
print(f"Verified 16 KiB alignment across {loads} PT_LOAD segments")
PY
sha256sum "$lib"
