// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "../core/mei_frame.h"

#include <atomic>
#include <condition_variable>
#include <cstddef>
#include <mutex>
#include <system_error>
#include <thread>
#include <utility>

namespace yzk::media {

// The parent scheduler must reserve one active lane for this frame before
// calling. max_lanes is its whole decode budget; active_lanes includes this
// frame and all other work competing for that budget, not just this codec.
struct MeiTileBudget {
    std::size_t max_lanes;
    std::size_t active_lanes;
};

// Optional worker-side scheduler. Share one instance per decode budget, not
// per movie. Its single auxiliary lane stays dormant unless an opted-in large
// frame has spare capacity, and a competing call never waits for ownership.
// The pool must outlive its leases; stop/join their callers before destroying it.
class MeiAdaptiveTiles {
    std::atomic<bool> leased_{false};
    std::mutex work_;
    std::condition_variable wake_;
    std::thread helper_;
    codec::MeiTileExecutor::Task task_ = nullptr;
    void *state_ = nullptr;
    std::size_t first_ = 0;
    std::size_t end_ = 0;
    bool stopping_ = false;

    void service() noexcept {
        std::unique_lock<std::mutex> lock(work_);
        for (;;) {
            wake_.wait(lock, [this] { return stopping_ || task_ != nullptr; });
            if (stopping_)
                return;
            const auto task = task_;
            const auto state = state_;
            const auto first = first_;
            const auto end = end_;
            lock.unlock();
            task(state, first, end);
            lock.lock();
            task_ = nullptr;
            wake_.notify_one();
        }
    }

    void run(std::size_t rows, codec::MeiTileExecutor::Task task, void *state) noexcept {
        if (rows < 2) {
            task(state, 0, rows);
            return;
        }
        const auto split = rows / 2;
        {
            std::lock_guard<std::mutex> lock(work_);
            task_ = task;
            state_ = state;
            first_ = split;
            end_ = rows;
        }
        wake_.notify_one();
        task(state, 0, split);
        std::unique_lock<std::mutex> lock(work_);
        wake_.wait(lock, [this] { return task_ == nullptr; });
        state_ = nullptr;
    }

public:
    class Lease {
        friend class MeiAdaptiveTiles;
        MeiAdaptiveTiles *owner_ = nullptr;
        explicit Lease(MeiAdaptiveTiles *owner) noexcept : owner_(owner) {}

    public:
        Lease() noexcept = default;
        Lease(const Lease &) = delete;
        Lease &operator=(const Lease &) = delete;
        Lease(Lease &&other) noexcept : owner_(std::exchange(other.owner_, nullptr)) {}
        ~Lease() {
            if (owner_)
                owner_->leased_.store(false, std::memory_order_release);
        }
        explicit operator bool() const noexcept { return owner_ != nullptr; }
        // Do not retain executor() past this lease or use it on multiple
        // concurrent calls. The worker synchronously joins each leased task.
        codec::MeiTileExecutor executor() const && = delete;
        codec::MeiTileExecutor executor() const & noexcept {
            if (!owner_)
                return {};
            return {[](void *self, std::size_t rows, codec::MeiTileExecutor::Task task, void *state) noexcept {
                static_cast<MeiAdaptiveTiles *>(self)->run(rows, task, state);
            }, owner_};
        }
    };

    MeiAdaptiveTiles() = default;
    MeiAdaptiveTiles(const MeiAdaptiveTiles &) = delete;
    MeiAdaptiveTiles &operator=(const MeiAdaptiveTiles &) = delete;
    ~MeiAdaptiveTiles() {
        if (!helper_.joinable())
            return;
        {
            std::lock_guard<std::mutex> lock(work_);
            stopping_ = true;
        }
        wake_.notify_one();
        helper_.join();
    }

    // macroblocks is a calibration threshold supplied by the caller; the
    // scheduler does not infer device CPU capacity or choose a system policy.
    [[nodiscard]] Lease acquire(std::size_t width, std::size_t height,
        std::size_t minimum_macroblocks, MeiTileBudget budget) {
        if (!width || !height || budget.active_lanes == 0 || budget.active_lanes >= budget.max_lanes)
            return {};
        const auto columns = 1 + (width - 1) / 16;
        const auto rows = 1 + (height - 1) / 16;
        // Check the threshold without overflowing on dimensions supplied by
        // callers; ceil(minimum / rows) is safe for any unsigned input.
        if (rows < 2 || columns < minimum_macroblocks / rows + (minimum_macroblocks % rows != 0))
            return {};
        bool idle = false;
        if (!leased_.compare_exchange_strong(idle, true, std::memory_order_acquire))
            return {};
        Lease lease(this);
        if (!helper_.joinable()) {
            try {
                helper_ = std::thread(&MeiAdaptiveTiles::service, this);
            } catch (const std::system_error &) {
                return {};
            }
        }
        return lease;
    }
};

} // namespace yzk::media
