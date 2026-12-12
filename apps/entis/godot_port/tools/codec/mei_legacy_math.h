// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "defined_integer.h"

#include <algorithm>
#include <array>
#include <cstddef>

namespace yzk::mei_legacy {

// The legacy XMM decoder stores dequantization in a signed word: PMULLW
// retains the low 16 bits before PSRAW applies the arithmetic right shift.
// Reproduce that profile on every host without depending on an ISA or
// implementation-defined unsigned-to-signed narrowing.
constexpr std::int16_t dequantize(std::int8_t coefficient, std::uint8_t quantizer,
    std::int8_t operation) {
    const int exponent = static_cast<int>(floor_shift(operation, 1));
    const unsigned odd = static_cast<std::uint8_t>(operation) & 1U;
    const unsigned right_shift = (exponent < 0 ? static_cast<unsigned>(-exponent) : 0U) + odd;
    const std::uint32_t scale = exponent < 0 ? 1U
        : exponent >= 16 ? 0U : (std::uint32_t{1} << exponent);
    const auto multiplier = static_cast<std::uint16_t>(
        (static_cast<std::uint32_t>(quantizer) + 1) * scale * (odd ? 3U : 1U));
    const auto product = static_cast<std::uint16_t>(
        static_cast<std::int32_t>(coefficient) * static_cast<std::int32_t>(multiplier));
    const auto word = product < 32768U ? static_cast<std::int32_t>(product)
        : static_cast<std::int32_t>(product) - 65536;
    return static_cast<std::int16_t>(floor_shift(word, right_shift));
}

// Non-six-block layouts enter the general 486 quantizer setup even on XMM.
// The resulting signed-low-word product is shifted by a fixed three
// (the legacy x8 scale), instead of splitting the scale as for 4:1:1.
constexpr std::int16_t dequantize_general(std::int8_t coefficient, std::uint8_t quantizer,
    std::int8_t operation) {
    const int exponent = static_cast<int>(floor_shift(operation, 1)) + 3;
    const bool odd = (static_cast<std::uint8_t>(operation) & 1U) != 0;
    std::uint32_t weight = static_cast<std::uint32_t>(quantizer) + 1U;
    if (exponent < 0) {
        if (odd) weight += weight >> 1;
        weight >>= static_cast<unsigned>(-exponent) & 31U;
    } else {
        weight <<= static_cast<unsigned>(exponent) & 31U;
        if (odd) {
            const auto signed_weight = weight < 0x80000000U
                ? static_cast<std::int64_t>(weight)
                : static_cast<std::int64_t>(weight) - (std::int64_t{1} << 32);
            weight += static_cast<std::uint32_t>(floor_shift(signed_weight, 1));
        }
    }
    const auto product = static_cast<std::uint16_t>(
        static_cast<std::int32_t>(coefficient) * static_cast<std::uint16_t>(weight));
    const auto word = product < 32768U ? static_cast<std::int32_t>(product)
        : static_cast<std::int32_t>(product) - 65536;
    return static_cast<std::int16_t>(floor_shift(word, 3));
}

// PAVGB rounds up. Chroma uses the same rule in the signed domain.
constexpr int average_pixels(int a, int b) {
    return (a + b + 1) / 2;
}

constexpr int average_chroma(int a, int b) {
    return static_cast<int>(floor_shift(a + b + 1, 1));
}

// x/y are local to the 16x16 macroblock. The 4:1:1 samples occupy an 8x8
// tile. Vertical interpolation precedes the horizontally phased average.
constexpr int upsample_chroma(const std::array<std::int8_t, 64> &plane,
    std::size_t x, std::size_t y) {
    const auto sx = x / 2;
    const auto sy = y / 2;
    const auto next_y = std::min<std::size_t>(7, sy + (y & 1U));
    const auto vertical = [&](std::size_t column) {
        return average_chroma(plane[sy * 8 + column], plane[next_y * 8 + column]);
    };
    const auto current = vertical(sx);
    return (x & 1U) != 0 && sx != 0 ? average_chroma(current, vertical(sx - 1)) : current;
}

// These taps were matched against the legacy diagonal half-sample routine.
// Call only for its lower-right tap, not for horizontal or vertical alone.
constexpr std::size_t diagonal_lower_neighbor_x(std::size_t local_x) {
    return (local_x & 7U) >= 6 ? local_x - 1 : local_x + 1;
}

struct Rgb {
    int red;
    int green;
    int blue;
};

constexpr Rgb convert_rgb(int y, int u, int v) {
    return {
        y + static_cast<int>(floor_shift(v * 3, 1)),
        y - static_cast<int>(floor_shift(u * 3 + v * 6, 3)),
        y + static_cast<int>(floor_shift(u * 7, 2)),
    };
}

} // namespace yzk::mei_legacy
