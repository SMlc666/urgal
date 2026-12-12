// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <cstddef>
#include <cstdint>

namespace yzk::mei_prediction {
struct Row;
}

namespace yzk::mei_byte_simd {

#if defined(YZK_CODEC_USE_HIGHWAY) && !defined(YZK_CODEC_PORTABLE_MATH_TEST)
// The return value is the number of source/output bytes (filter) or pixels
// (motion) consumed before falling back to the canonical scalar edge/tail.
std::size_t blend_prefix(const std::uint8_t *left, const std::uint8_t *center,
    const std::uint8_t *right, std::uint8_t *output, std::size_t bytes);
std::size_t predict_prefix(std::uint8_t *destination, std::size_t count, std::size_t width,
    const mei_prediction::Row &previous, const mei_prediction::Row &next, bool has_next);
const char *backend_name();
#else
inline constexpr const char *backend_name() { return "portable"; }
#endif

} // namespace yzk::mei_byte_simd
