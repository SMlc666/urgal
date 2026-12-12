// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include <array>
#include <cstddef>
#include <cstdint>
#include <memory>
#include <mutex>
#include <optional>
#include <utility>

namespace yzk::media {

// Bounded codec-owned bytes and explicit conservative decoder allowances,
// not allocator/RSS telemetry. Admission is process-wide in the extension.
enum class MediaBytes : std::size_t { source, pcm, frame, scratch, count };
using MediaCharges = std::array<std::uint64_t, static_cast<std::size_t>(MediaBytes::count)>;
constexpr MediaCharges charge(MediaBytes kind, std::uint64_t bytes) {
    MediaCharges amounts{};
    amounts[static_cast<std::size_t>(kind)] = bytes;
    return amounts;
}
struct MediaSnapshot {
    std::uint64_t limit = 0, total = 0, high_water = 0, refused = 0;
    MediaCharges by_kind{};
};

class MediaBudget {
    struct State {
        explicit State(std::uint64_t limit) { snapshot.limit = limit; }
        std::mutex lock;
        MediaSnapshot snapshot;
    };
public:
    class Lease {
    public:
        Lease() = default;
        Lease(Lease &&other) noexcept
            : state_(std::move(other.state_)), amounts_(std::exchange(other.amounts_, {})) {}
        Lease &operator=(Lease &&other) noexcept {
            if (this != &other) {
                release();
                state_ = std::move(other.state_);
                amounts_ = std::exchange(other.amounts_, {});
            }
            return *this;
        }
        Lease(const Lease &) = delete;
        Lease &operator=(const Lease &) = delete;
        ~Lease() { release(); }
        explicit operator bool() const { return static_cast<bool>(state_); }

        // Either update all classes atomically or keep the old lease intact.
        bool resize(MediaCharges amounts) {
            if (!state_) return false;
            std::lock_guard<std::mutex> guard(state_->lock);
            auto &s = state_->snapshot;
            const auto without_this = s.total - sum(amounts_);
            auto left = s.limit - without_this;
            for (auto n : amounts) {
                if (n > left) {
                    ++s.refused;
                    return false;
                }
                left -= n;
            }
            s.total = s.limit - left;
            if (s.total > s.high_water) s.high_water = s.total;
            for (std::size_t i = 0; i < amounts.size(); ++i)
                s.by_kind[i] = (s.by_kind[i] - amounts_[i]) + amounts[i];
            amounts_ = amounts;
            return true;
        }

        // Split an already-reserved peak into independently lived owners,
        // atomically reclassifying only the donated part. No release/reacquire
        // window and no temporary double charge while publishing a result.
        std::optional<Lease> transfer(MediaBytes from, MediaCharges to) {
            if (!state_) return std::nullopt;
            std::lock_guard<std::mutex> guard(state_->lock);
            const auto src = static_cast<std::size_t>(from);
            auto left = amounts_[src];
            for (auto n : to) {
                if (n > left) return std::nullopt;
                left -= n;
            }
            auto &s = state_->snapshot;
            s.by_kind[src] -= amounts_[src] - left;
            amounts_[src] = left;
            for (std::size_t i = 0; i < to.size(); ++i)
                s.by_kind[i] += to[i];
            return Lease(state_, to);
        }
    private:
        friend class MediaBudget;
        Lease(std::shared_ptr<State> state, MediaCharges amounts)
            : state_(std::move(state)), amounts_(amounts) {}
        static std::uint64_t sum(const MediaCharges &amounts) {
            std::uint64_t n = 0;
            for (auto value : amounts) n += value; // Admitted amounts never overflow.
            return n;
        }
        void release() noexcept {
            if (state_)
                resize({});
            state_.reset();
        }
        std::shared_ptr<State> state_;
        MediaCharges amounts_{};
    };

    explicit MediaBudget(std::uint64_t limit) : state_(std::make_shared<State>(limit)) {}
    std::optional<Lease> acquire(MediaCharges amounts) const {
        Lease lease(state_, {});
        if (!lease.resize(amounts)) return std::nullopt;
        return lease;
    }
    MediaSnapshot snapshot() const {
        std::lock_guard<std::mutex> guard(state_->lock);
        return state_->snapshot;
    }
private:
    std::shared_ptr<State> state_;
};

inline MediaBudget &process_media_budget() {
    // Preserve the existing 256 MiB local MEI cap and allow overlapping
    // ordinary movies plus still-image/audio admission on typical devices.
    static MediaBudget budget(512ULL * 1024 * 1024);
    return budget;
}

} // namespace yzk::media
