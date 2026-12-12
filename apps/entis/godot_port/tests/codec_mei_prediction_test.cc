// SPDX-License-Identifier: GPL-3.0-or-later
#include "../tools/codec/mei_prediction.h"
#include "codec_mei_highway_targets.h"

#include <array>
#include <cstdint>
#include <iostream>
#include <vector>

using yzk::mei_prediction::Reference;

static uint8_t scalar_ref(Reference ref, size_t width, size_t height, size_t x, size_t y, size_t channel) {
    const size_t origin = std::min(ref.y + y, height - 1) * width + ref.x;
    const auto sample = [&](size_t sx, bool lower) {
        const size_t index = origin + sx + (lower ? width : 0);
        return index < width * height ? static_cast<unsigned>(ref.rgba[index * 4 + channel]) : 0U;
    };
    const unsigned top_left = sample(x, false);
    const unsigned top = ref.half_x ? (top_left + sample(x + 1, false) + 1) >> 1 : top_left;
    if (!ref.half_y)
        return static_cast<uint8_t>(top);
    const unsigned bottom_left = sample(x, true);
    const size_t bottom_neighbor = x % 8 >= 6 ? x - 1 : x + 1;
    const unsigned bottom = ref.half_x ?
        (bottom_left + sample(bottom_neighbor, true) + 1) >> 1 : bottom_left;
    return static_cast<uint8_t>((top + bottom + 1) >> 1);
}

static bool verify_legacy_video_math() {
    // Independent integer formulation: multiply modulo 65536, interpret
    // the word as signed, then perform repeated floored halving.
    size_t cases = 0;
    for (int operation = -128; operation < 128; ++operation) {
        const int exp = operation / 2 - (operation % 2 < 0);
        const bool odd = operation % 2 != 0;
        const int halves = exp < 0 ? -exp + odd : odd;
        for (int q = 0; q < 256; ++q) {
            const int factor = exp >= 16 ? 0 :
                ((q + 1) * (odd ? 3 : 1) * (1LL << std::max(exp, 0))) % 65536;
            for (int coefficient = -128; coefficient < 128; ++coefficient) {
                int word = coefficient * factor % 65536;
                if (word < 0)
                    word += 65536;
                if (word >= 32768)
                    word -= 65536;
                for (int half = 0; half < halves && word != 0 && word != -1; ++half)
                    word = word / 2 - (word % 2 < 0);
                if (word != yzk::mei_legacy::dequantize(static_cast<int8_t>(coefficient),
                        static_cast<uint8_t>(q), static_cast<int8_t>(operation)))
                    return false;
                ++cases;
            }
        }
    }
    const auto rgb = yzk::mei_legacy::convert_rgb(0, -1, -1);
    if (rgb.red != -2 || rgb.green != 2 || rgb.blue != -2)
        return false;
    std::array<int8_t, 64> plane{};
    plane[0] = -8; plane[1] = -1;
    plane[8] = 3; plane[9] = 12;
    // Vertical first: column 0 -> -2, column 1 -> 6, then mean -> 2.
    if (yzk::mei_legacy::upsample_chroma(plane, 3, 1) != 2
        || yzk::mei_legacy::upsample_chroma(plane, 1, 1) != -2)
        return false;
    std::cout << "Verified " << cases << " legacy dequantization cases and signed RGB/chroma witnesses\n";
    return true;
}

static int verify_prediction_rows() {
    uint32_t state = 0x45f0f832U;
    const auto rnd = [&]() {
        state ^= state << 13;
        state ^= state >> 17;
        state ^= state << 5;
        return state;
    };
    size_t passed = 0;
    for (size_t w = 1; w <= 33; ++w) {
        for (size_t h = 1; h <= 31; ++h) {
            std::vector<uint8_t> p(w * h * 4), n(w * h * 4);
            for (size_t i = 0; i < p.size(); ++i) {
                p[i] = static_cast<uint8_t>(rnd());
                n[i] = static_cast<uint8_t>(rnd());
            }
            for (unsigned pm = 0; pm < 4; ++pm) {
                for (unsigned nm = 0; nm < 4; ++nm) {
                    const Reference prev{p.data(), rnd() % w, rnd() % h, (pm & 1) != 0, (pm & 2) != 0};
                    const Reference next{n.data(), rnd() % w, rnd() % h, (nm & 1) != 0, (nm & 2) != 0};
                    for (unsigned mode = 0; mode < 4; ++mode) {
                        const size_t y = rnd() % 16, count = 1 + rnd() % std::min<size_t>(w, 16);
                        std::array<uint8_t, 68> buf, portable;
                        buf.fill(0xff);
                        portable.fill(0xff);
                        // +1 intentionally uses an unaligned output address.
                        yzk::mei_prediction::predict_row<true>(buf.data() + 1, count, w, h, y,
                            mode & 1 ? &prev : nullptr, mode & 2 ? &next : nullptr);
                        yzk::mei_prediction::predict_row<false>(portable.data() + 1, count, w, h, y,
                            mode & 1 ? &prev : nullptr, mode & 2 ? &next : nullptr);
                        if (buf != portable)
                            return 3;
                        for (size_t x = 0; x < count; ++x) {
                            for (size_t channel = 0; channel < 4; ++channel) {
                                uint8_t expected = channel == 3 ? 255 : 0;
                                if (mode & 1)
                                    expected = scalar_ref(prev, w, h, x, y, channel);
                                if (mode & 2) {
                                    const auto b = scalar_ref(next, w, h, x, y, channel);
                                    expected = mode == 3 ? static_cast<uint8_t>((static_cast<unsigned>(expected) + b + 1) / 2) : b;
                                }
                                if (buf[1 + x * 4 + channel] != expected) {
                                    std::cerr << "Prediction differs at case " << passed << '\n';
                                    return 1;
                                }
                            }
                        }
                        if (buf[0] != 0xff || buf[1 + count * 4] != 0xff)
                            return 2;
                        ++passed;
                    }
                }
            }
        }
    }
    std::cout << "Verified " << passed << " exact MEI prediction rows\n";
    return 0;
}

static bool verify_edge_taps() {
    const std::array<uint8_t, 16> rgba{10, 10, 10, 10, 30, 30, 30, 30,
        90, 90, 90, 90, 110, 110, 110, 110};
    std::array<uint8_t, 4> out{};
    const Reference right{rgba.data(), 1, 0, true, false};
    yzk::mei_prediction::predict_row<true>(out.data(), 1, 2, 2, 0, &right, nullptr);
    if (out != std::array<uint8_t, 4>{60, 60, 60, 60})
        return false;
    const Reference bottom{rgba.data(), 0, 1, false, true};
    yzk::mei_prediction::predict_row<true>(out.data(), 1, 2, 2, 0, &bottom, nullptr);
    return out == std::array<uint8_t, 4>{45, 45, 45, 45};
}

int main() {
    if (!verify_edge_taps() || !verify_legacy_video_math())
        return 4;
    return mei_highway_test::each_target([] { return verify_prediction_rows() == 0; }) ? 0 : 1;
}
