#!/bin/sh
set -eu
here="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
codec="${1:?Specify Urgal checkout}/native/codecs/kogado_hy"
out="${2:-$here/sr_range}"
"${CXX:-c++}" -std=c++20 -O2 -Wall -Wextra -I"$codec" "$codec/hy_codec.cpp" "$here/sr_range.cpp" -o "$out"
