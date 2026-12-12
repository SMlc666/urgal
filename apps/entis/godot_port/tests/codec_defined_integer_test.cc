// SPDX-License-Identifier: GPL-3.0-or-later
// No encoded inputs: compare the full MEI dequantization domain with an
// independent signed-word model, plus fixed XMM pixel witnesses.
#include "../tools/codec/mei_legacy_math.h"

#include <cmath>
#include <iostream>
#include <limits>

int main() {
    for (int coefficient = -128; coefficient < 128; ++coefficient) {
        for (int quantization = 0; quantization < 256; ++quantization) {
            for (int op = -128; op < 128; ++op) {
                const int exponent = static_cast<int>(std::floor(op / 2.0));
                const bool odd = op % 2 != 0;
                const auto multiplier = static_cast<std::uint64_t>((quantization + 1) * (odd ? 3 : 1))
                    << std::max(0, exponent);
                const auto full_word = coefficient * static_cast<std::int64_t>(multiplier % 65536);
                const auto low_word = ((full_word + 32768) % 65536 + 65536) % 65536 - 32768;
                const auto expected = std::floor(std::ldexp(static_cast<double>(low_word),
                    std::min(0, exponent) - (odd ? 1 : 0)));
                if (yzk::mei_legacy::dequantize(static_cast<int8_t>(coefficient),
                    static_cast<uint8_t>(quantization), static_cast<int8_t>(op)) != expected) {
                    std::cerr << "MEI dequantization mismatch: "
                        << coefficient << ' ' << quantization << ' ' << op << '\n';
                    return 1;
                }
            }
        }
    }
    constexpr auto minimum = std::numeric_limits<int64_t>::min();
    constexpr auto maximum = std::numeric_limits<int64_t>::max();
    for (unsigned bits = 0; bits < 128; ++bits) {
        if (yzk::floor_shift(minimum, bits) != (bits >= 63 ? -1 : minimum / (int64_t{1} << bits))
            || yzk::floor_shift(maximum, bits) != (bits >= 63 ? 0 : maximum / (int64_t{1} << bits))
            || yzk::floor_shift(-3, bits) != (bits == 0 ? -3 : bits == 1 ? -2 : -1)) {
            std::cerr << "Signed shift mismatch: " << bits << '\n';
            return 1;
        }
    }
    for (int value = -256; value < 256; ++value) {
        const int wrapped = yzk::wrap_s8(value);
        if ((value - wrapped) % 256 != 0 || wrapped < -128 || wrapped > 127) {
            std::cerr << "Signed octet mismatch: " << value << '\n';
            return 1;
        }
    }
    using namespace yzk::mei_legacy;
    for (int left = 0; left < 256; ++left) {
        for (int right = 0; right < 256; ++right) {
            if (average_pixels(left, right) != std::ceil((left + right) / 2.0)
                || average_chroma(left - 128, right - 128)
                    != std::ceil((left + right - 256) / 2.0)) return 1;
        }
    }
    const std::array<std::size_t, 16> lower_taps{1,2,3,4,5,6,5,6,9,10,11,12,13,14,13,14};
    for (std::size_t x = 0; x < lower_taps.size(); ++x) {
        if (diagonal_lower_neighbor_x(x) != lower_taps[x]) return 1;
    }
    std::array<std::int8_t, 64> uv{};
    uv[0] = -11; uv[1] = 2; uv[8] = -4; uv[9] = 5; uv[63] = -13;
    if (upsample_chroma(uv, 1, 1) != -7 || upsample_chroma(uv, 2, 0) != 2
        || upsample_chroma(uv, 3, 1) != -1 || upsample_chroma(uv, 14, 15) != -13
        || upsample_chroma(uv, 15, 15) != -6) return 1;
    const auto residual = convert_rgb(0, 1, -1);
    if (residual.red != -2 || residual.green != 1 || residual.blue != 1) return 1;
    std::cout << "PASS: 16777216 legacy MEI dequantization combinations, round-up filter, "
        "chroma, motion taps and signed shift/octet checks\n";
}
