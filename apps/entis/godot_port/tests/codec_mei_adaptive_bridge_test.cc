// SPDX-License-Identifier: GPL-3.0-or-later
#include "../tools/codec/media/mei_adaptive_bridge.h"

#include <array>
#include <cstdlib>
#include <iostream>
#include <memory>
#include <vector>

using namespace yzk::media;

static void check(bool ok, const char *message) {
    if (!ok) {
        std::cerr << message << '\n';
        std::exit(1);
    }
}

int main() {
    auto &state = adaptive_bridge_state();
    const CodecLaneScope primary;
    const AdaptiveBridgeFrame candidate(800, 600, true, true);
    constexpr std::size_t rows = 38;
    using Rows = std::array<int, rows>;
    const auto run = [](yzk::codec::MeiTileExecutor executor) {
        Rows result{};
        const auto task = [](void *opaque, std::size_t start, std::size_t end) noexcept {
            auto &result = *static_cast<Rows *>(opaque);
            for (std::size_t row = start; row < end; ++row)
                ++result[row];
        };
        if (executor.run)
            executor.run(executor.scheduler, rows, task, &result);
        else
            task(&result, 0, rows);
        for (const auto row : result)
            check(row == 1, "each macroblock row must be covered exactly once");
    };

    const AdaptiveBridgeFrame off(800, 600, false, true);
    check(!off.executor().run, "disabled must use the serial core path");
    if (state.lane_limit < 2) {
        check(!candidate.executor().run, "platform/CPU gate");
        std::cout << "PASS gated serial route (auxiliary lane unsupported)\n";
        return 0;
    }

    const auto capacity = process_media_budget().snapshot().limit;
    auto memory_pressure = process_media_budget().acquire(charge(MediaBytes::scratch,
        capacity - kMeiAuxiliaryScratchBytes + 1));
    check(memory_pressure.has_value(), "own legal process memory pressure");
    run(candidate.executor());
    check(state.parallel_dispatches == 0 && state.memory_refusals == 1 && state.helper_starts == 0,
          "memory pressure must run serial without spawning");
    memory_pressure.reset();

    std::vector<std::unique_ptr<CodecLaneScope>> competitors;
    for (std::size_t i = 1; i < state.lane_limit; ++i)
        competitors.emplace_back(std::make_unique<CodecLaneScope>());
    run(candidate.executor());
    check(state.parallel_dispatches == 0 && state.serial_dispatches == 2,
          "native lane saturation must run serial");
    competitors.clear();

    const AdaptiveBridgeFrame too_small(64, 600, true, true);
    run(too_small.executor());
    const AdaptiveBridgeFrame no_session_headroom(800, 600, true, false);
    run(no_session_headroom.executor());
    check(state.parallel_dispatches == 0 && state.serial_dispatches == 4,
          "tiny frame and session headroom bypass the helper");

    run(candidate.executor());
    run(candidate.executor());
    check(state.parallel_dispatches == 2 && state.helper_starts == 1 && state.active_lanes == 1,
          "eligible frame shares one helper and releases its auxiliary lane");
    check(process_media_budget().snapshot().total == 0, "frame releases helper scratch");
    std::cout << "PASS CPU lanes, small-frame policy and memory preflight/reclaim\n";
}
