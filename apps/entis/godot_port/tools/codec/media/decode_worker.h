// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "media_budget.h"

#include <atomic>
#include <condition_variable>
#include <cstddef>
#include <cstdint>
#include <exception>
#include <functional>
#include <limits>
#include <mutex>
#include <optional>
#include <stdexcept>
#include <thread>
#include <type_traits>
#include <utility>

namespace yzk::media {

// Main-thread controller, one worker. Requests move only neutral (non-Godot)
// values across this boundary. A request reserves a conservative peak from
// submission through completion consumption, including during cancellation.
template <typename T> class DecodeWorker {
    static_assert(std::is_nothrow_move_constructible_v<T>);

public:
    struct Cancel {
        bool requested() const noexcept {
            return latest_.load(std::memory_order_acquire) != generation_;
        }
    private:
        friend DecodeWorker;
        Cancel(const std::atomic<uint64_t> &latest, uint64_t generation)
            : latest_(latest), generation_(generation) {}
        const std::atomic<uint64_t> &latest_;
        uint64_t generation_;
    };

    using Job = std::function<T(const Cancel &)>;
    struct Completion {
        uint64_t generation = 0;
        MediaBudget::Lease lease; // Declared before value: destroy payload first.
        std::optional<T> value;
        std::exception_ptr failure;
    };

    explicit DecodeWorker(std::size_t limit) : limit_(limit), thread_([this] { run(); }) {}
    ~DecodeWorker() {
        {
            std::lock_guard<std::mutex> lock(mutex_);
            closing_ = true;
            latest_.store(closed_generation, std::memory_order_release);
            clear_pending_locked();
            clear_completed_locked();
        }
        wake_.notify_one();
        thread_.join();
    }
    DecodeWorker(const DecodeWorker &) = delete;
    DecodeWorker &operator=(const DecodeWorker &) = delete;

    // A successful submission supersedes earlier work. A full budget or a
    // zero-byte reservation returns 0 without invalidating the current task.
    uint64_t submit(std::size_t peak, Job job, MediaBudget::Lease lease = {}) {
        std::lock_guard<std::mutex> lock(mutex_);
        const std::size_t superseded = (pending_ ? pending_->reserved : 0) + completed_reserved_;
        if (!job || peak == 0 || peak > limit_ - (reserved_ - superseded))
            return 0;
        const uint64_t generation = next_locked();
        clear_pending_locked();
        clear_completed_locked();
        reserved_ += peak;
        high_water_ = high_water_ < reserved_ ? reserved_ : high_water_;
        pending_.emplace(Request{generation, peak, std::move(lease), std::move(job)});
        wake_.notify_one();
        return generation;
    }

    void cancel() {
        std::lock_guard<std::mutex> lock(mutex_);
        next_locked();
        clear_pending_locked();
        clear_completed_locked();
        if (reserved_ == 0) idle_.notify_all();
    }

    // The reservation stays charged during consume(), e.g. while publishing
    // an engine-side copy of the pixels. Never expose the result by reference
    // beyond this callback. A second worker request never executes callbacks.
    template <typename Consumer> bool consume(uint64_t generation, Consumer &&consumer) {
        std::optional<Completion> value;
        std::size_t reserved = 0;
        {
            std::lock_guard<std::mutex> lock(mutex_);
            if (!completed_ || generation != completed_->generation)
                return false;
            value.emplace(std::move(*completed_));
            completed_.reset();
            reserved = std::exchange(completed_reserved_, 0);
        }
        try {
            std::forward<Consumer>(consumer)(*value);
        } catch (...) {
            value.reset();
            release(reserved);
            throw;
        }
        value.reset();
        release(reserved);
        return true;
    }

    // Only a controller preserving an explicitly synchronous operation or
    // performing final teardown may wait; ordinary playback/close never does.
    void wait_idle() {
        std::unique_lock<std::mutex> lock(mutex_);
        idle_.wait(lock, [this] { return reserved_ == 0; });
    }

    bool idle() const {
        std::lock_guard<std::mutex> lock(mutex_);
        return reserved_ == 0;
    }

    std::size_t reserved_bytes() const {
        std::lock_guard<std::mutex> lock(mutex_);
        return reserved_;
    }

    std::size_t high_water_bytes() const {
        std::lock_guard<std::mutex> lock(mutex_);
        return high_water_;
    }

private:
    static constexpr uint64_t closed_generation = std::numeric_limits<uint64_t>::max();
    struct Request {
        uint64_t generation;
        std::size_t reserved;
        MediaBudget::Lease lease;
        Job job;
    };

    uint64_t next_locked() {
        const uint64_t previous = latest_.load(std::memory_order_relaxed);
        if (previous >= closed_generation - 1)
            throw std::overflow_error("media decode generation counter exhausted");
        latest_.store(previous + 1, std::memory_order_release);
        return previous + 1;
    }

    void run() noexcept {
        std::unique_lock<std::mutex> lock(mutex_);
        for (;;) {
            wake_.wait(lock, [this] { return closing_ || pending_.has_value(); });
            if (closing_)
                return;
            Request task = std::move(*pending_);
            pending_.reset();
            lock.unlock();
            const Cancel cancel(latest_, task.generation);
            Completion result;
            result.generation = task.generation;
            result.lease = std::move(task.lease);
            try {
                if (!cancel.requested())
                    result.value.emplace(task.job(cancel));
            } catch (...) {
                result.failure = std::current_exception();
            }
            // Destroy request-owned memory before releasing the reservation.
            task.job = nullptr;
            lock.lock();
            if (closing_ || cancel.requested()) {
                result.value.reset();
                result.lease = {};
                reserved_ -= task.reserved;
                if (reserved_ == 0) idle_.notify_all();
            } else {
                completed_.emplace(std::move(result));
                completed_reserved_ = task.reserved;
            }
        }
    }

    void release(std::size_t bytes) {
        std::lock_guard<std::mutex> lock(mutex_);
        reserved_ -= bytes;
        if (reserved_ == 0) idle_.notify_all();
    }

    void clear_pending_locked() {
        if (pending_) {
            const auto size = pending_->reserved;
            pending_.reset();
            reserved_ -= size;
        }
    }

    void clear_completed_locked() {
        completed_.reset();
        reserved_ -= std::exchange(completed_reserved_, 0);
    }

    const std::size_t limit_;
    mutable std::mutex mutex_;
    std::condition_variable wake_;
    std::condition_variable idle_;
    std::atomic<uint64_t> latest_{0};
    std::optional<Request> pending_;
    std::optional<Completion> completed_;
    std::size_t reserved_ = 0;
    std::size_t completed_reserved_ = 0;
    std::size_t high_water_ = 0;
    bool closing_ = false;
    std::thread thread_;
};

} // namespace yzk::media
