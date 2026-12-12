// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <cstdint>
#include <limits>

namespace yzk {

// ERISA 1.07e OutGammaCode emits zero for 1, otherwise the binary
// suffix interleaved with continuation bits. Accumulate the implicit
// leading one directly; each successive prefix is a lower bound on
// the completed positive code. The vendor accepts a positive Win32 int.
template <typename NextBit>
bool read_entis_gamma(NextBit next_bit, std::uint32_t limit, std::uint32_t &out) {
    constexpr auto max_code = static_cast<std::uint32_t>(std::numeric_limits<std::int32_t>::max());
    if (limit > max_code) limit = max_code;
    if (limit == 0) return false;
    std::uint32_t value = 1, continuation = 0;
    if (!next_bit(continuation)) return false;
    while (continuation) {
        std::uint32_t suffix = 0;
        if (!next_bit(suffix) || suffix > limit || value > (limit - suffix) / 2)
            return false;
        value = value * 2 + suffix;
        if (!next_bit(continuation)) return false;
    }
    out = value;
    return true;
}

} // namespace yzk
