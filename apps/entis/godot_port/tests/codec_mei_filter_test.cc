// SPDX-License-Identifier: GPL-3.0-or-later
#include "../tools/codec/mei_filter.h"
#include "codec_mei_highway_targets.h"

#include <algorithm>
#include <array>
#include <chrono>
#include <cstdint>
#include <iostream>
#include <string_view>
#include <vector>

namespace {

using Bytes = std::vector<uint8_t>;

void scalar_reference(Bytes &image, size_t image_width, size_t x, size_t y, size_t w, size_t h) {
    if (w < 2 || h < 2)
        return;
    Bytes horizontal(w * h * 4);
    for (size_t row = 0; row < h; ++row) {
        for (size_t col = 0; col < w; ++col) {
            for (size_t channel = 0; channel < 4; ++channel) {
                const size_t src = ((y + row) * image_width + x + col) * 4 + channel;
                const size_t dst = (row * w + col) * 4 + channel;
                horizontal[dst] = image[src];
                if (col != 0 && col + 1 < w) {
                    const unsigned avg = (static_cast<unsigned>(image[src - 4]) + image[src + 4] + 1U) / 2;
                    horizontal[dst] = static_cast<uint8_t>((image[src] + avg + 1U) / 2);
                }
            }
        }
    }
    for (size_t row = 0; row < h; ++row) {
        for (size_t col = 0; col < w; ++col) {
            for (size_t channel = 0; channel < 4; ++channel) {
                const size_t src = (row * w + col) * 4 + channel;
                const size_t dst = ((y + row) * image_width + x + col) * 4 + channel;
                image[dst] = horizontal[src];
                if (row != 0 && row + 1 < h) {
                    const unsigned avg = (static_cast<unsigned>(horizontal[src - w * 4]) + horizontal[src + w * 4] + 1U) / 2;
                    image[dst] = static_cast<uint8_t>((horizontal[src] + avg + 1U) / 2);
                }
            }
        }
    }
}

uint32_t next(uint32_t &state) {
    state ^= state << 13;
    state ^= state >> 17;
    state ^= state << 5;
    return state;
}

Bytes test_image(size_t width, size_t height, uint32_t &state) {
    Bytes image(width * height * 4);
    for (auto &byte : image)
        byte = static_cast<uint8_t>(next(state));
    return image;
}

bool verify() {
    uint32_t state = 0x871478c9U;
    Bytes scratch;
    size_t calls = 0;
    for (size_t w = 1; w <= 33; ++w) {
        for (size_t h = 1; h <= 21; ++h) {
            // Include both rounded tails/unaligned regions and the right/bottom
            // edges of tightly packed images with no allocation padding.
            for (size_t x : {0, 1, 3}) {
                for (size_t y : {0, 1, 3}) {
                    size_t width = w + x, height = h + y;
                    auto input = test_image(width, height, state);
                    auto reference = input;
                    scalar_reference(reference, width, x, y, w, h);
                    yzk::mei_filter::filter_region(input.data() + (y * width + x) * 4, width, w, h, scratch);
                    if (input != reference)
                        return false;
                    ++calls;
                }
            }
        }
    }
    auto input = test_image(113, 65, state);
    auto reference = input;
    for (size_t row = 0; row < 65; row += 16) {
        for (size_t col = 0; col < 113; col += 32) {
            const auto w = std::min<size_t>(32, 113 - col), h = std::min<size_t>(16, 65 - row);
            scalar_reference(reference, 113, col, row, w, h);
            yzk::mei_filter::filter_region(input.data() + (row * 113 + col) * 4, 113, w, h, scratch);
            ++calls;
        }
    }
    if (input != reference)
        return false;
    std::cout << "Verified " << calls << " exact RGBA filter subregions\n";
    return true;
}

void bench() {
    constexpr size_t width = 800, height = 600;
    using Clock = std::chrono::steady_clock;
    uint32_t state = 0x63b78ce1U;
    const auto input = test_image(width, height, state);
    std::array<std::array<double, 9>, 2> times{};
    Bytes work, scratch;
    for (size_t rep = 0; rep < times.front().size(); ++rep) {
        for (size_t turn = 0; turn < times.size(); ++turn) {
            const size_t method = (rep + turn) % times.size();
            work = input;
            const auto started = Clock::now();
            if (method == 0)
                scalar_reference(work, width, 0, 0, width, height);
            else
                yzk::mei_filter::filter_region(work.data(), width, width, height, scratch);
            times[method][rep] = std::chrono::duration<double, std::micro>(Clock::now() - started).count();
        }
    }
    for (auto &series : times)
        std::sort(series.begin(), series.end());
    std::cout << "800x600 median filter us (scalar reference/rolling native): "
              << times[0][4] << '/' << times[1][4] << "; rolling scratch=" << scratch.size()
              << " bytes, full-horizontal scratch=" << width * height * 4 << " bytes\n";
}

} // namespace

int main(int argc, char **argv) {
    if (argc == 1) {
        if (mei_highway_test::each_target(verify))
            return 0;
        std::cerr << "MEI filter differs from two-surface reference\n";
        return 1;
    }
    if (argc == 2 && std::string_view(argv[1]) == "--bench") {
        std::cout << "MEI byte backend: " << yzk::mei_byte_simd::backend_name() << '\n';
        bench();
        return 0;
    }
    return 2;
}
