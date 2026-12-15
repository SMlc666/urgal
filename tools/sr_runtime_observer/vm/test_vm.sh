#!/bin/sh
set -eu
here="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
root="${1:?Specify Urgal checkout}"
codec="$root/native/codecs/kogado_hy"
temp="$(mktemp -d)"
trap 'rm -rf -- "$temp"' EXIT
export SR_VM_RANGE="$temp/decoder" SR_VM_FIXTURE="$temp/fixture"
"$here/build_range.sh" "$root" "$SR_VM_RANGE"
"${CXX:-c++}" -std=c++20 -O2 -I"$codec" "$codec/hy_codec.cpp" -x c++ - -o "$SR_VM_FIXTURE" <<'CPP'
#include "hy_codec.hpp"
#include <array>
#include <iostream>
int main() {
    std::array<uint8_t, 0x1d110> bytes{};
    if (!std::cin.read(reinterpret_cast<char*>(bytes.data()), bytes.size())) return 2;
    auto out = urgal::hy::range_encode(bytes.data(), bytes.size());
    std::cout.write(reinterpret_cast<char*>(out.data()), out.size());
}
CPP
python3 -B "$here/test_sr_vm.py" -v
python3 -B "$here/test_type4_trace.py" -v
