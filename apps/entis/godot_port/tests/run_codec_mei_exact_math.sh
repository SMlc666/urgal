#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
tests="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
build="$(mktemp -d -t yzk-mei-exact.XXXXXXXX)"
trap 'rm -f -- "$build/idct" "$build/filter" "$build/prediction"; rmdir -- "$build"' EXIT
cxx="${CXX:-c++}"
flags=(-std=c++17 -Wall -Wextra -Werror)
runner_args=()
case "${1:-test}" in
  test) flags+=(-O3) ;;
  bench) flags+=(-O3); runner_args+=(--bench) ;;
  scalar) flags+=(-O2 -DYZK_CODEC_PORTABLE_MATH_TEST) ;;
  sanitized)
    flags+=(-O1 -g -fno-omit-frame-pointer -fsanitize=address,undefined -fno-sanitize-recover=all)
    export ASAN_OPTIONS="${ASAN_OPTIONS:-detect_leaks=0}"
    ;;
  *) echo "usage: $0 [test|bench|scalar|sanitized]" >&2; exit 2 ;;
esac
for test in idct filter; do
  "$cxx" "${flags[@]}" "$tests/codec_mei_${test}_test.cc" -o "$build/$test"
  "$build/$test" "${runner_args[@]}"
done
if [[ "${1:-test}" != bench ]]; then
  "$cxx" "${flags[@]}" "$tests/codec_mei_prediction_test.cc" -o "$build/prediction"
  "$build/prediction"
fi
