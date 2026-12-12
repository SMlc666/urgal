#!/usr/bin/env bash
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$DIR/bin/linux" "$DIR/build"

echo "[Urgal Native] Compiling liburgal_native.so (C++20, zero-dependency Godot 4.7 GDExtension)..."
g++ -O3 -std=c++20 -shared -fPIC -fvisibility=hidden -Wall -Wextra \
    -I"$DIR/include" -I"$DIR/codecs/kogado_hy" -I"$DIR/codecs/entis_gls" \
    "$DIR/codecs/kogado_hy/hy_codec.cpp" \
    "$DIR/codecs/entis_gls/entis_codec.cpp" \
    "$DIR/src/urgal_gdext.cpp" \
    -o "$DIR/bin/linux/liburgal_native.so"

echo "[Urgal Native] Compiling test_hy_codec..."
g++ -O3 -std=c++20 -Wall -Wextra \
    -I"$DIR/include" -I"$DIR/codecs/kogado_hy" \
    "$DIR/codecs/kogado_hy/hy_codec.cpp" \
    "$DIR/tests/test_hy_codec.cpp" \
    -o "$DIR/build/test_hy_codec"

echo "[Urgal Native] Build complete:"
ls -lh "$DIR/bin/linux/liburgal_native.so" "$DIR/build/test_hy_codec"
