#pragma once

#include <cstddef>
#include <cstdint>
#include <span>

namespace urgal::rgba {

// A fully opaque RGBA8 image can replace its destination without blending.
// Image::detect_alpha may classify near-opaque bytes as opaque; reject every
// alpha other than 255, including malformed or empty input.
inline constexpr size_t max_opacity_scan_bytes = 64 * 1024 * 1024;
inline bool fully_opaque(std::span<const uint8_t> rgba) {
    if (rgba.empty() || rgba.size() > max_opacity_scan_bytes || rgba.size() % 4 != 0)
        return false;
    for (size_t i = 3; i < rgba.size(); i += 4) {
        if (rgba[i] != 255)
            return false;
    }
    return true;
}

// Match the existing RGBA8 Image.get_pixel -> GDScript (double) -> Color
// (float) -> Image.set_pixel (truncation) path, NOT source-over alpha.
// Split the product to prevent arm64 FMA changing boundary pixels.
inline bool partial_alpha(std::span<uint8_t> dst, std::span<const uint8_t> src, int64_t opacity) {
    if (dst.size() != src.size() || dst.size() % 4 != 0 || opacity < 1 || opacity > 254)
        return false;
    const double scale = opacity / 255.0;
    for (size_t i = 0; i < dst.size(); i += 4) {
        const double a = (src[i + 3] / 255.0f) * scale;
        if (a <= 0.001)
            continue;
        for (size_t j = i; j < i + 3; ++j) {
            const double d = dst[j] / 255.0f;
            const double s = src[j] / 255.0f;
            const volatile double offset = (s - d) * a;
            dst[j] = static_cast<uint8_t>(static_cast<float>(d + offset) * 255.0f);
        }
        dst[i + 3] = 255;
    }
    return true;
}

// Q7 RGB8 actor opacity, optionally multiplied by the PNG alpha plane.
// Preserve destination alpha; stage panels only change the RGB channels.
inline bool actor_alpha_q7(std::span<uint8_t> dst, std::span<const uint8_t> src,
                           int64_t opacity, int64_t opaque) {
    if (dst.size() != src.size() || dst.size() % 4 != 0 ||
        opacity < 0 || opacity > 128 || (opaque != 0 && opaque != 1))
        return false;
    for (size_t i = 0; i < dst.size(); i += 4) {
        const unsigned weight = static_cast<unsigned>(opaque ? opacity : (src[i + 3] * opacity) / 255);
        if (weight == 0)
            continue;
        for (size_t rgb = i; rgb < i + 3; ++rgb)
            dst[rgb] = static_cast<uint8_t>((dst[rgb] * (128 - weight) + src[rgb] * weight) >> 7);
    }
    return true;
}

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


// Dense vertical script rain on the fixed Hy RGBA8 canvas. Each clipped
// record is three little-endian u16s: x, first inclusive y, end exclusive y.
// Validate all records before writing any color; order permits overlaps.
inline constexpr size_t rain_frame_bytes = 640 * 480 * 4;
inline constexpr size_t rain_line_bytes = 6;
inline constexpr size_t max_rain_streak_bytes = 64 * rain_line_bytes;
inline bool rain_streaks(std::span<uint8_t> dst, std::span<const uint8_t> lines) {
    if (dst.size() != rain_frame_bytes || lines.empty() || lines.size() > max_rain_streak_bytes
        || lines.size() % rain_line_bytes != 0)
        return false;
    const auto read = [lines](size_t i) { return unsigned(lines[i]) | (unsigned(lines[i + 1]) << 8); };
    for (size_t i = 0; i < lines.size(); i += rain_line_bytes) {
        const auto x = read(i), first = read(i + 2), end = read(i + 4);
        if (x >= 640 || first >= end || end > 480 || end - first > 240)
            return false;
    }
    for (size_t i = 0; i < lines.size(); i += rain_line_bytes) {
        const auto x = read(i), first = read(i + 2), end = read(i + 4);
        for (auto y = first; y < end; ++y) {
            const size_t pos = (y * 640 + x) * 4;
            for (size_t ch = pos; ch < pos + 3; ++ch)
                dst[ch] = static_cast<uint8_t>(dst[ch] >= 223 ? 255 : dst[ch] + 32);
            dst[pos + 3] = 255;
        }
    }
    return true;
}

} // namespace urgal::rgba
