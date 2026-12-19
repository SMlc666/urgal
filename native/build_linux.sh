#!/usr/bin/env bash
# Compatibility entry point: CMake is the source of native targets on all OSes.
set -euo pipefail
dir="$(cd "$(dirname "$0")" && pwd -P)"
cmake -S "$dir" -B "$dir/build" -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=ON \
    "-DURGAL_CODEC_USE_HIGHWAY=${URGAL_CODEC_USE_HIGHWAY:-OFF}"
cmake --build "$dir/build" --parallel "${URGAL_BUILD_JOBS:-3}"
