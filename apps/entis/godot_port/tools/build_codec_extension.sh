#!/usr/bin/env bash
set -euo pipefail

# Build the Godot in-process codec extension, with opt-in standalone tests.
# This avoids the Boost
# filesystem dependency required by the separate arc_unpacker CLI tool.
project_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
sanitizers="${YOSUGA_CODEC_SANITIZERS:-0}"
case "$sanitizers" in
  0)
    cmake_sanitizers=OFF
    build_suffix=''
    ;;
  1)
    cmake_sanitizers=ON
    build_suffix='-sanitized'
    ;;
  *)
    echo 'YOSUGA_CODEC_SANITIZERS must be 0 or 1.' >&2
    exit 2
    ;;
esac
core_tests="${YOSUGA_CODEC_CORE_TESTS:-0}"
case "$core_tests" in
  0) cmake_core_tests=OFF ;;
  1) cmake_core_tests=ON ;;
  *) echo 'YOSUGA_CODEC_CORE_TESTS must be 0 or 1.' >&2; exit 2 ;;
esac
highway_args=()
case "${YOSUGA_CODEC_HIGHWAY:-auto}" in
  auto) ;; # Don't override a developer's explicit CMake cache choice.
  0) highway_args=(-DYZK_CODEC_USE_HIGHWAY=OFF) ;;
  1) highway_args=(-DYZK_CODEC_USE_HIGHWAY=ON) ;;
  *) echo 'YOSUGA_CODEC_HIGHWAY must be auto, 0, or 1.' >&2; exit 2 ;;
esac
source "$project_dir/tools/codec_build_sources.sh"
build_root="${YOSUGA_CODEC_BUILD_DIR:-$codec_reference_root/yzk2godot-codec-build}"
mkdir -p "$build_root"
build_dir="$build_root/build$build_suffix"

cmake -S "$project_dir/tools/codec" -B "$build_dir" \
  -DAU_SOURCE_DIR="$codec_arc_dir" \
  -DGODOTCPP_SOURCE_DIR="$codec_godot_cpp_dir" \
  -DCMAKE_BUILD_TYPE=Release \
  -DGODOTCPP_TARGET=template_release \
  -DGODOTCPP_API_VERSION=4.7 \
  -DCMAKE_SKIP_RPATH=ON \
  -DYZK_CODEC_SANITIZERS="$cmake_sanitizers" \
  -DYZK_CODEC_CORE_TESTS="$cmake_core_tests" "${highway_args[@]}"
cmake --build "$build_dir" --target yzk_codec --parallel "${YOSUGA_BUILD_JOBS:-4}"

if [[ "$core_tests" == 1 ]]; then
  cmake --build "$build_dir" --target codec_check_targets --parallel "${YOSUGA_BUILD_JOBS:-4}"
  (cd "$build_dir" && ctest --output-on-failure --timeout 90)
fi

runtime_dir="$project_dir/tools/bin/linux"
mkdir -p "$runtime_dir"
install -m 755 "$build_dir/libyzk_codec.so" "$runtime_dir/libyzk_codec.so"
(
  cd "$runtime_dir"
  files=(libyzk_codec.so)
  for helper in arc_unpacker erisan_decode; do
    [[ ! -f "$helper" ]] || files+=("$helper")
  done
  sha256sum -- "${files[@]}" > SHA256SUMS
  sha256sum --check SHA256SUMS
)
printf 'Installed Godot codec extension: %s\n' "$runtime_dir/libyzk_codec.so"
printf 'Wrote runtime artifact checksums: %s\n' "$runtime_dir/SHA256SUMS"
printf 'Persistent source and build tree: %s\n' "$build_root"
