// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <algorithm>
#include <cstdint>

namespace yzk {

// Entis shifts signed values toward negative infinity, not toward zero.
// Compute the shift in an unsigned type to also define it on C++17 targets.
constexpr int64_t floor_shift(int64_t value, unsigned count) {
    if (count >= 63)
        return value < 0 ? -1 : 0;
    if (value >= 0)
        return static_cast<int64_t>(static_cast<uint64_t>(value) >> count);
    return -1 - static_cast<int64_t>(static_cast<uint64_t>(-1 - value) >> count);
}

constexpr int16_t clamp_s16(int64_t value) {
    return static_cast<int16_t>(std::clamp<int64_t>(value, -32768, 32767));
}

constexpr int8_t wrap_s8(int value) {
    const uint8_t low = static_cast<uint8_t>(value);
    return static_cast<int8_t>(low < 128 ? low : static_cast<int>(low) - 256);
}

} // namespace yzk
