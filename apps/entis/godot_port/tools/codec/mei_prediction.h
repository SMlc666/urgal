// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "mei_byte_hwy.h"
#include "mei_legacy_math.h"

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <cstring>

namespace yzk::mei_prediction {

struct Reference {
    // The caller owns this validated, immutable contiguous RGBA surface
    // until this synchronous operation returns.
    const uint8_t *rgba;
    size_t x;
    size_t y;
    bool half_x;
    bool half_y;
};

struct Row {
    const uint8_t *top;
    const uint8_t *bottom;
    size_t x;
    bool half_x;
    bool half_y;
    const uint8_t *end;
};

inline Row reference_row(Reference ref, size_t image_width, size_t image_height, size_t local_y) {
    const size_t top_y = std::min(ref.y + local_y, image_height - 1);
    const size_t bottom_y = ref.half_y ? top_y + 1 : top_y;
    return {ref.rgba + top_y * image_width * 4,
        ref.rgba + bottom_y * image_width * 4, ref.x, ref.half_x, ref.half_y, ref.rgba + image_width * image_height * 4};
}

inline uint8_t sample(Row row, size_t column, size_t channel) {
    const auto read = [&](const uint8_t *base, size_t local_x) -> uint8_t {
        const size_t at = (row.x + local_x) * 4 + channel;
        return at < static_cast<size_t>(row.end - base) ? base[at] : 0;
    };
    uint8_t top = read(row.top, column);
    if (row.half_x)
        top = mei_legacy::average_pixels(top, read(row.top, column + 1));
    if (!row.half_y)
        return top;
    uint8_t bottom = read(row.bottom, column);
    if (row.half_x)
        bottom = mei_legacy::average_pixels(bottom, read(row.bottom, mei_legacy::diagonal_lower_neighbor_x(column)));
    return mei_legacy::average_pixels(top, bottom);
}

// Emitting one visible RGBA row shares coordinates, status and scalar tails
// across the two engines. In the original, the horizontal tap at a row end
// is the following contiguous pixel. Past the visible allocation, use zero
// rather than depending on bytes from the original allocator. SIMD reads
// interior pixels only; scalar tails implement the bounded edge behavior.
template <bool Vectorize>
inline void predict_row(uint8_t *destination, size_t count, size_t width, size_t height,
    size_t local_y, const Reference *previous, const Reference *next) {
    if (!previous && !next) {
        for (size_t i = 0; i < count; ++i) {
            destination[i * 4] = destination[i * 4 + 1] = destination[i * 4 + 2] = 0;
            destination[i * 4 + 3] = 255;
        }
        return;
    }
    if (!previous) {
        previous = next;
        next = nullptr;
    }
    const Row p = reference_row(*previous, width, height, local_y);
    const Row n = next ? reference_row(*next, width, height, local_y) : p;
    if (!next && !p.half_x && p.top == p.bottom && count <= width - p.x) {
        std::memcpy(destination, p.top + p.x * 4, count * 4);
        return;
    }
    size_t column = 0;
#if defined(YZK_CODEC_USE_HIGHWAY) && !defined(YZK_CODEC_PORTABLE_MATH_TEST)
    if constexpr (Vectorize) {
        if (p.bottom != p.end && n.bottom != n.end)
            column = mei_byte_simd::predict_prefix(destination, count, width, p, n, next != nullptr);
    }
#endif
    for (; column < count; ++column) {
        for (size_t channel = 0; channel < 4; ++channel) {
            const uint8_t a = sample(p, column, channel);
            destination[column * 4 + channel] = next
                ? mei_legacy::average_pixels(a, sample(n, column, channel)) : a;
        }
    }
}

} // namespace yzk::mei_prediction
