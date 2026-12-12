// SPDX-License-Identifier: GPL-3.0-or-later
#include "../tools/codec/mei_idct.h"

#if defined(YZK_CODEC_USE_HIGHWAY) && !defined(YZK_CODEC_PORTABLE_MATH_TEST)
#include "hwy/targets.h"
#endif

#include <array>
#include <chrono>
#include <cstdlib>
#include <iomanip>
#include <iostream>
#include <limits>
#include <string_view>
#include <vector>

namespace {

using yzk::mei_idct::Block;
using Kernel = void (*)(const Block &, Block &);
constexpr size_t bank_size = 1024;

struct alignas(16) UnalignedBlock {
    uint16_t prefix = 0;
    Block block;
};
static_assert(offsetof(UnalignedBlock, block) == sizeof(uint16_t));

[[noreturn]] void fail(std::string_view stage, int case_id) {
    std::cerr << "IDCT mismatch: " << stage << " case " << case_id << '\n';
    std::exit(1);
}

// This routine computes truncation-to-zero division/remainder then explicitly
// corrects the quotient to floor. It is independent of the IDCT's signed-shift helper.
int16_t reference_value(int64_t sum, int64_t denominator) {
    const int64_t floored = sum / denominator - (sum % denominator < 0 ? 1 : 0);
    return static_cast<int16_t>(std::clamp<int64_t>(floored, -32768, 32767));
}

void reference(const Block &spectrum, Block &horizontal, Block &result) {
    for (size_t y = 0; y < 8; ++y) {
        for (size_t x = 0; x < 8; ++x) {
            int64_t sum = 0;
            for (size_t tap = 0; tap < 8; ++tap)
                sum += static_cast<int64_t>(spectrum[y * 8 + tap]) * yzk::mei_idct::matrix[x][tap];
            horizontal[y * 8 + x] = reference_value(sum, 16384);
        }
    }
    for (size_t y = 0; y < 8; ++y) {
        for (size_t x = 0; x < 8; ++x) {
            int64_t sum = 0;
            for (size_t tap = 0; tap < 8; ++tap)
                sum += static_cast<int64_t>(horizontal[tap * 8 + x]) * yzk::mei_idct::matrix[y][tap];
            result[y * 8 + x] = reference_value(sum, 65536);
        }
    }
}

void verify(const Block &spectrum, int case_id, bool dc_only = false) {
    using namespace yzk::mei_idct;
    Block expected, expected_horizontal, scalar, sparse;
    UnalignedBlock intermediate, native;
    reference(spectrum, expected_horizontal, expected);
    scalar_transform(spectrum, scalar);
    if (scalar != expected) fail("scalar", case_id);
    sparse_transform(spectrum, sparse);
    if (sparse != expected) fail("sparse", case_id);
    native_horizontal(spectrum, intermediate.block);
    if (intermediate.block != expected_horizontal) fail("native horizontal", case_id);
    native_transform(spectrum, native.block);
    if (native.block != expected) fail("native two-pass", case_id);
    if (dc_only && !std::all_of(expected.begin(), expected.end(), [&](int16_t value) {
        return value == dc_transform(spectrum[0]);
    })) fail("DC shortcut", case_id);
}

uint32_t next(uint32_t &state) {
    state ^= state << 13;
    state ^= state >> 17;
    state ^= state << 5;
    return state;
}

// This is just a math fixture, not an encoded file or parser test.
void make_block(Block &block, size_t type, uint32_t &state) {
    block.fill(0);
    if (type == 3) { // dense/saturated
        for (auto &value : block)
            value = static_cast<int16_t>(static_cast<int32_t>(next(state) & 65535U) - 32768);
    } else if (type == 2) { // mixed low-frequency with isolated AC
        for (size_t i = 0; i < 16; ++i)
            block[(i % 4) * 8 + i / 4] = static_cast<int16_t>(static_cast<int32_t>(next(state) & 2047U) - 1024);
        block[next(state) % 64] = 1;
    } else { // constant or all-zero block
        block[0] = type == 1 ? static_cast<int16_t>(static_cast<int32_t>(next(state) & 65535U) - 32768) : 0;
    }
}

void run_verify() {
    UnalignedBlock input{};
    auto &block = input.block;
    int id = 0;
    for (int dc = -32768; dc < 32768; ++dc) {
        block[0] = static_cast<int16_t>(dc);
        verify(block, id++, true);
    }
    for (size_t tap = 0; tap < 64; ++tap) {
        for (const int16_t value : std::array<int16_t, 8>{-32768,-16385,-512,-1,1,511,16384,32767}) {
            block.fill(0);
            block[tap] = value;
            verify(block, id++);
        }
    }
    for (const auto &basis : yzk::mei_idct::matrix) {
        for (int sign : {-1, 1}) {
            for (size_t i = 0; i < block.size(); ++i)
                block[i] = basis[i % 8] * sign < 0 ? -32768 : 32767;
            verify(block, id++);
        }
    }
    uint32_t state = 0xe581d635U;
    for (int i = 0; i < 16384; ++i) {
        make_block(block, i % 4, state);
        verify(block, id++, i % 4 < 2);
    }
    std::cout << "Verified " << id << " exact IDCT blocks; native backend="
              << yzk::mei_idct::has_native_backend << '\n';
}

#if defined(__GNUC__) || defined(__clang__)
void observe(const Block &result) {
    __asm__ volatile("" : : "g"(result.data()) : "memory");
}
#else
volatile uint16_t fallback_sink;
void observe(const Block &result) {
    for (int16_t sample : result)
        fallback_sink = static_cast<uint16_t>(sample);
}
#endif

void native_sparse_dispatch(const Block &spectrum, Block &result) {
    if (std::any_of(spectrum.begin() + 1, spectrum.end(), [](int16_t value) { return value != 0; }))
        yzk::mei_idct::native_transform(spectrum, result);
    else
        result.fill(yzk::mei_idct::dc_transform(spectrum[0]));
}

double measure(Kernel kernel, const std::vector<Block> &bank) {
    constexpr size_t iterations = 24;
    Block result;
    for (const auto &block : bank) {
        kernel(block, result);
        observe(result);
    }
    const auto start = std::chrono::steady_clock::now();
    for (size_t i = 0; i < iterations; ++i) {
        for (const auto &block : bank) {
            kernel(block, result);
            observe(result);
        }
    }
    const auto stop = std::chrono::steady_clock::now();
    return std::chrono::duration<double, std::nano>(stop - start).count() / (iterations * bank.size());
}

void run_bench() {
    constexpr size_t repetitions = 9;
    const Kernel backends[]{yzk::mei_idct::scalar_transform, yzk::mei_idct::sparse_transform,
        yzk::mei_idct::native_transform, native_sparse_dispatch};
    uint32_t state = 0x3752e693U;
    for (const size_t profile : {1, 2, 3, 4}) {
        std::array<std::array<double, repetitions>, 4> timings{};
        std::vector<Block> bank(bank_size);
        for (size_t i = 0; i < bank.size(); ++i)
            make_block(bank[i], profile == 4 ? i % 4 : profile, state);
        for (size_t rep = 0; rep < repetitions; ++rep) {
            for (size_t turn = 0; turn < std::size(backends); ++turn) {
                const size_t kind = (rep + turn) % std::size(backends);
                timings[kind][rep] = measure(backends[kind], bank);
            }
        }
        const std::string_view label = profile == 1 ? "DC-only" : profile == 2 ? "low-frequency" : profile == 3 ? "dense" : "mixed";
        std::cout << label << " median ns/block (scalar/sparse/native/native+DC):";
        for (auto &series : timings) {
            std::sort(series.begin(), series.end());
            std::cout << ' ' << std::fixed << std::setprecision(1) << series[repetitions / 2];
        }
        std::cout << '\n';
    }
}

} // namespace

int main(int argc, char **argv) {
    if (argc == 1) {
#if defined(YZK_CODEC_USE_HIGHWAY) && !defined(YZK_CODEC_PORTABLE_MATH_TEST)
        // Never execute a target the current CPU has not advertised.
        // Include the baseline dispatch after the explicit hardware targets.
        for (const auto target : hwy::SupportedAndGeneratedTargets()) {
            std::cout << "Highway target " << hwy::TargetName(target) << '\n';
            hwy::SetSupportedTargetsForTest(target);
            run_verify();
        }
        hwy::SetSupportedTargetsForTest(0);
#endif
        run_verify();
    } else if (argc == 2 && std::string_view(argv[1]) == "--bench") {
        run_bench();
    } else {
        return 2;
    }
}
