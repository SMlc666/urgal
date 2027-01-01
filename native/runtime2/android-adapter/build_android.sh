#!/usr/bin/env bash
# Build only the generated native Android adapter, no game/script/media data.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd -P)"
abi="${1:?usage: build_android.sh <arm64-v8a|x86_64> <output-directory>}"
out="${2:?expected explicit output directory}"
[[ $# -eq 2 ]]
case "$abi" in
  arm64-v8a) target=aarch64-linux-android ;;
  x86_64) target=x86_64-linux-android ;;
  *) echo "Unsupported ABI: $abi" >&2; exit 2 ;;
esac
[[ "$(uname -s)" == Linux && "$(uname -m)" == x86_64 ]]
ndk="${ANDROID_NDK_HOME:?Set ANDROID_NDK_HOME to official NDK 28.2.13676358}"
grep -Eq '^Pkg.Revision[[:space:]]*=[[:space:]]*28\.2\.13676358[[:space:]]*$' "$ndk/source.properties"
toolchain="$ndk/toolchains/llvm/prebuilt/linux-x86_64"
cc="$toolchain/bin/${target}24-clang"
cxx="$toolchain/bin/${target}24-clang++"
ar="$toolchain/bin/llvm-ar"
ranlib="$toolchain/bin/llvm-ranlib"
for tool in "$cc" "$cxx" "$ar" "$ranlib" "$toolchain/bin/llvm-nm" "$toolchain/bin/llvm-readelf"; do test -x "$tool"; done
test -d "$toolchain/sysroot/usr/include"
resource_dir="$("$cc" -print-resource-dir)"
test -f "$resource_dir/include/stddef.h"
[[ "$(rustc +1.101.0 --version)" == rustc\ 1.101.0\ * ]]
rustup target list --toolchain 1.101.0 --installed | grep -Fx "$target"
target_dir="${CARGO_TARGET_DIR:?Use a separate scratch CARGO_TARGET_DIR}"
mkdir -p "$target_dir" "$out/$abi"
target_dir="$(cd "$target_dir" && pwd -P)"
out="$(cd "$out" && pwd -P)"
key="${target//-/_}"
upper="${key^^}"
export "CARGO_TARGET_${upper}_LINKER=$cc"
export "CARGO_TARGET_${upper}_AR=$ar"
export "CARGO_TARGET_${upper}_RUSTFLAGS=-C link-arg=-Wl,-z,max-page-size=16384 -C link-arg=-Wl,-z,common-page-size=16384"
export "CC_${key}=$cc" "CXX_${key}=$cxx" "AR_${key}=$ar" "RANLIB_${key}=$ranlib"
# Bindgen runs on the host, but its headers and target must be the actual
# Android ABI's API24 sysroot, not the Linux host C headers.
export "BINDGEN_EXTRA_CLANG_ARGS_${key}=--target=${target}24 --sysroot=$toolchain/sysroot -resource-dir=$resource_dir"
cd "$here"
cargo +1.101.0 build --locked --release --lib --target "$target" --target-dir "$target_dir"
built="$target_dir/$target/release/liburgal_android_adapter.so"
test -s "$built"
python3 -B "$here/check_generated_apk.py" --elf "$abi" "$built"
# Exactly the five agreed JNI methods must be present. No alternate runtime
# entrypoint or compatibility path is inferred from a successful link.
actual="$("$toolchain/bin/llvm-nm" -D --defined-only "$built" | awk '$NF ~ /^Java_/ {print $NF}' | LC_ALL=C sort)"
expected="$(for method in Close Draw Invalidate Retire Start; do printf 'Java_org_urgal_player_preview_native2_NativeGeneratedBridge_native%s\n' "$method"; done)"
[[ "$actual" == "$expected" ]]
# Only Android public system libraries are allowed; no desktop DSO or
# un-packaged C++ runtime. An unexpected dependency fails for investigation.
dynamic="$("$toolchain/bin/llvm-readelf" -d "$built")"
needed_lines="$(sed -n 's/.*(NEEDED).*\[\([^]]*\)\].*/\1/p' <<<"$dynamic")"
grep -Fx libandroid.so <<<"$needed_lines"
while IFS= read -r needed; do
  case "$needed" in
    libandroid.so|libc.so|libdl.so|libm.so|liblog.so|libvulkan.so|libOpenSLES.so|libaaudio.so|libz.so) ;;
    *) echo "Unexpected Android adapter dependency: $needed" >&2; exit 1 ;;
  esac
done <<<"$needed_lines"
install -m 755 "$built" "$out/$abi/liburgal_android_adapter.so"
cmp "$built" "$out/$abi/liburgal_android_adapter.so"
printf 'ANDROID_ADAPTER_BUILD=PASS abi=%s api=24 ndk=28.2.13676358 sha256=%s\n' "$abi" "$(sha256sum "$built" | cut -d' ' -f1)"
