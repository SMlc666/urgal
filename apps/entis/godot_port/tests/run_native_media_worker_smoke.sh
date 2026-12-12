#!/usr/bin/env bash
set -euo pipefail

test_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
work="$(mktemp -d)"
worker="$work/worker"
mei="$work/mei"
trap 'rm -f -- "$worker" "$mei"; rmdir -- "$work"' EXIT

flags=(-std=c++17 -O2 -Wall -Wextra -Werror -pedantic -pthread)
case "${YZK_MEDIA_TEST_SANITIZERS:-0}" in
  0) ;;
  1) flags+=(-O1 -g -fno-omit-frame-pointer
    -fsanitize=address,undefined -fno-sanitize-recover=all) ;;
  *) printf 'YZK_MEDIA_TEST_SANITIZERS must be 0 or 1\n' >&2; exit 2 ;;
esac
"${CXX:-c++}" "${flags[@]}" "$test_dir/codec_decode_worker_test.cc" -o "$worker"
"${CXX:-c++}" "${flags[@]}" "$test_dir/codec_mei_prefetch_test.cc" -o "$mei"
"$worker"
"$mei"
