#pragma once

#include <cstddef>
#include <cstdint>
#include <span>

namespace urgal::rgba {

// In-place output on the caller's private old-frame copy. The caller
// supplies one index per RGBA pixel and a 256-entry Q7 weight table.
// Input/target memory must not refer to overlapping writable storage.
inline bool masked_crossfade_q7(std::span<uint8_t> old_frame,
                               std::span<const uint8_t> incoming_frame,
                               std::span<const uint8_t> mask,
                               std::span<const uint8_t> weights) {
    if (old_frame.size() != incoming_frame.size() || old_frame.size() % 4 != 0 ||
        mask.size() != old_frame.size() / 4 || weights.size() != 256) {
        return false;
    }

    for (const auto weight : weights) {
        if (weight > 128)
            return false;
    }

    for (size_t i = 0; i < mask.size(); ++i) {
        const unsigned weight = weights[mask[i]];
        if (weight == 0)
            continue;
        const size_t j = i * 4;
        if (weight == 128) {
            for (size_t channel = 0; channel < 4; ++channel)
                old_frame[j + channel] = incoming_frame[j + channel];
            continue;
        }

        // Equivalent to old + floor((incoming-old)*weight/128), also
        // for decreasing channels. The nonnegative sum shifts portably.
        const unsigned inverse = 128 - weight;
        for (size_t channel = 0; channel < 4; ++channel) {
            const size_t offset = j + channel;
            old_frame[offset] = static_cast<uint8_t>(
                (old_frame[offset] * inverse + incoming_frame[offset] * weight) >> 7);
        }
    }
    return true;
}

} // namespace urgal::rgba
