#!/usr/bin/env bash
# Pinned ARM64 Android build; never infer Android from a Linux arm64 host.
set -euo pipefail
cd "$(dirname "$0")"
ndk="${ANDROID_NDK_HOME:?Set ANDROID_NDK_HOME to NDK r28b}"
grep -Eq '^Pkg.Revision[[:space:]]*=[[:space:]]*28\.1\.13356709[[:space:]]*$' "$ndk/source.properties"
cmake -S . -B build/android-arm64 \
  -DCMAKE_TOOLCHAIN_FILE="$ndk/build/cmake/android.toolchain.cmake" \
  -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-24 -DANDROID_STL=c++_static \
  "-DURGAL_CODEC_USE_HIGHWAY=${URGAL_CODEC_USE_HIGHWAY:-OFF}" -DBUILD_TESTING=OFF -DCMAKE_BUILD_TYPE=Release -DCMAKE_SKIP_RPATH=ON
cmake --build build/android-arm64 --target urgal_native --parallel "${URGAL_BUILD_JOBS:-3}"
lib=bin/android/arm64-v8a/liburgal_native.so
readelf -h "$lib" | grep -E '^ *Machine: *AArch64$'
readelf -n "$lib" | grep -F 'Android'
nm -D --defined-only "$lib" | awk '$NF=="urgal_native_init"{found=1} END{exit !found}'
if readelf -d "$lib" | grep -E 'lib(c\+\+_shared|stdc\+\+|c\.so\.6)'; then
  echo "Unexpected C++ shared library or host runtime dependency" >&2
  exit 1
fi
sha256sum "$lib"
