// SPDX-License-Identifier: GPL-3.0-or-later
#include "../../media/mei_adaptive_tiles.h"
#include "entis_fixture.h"

#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <iostream>
#include <string_view>
#include <thread>

namespace {

using namespace yzk::codec;
using namespace yzk::codec::test_fixture;
using yzk::media::MeiAdaptiveTiles;
constexpr std::size_t minimum_macroblocks = 384;

// An ordinary valid I frame: documented header, all-zero operation words
// and one complete ERINA run of zero coefficients. Every legal dimension
// exercises entropy, IDCT/sparse, color reconstruction and row reduction.
Bytes zero_intra(std::size_t width, std::size_t height) {
    auto payload = movie_frame(0, {});
    std::size_t bit = 0;
    const auto put = [&](bool value) {
        if (bit % 8 == 0)
            payload.push_back(0);
        payload.back() |= static_cast<std::uint8_t>(value) << (7 - bit % 8);
        ++bit;
    };
    const auto gamma = [&](std::size_t number) {
        std::size_t leading = 1;
        while (leading <= number / 2)
            leading *= 2;
        put(number != 1);
        for (std::size_t place = leading / 2; place; place /= 2) {
            put((number & place) != 0);
            put(place != 1);
        }
    };
    const auto count = ((width + 15) / 16) * ((height + 15) / 16);
    put(false);           // operation table starts with a zero run.
    gamma(count * 2);
    for (int i = 0; i < 8; ++i) put(false); // literal zero coefficient symbol.
    gamma(count * 384);
    return payload;
}

bool parity(MeiAdaptiveTiles &scheduler, std::size_t width, std::size_t height, bool parallel) {
    const auto payload = zero_intra(width, height);
    const MeiFrameRecord record{"ImageFrm", 0, payload.size(), 0x28, 0, 1, 8, 'I'};
    const auto lease = scheduler.acquire(width, height, minimum_macroblocks, {2,1});
    if (static_cast<bool>(lease.executor().run) != parallel)
        return false;
    const auto serial = decode_mei_frame(view(payload), width, height, record, {}, {}, 0x0800);
    const auto adaptive = decode_mei_frame(view(payload), width, height, record, {}, {}, 0x0800, lease.executor());
    if (!serial || !adaptive) {
        std::cerr << serial.status.message() << ' ' << adaptive.status.message() << '\n';
        return false;
    }
    return serial.value.rgba == adaptive.value.rgba
        && serial.value.reference_rgba == adaptive.value.reference_rgba
        && serial.value.coefficients == adaptive.value.coefficients
        && serial.value.minimum_luma == adaptive.value.minimum_luma
        && serial.value.maximum_luma == adaptive.value.maximum_luma
        && serial.value.entropy_decoded && adaptive.value.entropy_decoded;
}

bool contention(MeiAdaptiveTiles &scheduler) {
    const auto lease = scheduler.acquire(800, 600, minimum_macroblocks, {2,1});
    const auto executor = lease.executor();
    if (!executor.run || scheduler.acquire(800, 600, minimum_macroblocks, {99,1}))
        return false;
    std::atomic<unsigned> duplicate_owners{0};
    std::thread competitor([&] {
        for (unsigned attempt = 0; attempt < 16; ++attempt)
            if (scheduler.acquire(800, 600, minimum_macroblocks, {2,1}))
                ++duplicate_owners;
    });
    competitor.join();
    if (duplicate_owners.load() != 0)
        return false;

    struct Visits {
        std::thread::id caller;
        std::array<std::atomic<unsigned>, 11> by_row;
        std::atomic<unsigned> worker_rows{0};
    } visits{std::this_thread::get_id(), {}};
    for (auto &counter : visits.by_row)
        counter.store(0);
    for (unsigned i = 0; i < 64; ++i) {
        executor.run(executor.scheduler, visits.by_row.size(), [](void *state, std::size_t first, std::size_t end) noexcept {
            auto &output = *static_cast<Visits *>(state);
            const bool worker = output.caller != std::this_thread::get_id();
            for (std::size_t row = first; row < end; ++row) {
                ++output.by_row[row];
                if (worker) ++output.worker_rows;
            }
        }, &visits);
    }
    return visits.worker_rows.load() == 6 * 64
        && std::all_of(visits.by_row.begin(), visits.by_row.end(), [](const auto &value) {
            return value.load() == 64;
        });
}

bool benchmark_positive(MeiAdaptiveTiles &scheduler) {
    using Clock = std::chrono::steady_clock;
    for (const auto &[width, height] : std::array<std::pair<std::size_t, std::size_t>, 5>{{
            {16,16}, {160,120}, {320,240}, {384,256}, {801,601},
        }}) {
        const auto coded = zero_intra(width, height);
        const MeiFrameRecord record{"ImageFrm", 0, coded.size(), 0x28, 0, 1, 8, 'I'};
        std::array<std::vector<double>, 3> time;
        std::array<unsigned, 3> parallel{};
        for (unsigned rep = 0; rep < 100; ++rep) {
            const auto expected = decode_mei_frame(view(coded), width, height, record);
            if (!expected)
                return false;
            for (unsigned i = 0; i < 3; ++i) {
                const unsigned mode = (i + rep) % 3;
                const auto tick = Clock::now();
                const auto lease = scheduler.acquire(width, height, mode == 1 ? 1 : minimum_macroblocks,
                    mode ? yzk::media::MeiTileBudget{2,1} : yzk::media::MeiTileBudget{1,1});
                const auto executor = lease.executor();
                const auto observed = decode_mei_frame(view(coded), width, height, record, {}, {}, 0, executor);
                const auto tock = Clock::now();
                if (!observed || observed.value.rgba != expected.value.rgba
                    || observed.value.minimum_luma != expected.value.minimum_luma
                    || observed.value.maximum_luma != expected.value.maximum_luma)
                    return false;
                if (rep >= 12) {
                    time[mode].push_back(std::chrono::duration<double, std::micro>(tock - tick).count());
                    parallel[mode] += executor.run != nullptr;
                }
            }
        }
        std::cout << width << 'x' << height << " p50/p95 us [serial,force,adaptive]";
        for (auto &group : time) {
            std::sort(group.begin(), group.end());
            std::cout << ' ' << group[group.size() / 2] << '/'
                      << group[(group.size() * 95 + 99) / 100 - 1];
        }
        std::cout << " helper frames";
        for (auto count : parallel)
            std::cout << ' ' << count;
        std::cout << '\n';
    }
    return true;
}

} // namespace

int main(int argc, char **argv) {
    MeiAdaptiveTiles scheduler;
    if (scheduler.acquire(800, 600, minimum_macroblocks, {1,1})
        || scheduler.acquire(800, 600, minimum_macroblocks, {8,8})
        || scheduler.acquire(800, 600, minimum_macroblocks, {8,0})
        || scheduler.acquire(0, 600, minimum_macroblocks, {2,1})
        || scheduler.acquire(16384, 1, minimum_macroblocks, {2,1})
        || !parity(scheduler, 16, 16, false)
        || !parity(scheduler, 160, 120, false)
        || !parity(scheduler, 801, 601, true)
        || !contention(scheduler)
        || !parity(scheduler, 800, 600, true))
        return 1;
    if (argc == 2 && std::string_view(argv[1]) == "--bench" && !benchmark_positive(scheduler))
        return 1;
    std::cout << "PASS adaptive tile budget, serial fallback, one auxiliary lane, and exact positive MEI output\n";
}
