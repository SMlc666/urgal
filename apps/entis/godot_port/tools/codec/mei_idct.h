// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "defined_integer.h"

#include <array>
#include <cstddef>
#include <cstdint>

namespace yzk::mei_idct {

using Block = std::array<int16_t, 64>;

inline constexpr int16_t matrix[8][8] = {
    {16385,16069,15137,13623,11585,9103,6271,3197},
    {16385,13623,6271,-3196,-11585,-16069,-15137,-9102},
    {16385,9103,-6270,-16069,-11585,3197,15137,13623},
    {16385,3197,-15137,-9102,11585,13623,-6270,-16069},
    {16385,-3196,-15137,9103,11585,-13623,-6270,16069},
    {16385,-9102,-6270,16069,-11585,-3196,15137,-13623},
    {16385,-13623,6271,3197,-11585,16069,-15137,9103},
    {16385,-16069,15137,-13623,11585,-9102,6271,-3196}
};

constexpr bool simd_halves_fit() {
    for (const auto &row : matrix) {
        for (size_t half = 0; half < 2; ++half) {
            int magnitude = 0;
            for (size_t tap = half * 4; tap < half * 4 + 4; ++tap)
                magnitude += row[tap] < 0 ? -row[tap] : row[tap];
            // Strictly less than 2^31 even for four int16_t values at -32768.
            if (magnitude >= 65536)
                return false;
        }
    }
    return true;
}
static_assert(simd_halves_fit());

constexpr bool has_constant_dc_basis() {
    for (const auto &row : matrix)
        if (row[0] != matrix[0][0])
            return false;
    return true;
}
static_assert(has_constant_dc_basis());

// Entis clips after each asymmetric pass: rounding only once after both
// passes or using 15/15 creates a different decoder.
inline void scalar_horizontal(const Block &spectrum, Block &horizontal) {
    for (size_t y = 0; y < 8; ++y) {
        for (size_t x = 0; x < 8; ++x) {
            int64_t sum = 0;
            for (size_t tap = 0; tap < 8; ++tap)
                sum += static_cast<int64_t>(spectrum[y * 8 + tap]) * matrix[x][tap];
            horizontal[y * 8 + x] = clamp_s16(floor_shift(sum, 14));
        }
    }
}

inline void scalar_vertical(const Block &horizontal, Block &samples) {
    for (size_t y = 0; y < 8; ++y) {
        for (size_t x = 0; x < 8; ++x) {
            int64_t sum = 0;
            for (size_t tap = 0; tap < 8; ++tap)
                sum += static_cast<int64_t>(horizontal[tap * 8 + x]) * matrix[y][tap];
            samples[y * 8 + x] = clamp_s16(floor_shift(sum, 16));
        }
    }
}

inline void scalar_transform(const Block &spectrum, Block &samples) {
    Block horizontal;
    scalar_horizontal(spectrum, horizontal);
    scalar_vertical(horizontal, samples);
}

// A nonzero DC may still saturate at the intermediate pass boundary.
inline int16_t dc_transform(int16_t dc) {
    const int16_t horizontal = clamp_s16(floor_shift(static_cast<int64_t>(dc) * matrix[0][0], 14));
    return clamp_s16(floor_shift(static_cast<int64_t>(horizontal) * matrix[0][0], 16));
}

// Skip zero rows and apply row-only DC fill when the rest of that row is zero.
// If row zero alone survives pass 1, every result row is the same in pass 2.
inline void sparse_transform(const Block &spectrum, Block &samples) {
    Block horizontal;
    bool ac_y = false;
    for (size_t y = 0; y < 8; ++y) {
        const int16_t *row = spectrum.data() + y * 8;
        const bool ac_x = std::any_of(row + 1, row + 8, [](int16_t value) { return value != 0; });
        ac_y |= y != 0 && (row[0] != 0 || ac_x);
        if (!ac_x) {
            const auto value = clamp_s16(floor_shift(static_cast<int64_t>(row[0]) * matrix[0][0], 14));
            std::fill_n(horizontal.data() + y * 8, 8, value);
            continue;
        }
        for (size_t x = 0; x < 8; ++x) {
            int64_t sum = 0;
            for (size_t tap = 0; tap < 8; ++tap)
                sum += static_cast<int64_t>(row[tap]) * matrix[x][tap];
            horizontal[y * 8 + x] = clamp_s16(floor_shift(sum, 14));
        }
    }
    if (ac_y) {
        scalar_vertical(horizontal, samples);
    } else {
        for (size_t x = 0; x < 8; ++x)
            samples[x] = clamp_s16(floor_shift(static_cast<int64_t>(horizontal[x]) * matrix[0][0], 16));
        for (size_t y = 1; y < 8; ++y)
            std::copy_n(samples.data(), 8, samples.data() + y * 8);
    }
}

// Keep Highway types and its per-ISA headers out of the public kernel headers.
#if defined(YZK_CODEC_USE_HIGHWAY) && !defined(YZK_CODEC_PORTABLE_MATH_TEST)
void highway_horizontal(const Block &spectrum, Block &horizontal);
void highway_transform(const Block &spectrum, Block &samples);
inline constexpr bool has_native_backend = true;

inline void native_horizontal(const Block &spectrum, Block &horizontal) {
    highway_horizontal(spectrum, horizontal);
}

inline void native_transform(const Block &spectrum, Block &samples) {
    highway_transform(spectrum, samples);
}
#else
inline constexpr bool has_native_backend = false;

inline void native_horizontal(const Block &spectrum, Block &horizontal) {
    scalar_horizontal(spectrum, horizontal);
}

inline void native_transform(const Block &spectrum, Block &samples) {
    sparse_transform(spectrum, samples);
}
#endif

} // namespace yzk::mei_idct
