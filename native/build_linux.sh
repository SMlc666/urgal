#!/usr/bin/env bash
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$DIR/bin/linux" "$DIR/build"

echo "[Urgal Native] Compiling liburgal_native.so (C++20, zero-dependency Godot 4.7 GDExtension)..."
g++ -O3 -std=c++20 -shared -fPIC -fvisibility=hidden -fvisibility-inlines-hidden -pthread -Wall -Wextra \
    -I"$DIR/include" -I"$DIR/codecs/kogado_hy" -I"$DIR/codecs/entis_gls" -I"$DIR/codecs/mpeg1" \
    "$DIR/codecs/kogado_hy/hy_codec.cpp" \
    "$DIR/codecs/entis_gls/entis_codec.cpp" \
    "$DIR/codecs/mpeg1/mpeg1_kernels_hwy.cpp" \
    "$DIR/codecs/mpeg1/mpeg1_video.cpp" \
    "$DIR/codecs/mpeg1/mp2_audio.cpp" \
    "$DIR/codecs/mpeg1/mpeg1_decoder.cpp" \
    "$DIR/src/urgal_core_loader.cpp" \
    "$DIR/src/urgal_gdext.cpp" \
    -ldl \
    -o "$DIR/bin/linux/liburgal_native.so"

echo "[Urgal Native] Compiling test_hy_codec..."
g++ -O3 -std=c++20 -Wall -Wextra \
    -I"$DIR/include" -I"$DIR/codecs/kogado_hy" \
    "$DIR/codecs/kogado_hy/hy_codec.cpp" \
    "$DIR/tests/test_hy_codec.cpp" \
    -o "$DIR/build/test_hy_codec"

echo "[Urgal Native] Compiling test_mpeg1_codec..."
g++ -O3 -std=c++20 -Wall -Wextra \
    -I"$DIR/include" -I"$DIR/codecs/mpeg1" \
    "$DIR/codecs/mpeg1/mpeg1_kernels_hwy.cpp" \
    "$DIR/codecs/mpeg1/mpeg1_video.cpp" \
    "$DIR/codecs/mpeg1/mp2_audio.cpp" \
    "$DIR/codecs/mpeg1/mpeg1_decoder.cpp" \
    "$DIR/tests/test_mpeg1_codec.cpp" \
    -o "$DIR/build/test_mpeg1_codec"

echo "[Urgal Native] Compiling test_vfs_api..."
g++ -O3 -std=c++20 -Wall -Wextra \
    -I"$DIR/include" \
    "$DIR/tests/test_vfs_api.cpp" \
    -o "$DIR/build/test_vfs_api"

echo "[Urgal Native] Compiling liburgal_mock_core.so..."
g++ -O3 -std=c++20 -shared -fPIC -fvisibility=hidden -fvisibility-inlines-hidden -Wall -Wextra -Wpedantic -Werror \
    -I"$DIR/include" \
    "$DIR/tests/mock_urgal_core.cpp" \
    -o "$DIR/build/liburgal_mock_core.so"

echo "[Urgal Native] Compiling test_core_loader..."
g++ -O3 -std=c++20 -pthread -Wall -Wextra -Wpedantic -Werror \
    -I"$DIR/include" \
    "$DIR/src/urgal_core_loader.cpp" \
    "$DIR/tests/test_core_loader.cpp" \
    -ldl \
    -o "$DIR/build/test_core_loader"

echo "[Urgal Native] Build complete:"
ls -lh \
    "$DIR/bin/linux/liburgal_native.so" \
    "$DIR/build/test_hy_codec" \
    "$DIR/build/test_mpeg1_codec" \
    "$DIR/build/test_vfs_api" \
    "$DIR/build/liburgal_mock_core.so" \
    "$DIR/build/test_core_loader"
