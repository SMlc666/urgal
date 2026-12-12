// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include "media_budget.h"
#include "mei_adaptive_tiles.h"

#include <algorithm>
#include <atomic>
#include <cstddef>
#include <cstdint>
#include <thread>
#if defined(__linux__) && !defined(__ANDROID__)
#include <sched.h>
#endif

namespace yzk::media {

inline constexpr std::uint64_t kMeiAuxiliaryScratchBytes = 512ULL * 1024;
inline constexpr std::size_t kMeiAuxiliaryMinimumBlocks = 1024;
inline constexpr std::size_t kMeiAuxiliaryMinimumRows = 8;

inline std::size_t mei_bridge_lane_ceiling() noexcept {
#if defined(__linux__) && !defined(__ANDROID__)
    // Prefer the actual affinity mask (which observes Linux cpusets).
    cpu_set_t mask;
    const std::size_t available = sched_getaffinity(0, sizeof(mask), &mask) == 0
        ? static_cast<std::size_t>(CPU_COUNT(&mask))
        : std::thread::hardware_concurrency();
    // Leave capacity for the engine before assisting native work. This
    // gates the optional helper only; it does not throttle existing decodes.
    return available >= 3 ? std::min<std::size_t>(available - 1, 4) : 1;
#else
    return 1;
#endif
}

struct AdaptiveBridgeState {
    const std::size_t lane_limit = mei_bridge_lane_ceiling();
    std::atomic<std::size_t> active_lanes{0};
    std::atomic<std::uint64_t> parallel_dispatches{0};
    std::atomic<std::uint64_t> serial_dispatches{0};
    std::atomic<std::uint64_t> memory_refusals{0};
    std::atomic<std::uint64_t> helper_starts{0};
    MeiAdaptiveTiles tiles;
};

inline AdaptiveBridgeState &adaptive_bridge_state() {
    // One dormant helper for the loaded codec. No worker owns an independent
    // pool. Godot destroys codec objects (whose workers join before source
    // leases are released) before unloading the GDExtension.
    static AdaptiveBridgeState state;
    return state;
}

class CodecLaneScope final {
    AdaptiveBridgeState &state_ = adaptive_bridge_state();
public:
    CodecLaneScope() noexcept { state_.active_lanes.fetch_add(1, std::memory_order_relaxed); }
    CodecLaneScope(const CodecLaneScope &) = delete;
    ~CodecLaneScope() { state_.active_lanes.fetch_sub(1, std::memory_order_relaxed); }
};

class AuxiliaryLane final {
    AdaptiveBridgeState &state_;
    std::size_t previous_ = 0;
    bool held_ = false;
public:
    explicit AuxiliaryLane(AdaptiveBridgeState &state) : state_(state) {
        previous_ = state_.active_lanes.load(std::memory_order_relaxed);
        while (previous_ && previous_ < state_.lane_limit) {
            if (state_.active_lanes.compare_exchange_weak(previous_, previous_ + 1,
                    std::memory_order_relaxed)) {
                held_ = true;
                break;
            }
        }
    }
    ~AuxiliaryLane() {
        if (held_) state_.active_lanes.fetch_sub(1, std::memory_order_relaxed);
    }
    AuxiliaryLane(const AuxiliaryLane &) = delete;
    explicit operator bool() const { return held_; }
    MeiTileBudget budget() const { return {state_.lane_limit, previous_}; }
};

class AdaptiveBridgeFrame final {
    const std::size_t width_, height_;
    const bool enabled_, local_headroom_;

    AdaptiveBridgeState &state() const { return adaptive_bridge_state(); }

    bool run_if_admitted(std::size_t rows, codec::MeiTileExecutor::Task task, void *state_arg) const {
        if (!local_headroom_ || rows < kMeiAuxiliaryMinimumRows || width_ == 0)
            return false;
        const auto columns = 1 + (width_ - 1) / 16;
        if (columns < kMeiAuxiliaryMinimumBlocks / rows
                + (kMeiAuxiliaryMinimumBlocks % rows != 0))
            return false;

        auto &bridge = state();
        // Hold both admission permits until reconstruction returns and the
        // helper joined this task. Neither permit survives the current frame.
        AuxiliaryLane lane(bridge);
        if (!lane) return false;
        auto memory = process_media_budget().acquire(charge(MediaBytes::scratch, kMeiAuxiliaryScratchBytes));
        if (!memory) {
            bridge.memory_refusals.fetch_add(1, std::memory_order_relaxed);
            return false;
        }
        auto helper = bridge.tiles.acquire(width_, height_, kMeiAuxiliaryMinimumBlocks, lane.budget());
        if (!helper) return false;
        // The pool starts on its first acquired lease and never recreates its
        // thread during movie retirement or codec-instance replacement.
        bridge.helper_starts.store(1, std::memory_order_relaxed);
        const auto executor = helper.executor();
        executor.run(executor.scheduler, rows, task, state_arg);
        bridge.parallel_dispatches.fetch_add(1, std::memory_order_relaxed);
        return true;
    }

public:
    AdaptiveBridgeFrame(std::size_t width, std::size_t height, bool enabled, bool local_headroom)
        : width_(width), height_(height), enabled_(enabled), local_headroom_(local_headroom) {}

    codec::MeiTileExecutor executor() const & {
        if (!enabled_ || state().lane_limit < 2) return {};
        return {[](void *self, std::size_t rows, codec::MeiTileExecutor::Task task, void *arg) noexcept {
            const auto &frame = *static_cast<AdaptiveBridgeFrame *>(self);
            try {
                if (frame.run_if_admitted(rows, task, arg)) return;
            } catch (...) {
                // Allocation/optional helper startup failure is not a video
                // failure, and the task itself is noexcept once dispatched.
            }
            frame.state().serial_dispatches.fetch_add(1, std::memory_order_relaxed);
            task(arg, 0, rows);
        }, const_cast<AdaptiveBridgeFrame *>(this)};
    }
    codec::MeiTileExecutor executor() const && = delete;
};

} // namespace yzk::media
