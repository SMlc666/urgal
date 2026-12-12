// SPDX-License-Identifier: GPL-3.0-or-later
#include "shading.h"

#include <algorithm>
#include <cfenv>
#include <cstdint>
#include <cstdlib>
#include <initializer_list>
#include <iostream>
#include <limits>
#include <stdexcept>
#include <utility>
#include <vector>

#define CHECK(condition) do { if (!(condition)) { std::cerr << "FAIL " << #condition << ": " << __LINE__ << '\n'; std::abort(); } } while (false)

using yzk::codec::build_shading_levels;
using yzk::codec::ErrorCode;
using Pixels = std::vector<std::uint8_t>;
using Levels = std::vector<Pixels>;

static void check_corners(const Pixels &source, const Pixels &level, int w, int h) {
    for (int y : {0, h - 1})
        for (int x : {0, w - 1}) {
            const auto offset = 4 * (y * w + x);
            CHECK(std::equal(source.begin() + offset, source.begin() + offset + 4, level.begin() + offset));
        }
}

static bool collect(void *state, const std::uint8_t *rgba, std::size_t count) {
    static_cast<Levels *>(state)->emplace_back(rgba, rgba + count);
    return true;
}

static Levels reference(Pixels source, int w, int h) {
    // Deliberately different indexing; per-row/column stencils preserve
    // explicit border pixels. Arithmetic is integer sum then floor /2.
    Levels levels{source};
    for (int i = 1; i <= 64; i++) {
        Pixels row = source;
        Pixels col = source;
        for (int p = 0; p < w*h; p++) {
            if (p % w == 0 || p % w == w-1) continue;
            for (int c = 0; c < 4; c++)
                row[p*4+c] = (source[p*4+c] + (source[(p-1)*4+c] + source[(p+1)*4+c])/2)/2;
        }
        col = row;
        for (int p = w; p < w*(h-1); p++) {
            for (int c = 0; c < 4; c++)
                col[p*4+c] = (row[p*4+c] + (row[(p-w)*4+c] + row[(p+w)*4+c])/2)/2;
        }
        source.swap(col);
        if (i % 16 == 0) levels.push_back(source);
    }
    return levels;
}

int main() {
    const std::vector<std::pair<int,int>> shapes = {{1,1}, {1,2}, {2,1}, {2,2}, {1,33}, {33,1},
        {2,13}, {13,2}, {3,3}, {15,17}, {17,15}, {31,35}, {65,19}, {800,600}, {8192,4}, {4,8192}};
    for (auto [w,h] : shapes) {
        Pixels rgba(static_cast<std::size_t>(w)*h*4);
        for (std::uint32_t i=0; i<rgba.size(); i++)
            rgba[i] = (i^((i*0x9e3779b9U) >> 24)^(i >> 7)) & 255;
        const Pixels original = rgba;
        const auto expected = reference(original,w,h);
        for (int rounding : {FE_TONEAREST, FE_DOWNWARD, FE_UPWARD, FE_TOWARDZERO}) {
            CHECK(std::fesetround(rounding) == 0);
            CHECK(std::feclearexcept(FE_ALL_EXCEPT) == 0);
            CHECK(std::feraiseexcept(FE_INEXACT) == 0);
            Levels actual;
            CHECK(build_shading_levels({rgba.data(), rgba.size()}, w, h, collect, &actual));
            CHECK(std::fegetround() == rounding);
            CHECK(std::fetestexcept(FE_ALL_EXCEPT) == FE_INEXACT);
            CHECK(expected == actual);
            CHECK(rgba == original);
            for (const auto &level : actual)
                check_corners(original, level, w, h);
        }
    }
    CHECK(std::fesetround(FE_TONEAREST) == 0);

    // Identical RGB at every pixel but differing alpha, including a hidden
    // RGB pixel at alpha zero: the filter treats all four channels separately.
    constexpr int aw = 17, ah = 19;
    Pixels alpha(aw * ah * 4);
    for (int p = 0; p < aw * ah; ++p) {
        alpha[p * 4] = 3;
        alpha[p * 4 + 1] = 145;
        alpha[p * 4 + 2] = 253;
        alpha[p * 4 + 3] = p % 2 ? 255 : 0;
    }
    Levels alpha_levels;
    CHECK(build_shading_levels({alpha.data(), alpha.size()}, aw, ah, collect, &alpha_levels));
    CHECK(alpha_levels == reference(alpha, aw, ah));
    CHECK(alpha_levels[1][4 * (aw + 1) + 3] != alpha[4 * (aw + 1) + 3]);
    for (const auto &level : alpha_levels)
        for (int p = 0; p < aw * ah; ++p)
            CHECK(level[p * 4] == 3 && level[p * 4 + 1] == 145 && level[p * 4 + 2] == 253);

    const Pixels one{127,0,200,241};
    const auto reject = [](void *, const std::uint8_t *, std::size_t) { return false; };
    CHECK(build_shading_levels({one.data(), one.size()}, 1,1,reject,nullptr).code == ErrorCode::sink_rejected);
    CHECK(build_shading_levels({one.data(), one.size()}, 0,1,reject,nullptr).code == ErrorCode::invalid_input);
    CHECK(build_shading_levels({one.data(), one.size()}, std::numeric_limits<std::int64_t>::max(),1,reject,nullptr).code == ErrorCode::invalid_input);
    CHECK(build_shading_levels({nullptr, one.size()}, 1,1,reject,nullptr).code == ErrorCode::invalid_input);
    CHECK(build_shading_levels({one.data(), one.size() - 1}, 1,1,reject,nullptr).code == ErrorCode::invalid_input);
    const auto reject_later = [](void *state, const std::uint8_t *, std::size_t) {
        return ++*static_cast<int *>(state) < 3;
    };
    int emitted = 0;
    CHECK(build_shading_levels({alpha.data(), alpha.size()}, aw, ah, reject_later, &emitted).code == ErrorCode::sink_rejected);
    CHECK(emitted == 3);
    const auto throw_sink = [](void *, const std::uint8_t *, std::size_t) -> bool {
        throw std::runtime_error("test sink failure");
    };
    CHECK(build_shading_levels({one.data(), one.size()}, 1,1,throw_sink,nullptr).code == ErrorCode::internal_error);
    std::cout << "Godot-free shading parity: " << shapes.size()
              << " dimensions x 4 rounding modes plus sink/status tests PASS\n";
}
