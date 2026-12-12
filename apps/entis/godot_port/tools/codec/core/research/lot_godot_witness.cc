// SPDX-License-Identifier: GPL-3.0-or-later
// Fixture-only extension. Never linked into yzk_codec or registered by it.
#include "lot_movie.h"
#include "mei_prefetch.h"
#include <openssl/sha.h>

#include <godot_cpp/classes/ref.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>

#include <algorithm>
#include <array>
#include <chrono>
#include <cstring>
#include <memory>
#include <string_view>
#include <thread>

namespace {
namespace codec = yzk::codec;
namespace lot = codec::lot;
using namespace yzk::media;
using namespace std::chrono_literals;
constexpr std::uint64_t kBridgeLimit = 64ULL << 20;
constexpr std::size_t kOpenPeak = lot::LotMovie::kMaxWorkingBytes + lot::LotMovie::kMaxEncodedBytes;

// Only these exact independently authored Win32 SDK controls ever reach
// LotMovie::open. The ordinary engine never adds these as allowable formats.
bool fixture_allowed(const Bytes &input) {
    constexpr std::array<std::string_view, 7> approved{{
        "47bd4db7de0c742a1893eb9be48ae75c55757145116fdb9a9245fc549d77768f",
        "0a5b21160e6d1164d3ad7298e2fd3f8ff7aef97157e9d15026c65b2f2b599d8b",
        "44eb78e8494f3079ce38c77882a21bed21eb8d08ba769c04afbff8b34a0ba706",
        "7d6ee535c9b85aad95b3967ac13e2b3792b4267b8c70b184e3213e781081558b",
        "df548d3112a96287893da344af439c4c8c48a1717bb04abcc34a72d37104dc35",
        "df108f80c0d2aa1e6203391ffe58618449be5948d85cdea9ab8b03e0b757ea00",
        "7f39c37365578cfbb37db8e111367fcfcd02e8ae7f3ffec85a27c95f2945766d",
    }};
    std::array<unsigned char, SHA256_DIGEST_LENGTH> digest{};
    if (!SHA256(input.data(), input.size(), digest.data()))
        return false;
    const char *hex = "0123456789abcdef";
    std::array<char, SHA256_DIGEST_LENGTH * 2> spelled{};
    for (std::size_t i = 0; i < digest.size(); ++i) {
        spelled[i * 2] = hex[digest[i] >> 4];
        spelled[i * 2 + 1] = hex[digest[i] & 15];
    }
    return std::find(approved.begin(), approved.end(),
        std::string_view(spelled.data(), spelled.size())) != approved.end();
}

struct OwnedMovie {
    MediaBudget::Lease retained;
    lot::LotMovie movie;
};
class FrameSource final : public MeiFrameSource {
public:
    explicit FrameSource(std::shared_ptr<const OwnedMovie> owner) : owner_(std::move(owner)) {}
    std::size_t frame_count() const noexcept override { return owner_->movie.metadata().frames.size(); }
    std::size_t frame_bytes() const noexcept override { return owner_->movie.memory_quote().surface_bytes; }
    char picture_type(std::size_t i) const noexcept override {
        return owner_->movie.metadata().frames[i].picture_type;
    }
    DecodedPicture decode(std::size_t i, const Bytes &prev, const Bytes &next,
                          std::uint32_t flags) const override {
        auto result = owner_->movie.decode(i, static_cast<lot::FilterMode>(flags),
            picture_type(i) == 'I' ? codec::ByteView{} : codec::ByteView{prev.data(), prev.size()},
            {next.data(), next.size()});
        if (!result) return {{}, {}, result.status.message()};
        return {std::move(result.value.display), std::move(result.value.reference), {}};
    }
private:
    std::shared_ptr<const OwnedMovie> owner_;
};

godot::Dictionary waiting() {
    godot::Dictionary result;
    result["status"] = 0;
    return result;
}
godot::Dictionary failure(const char *reason) {
    godot::Dictionary result;
    result["status"] = -1;
    result["error"] = godot::String::utf8(reason);
    return result;
}

struct SeekFence {
    std::atomic<bool> cooked{false};
};
} // namespace

namespace godot {
class YzkLotFixtureFrameLease final : public RefCounted {
    GDCLASS(YzkLotFixtureFrameLease, RefCounted)
protected:
    static void _bind_methods() {}
public:
    MediaBudget::Lease lease;
};

class YzkLotFixtureWitness final : public RefCounted {
    GDCLASS(YzkLotFixtureWitness, RefCounted)
protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("submit_open", "bytes"), &YzkLotFixtureWitness::submit_open);
        ClassDB::bind_method(D_METHOD("poll_open", "ticket"), &YzkLotFixtureWitness::poll_open);
        ClassDB::bind_method(D_METHOD("submit_seek", "index", "filter", "hold_cooked"),
            &YzkLotFixtureWitness::submit_seek);
        ClassDB::bind_method(D_METHOD("poll_seek", "ticket"), &YzkLotFixtureWitness::poll_seek);
        ClassDB::bind_method(D_METHOD("seek_cooked", "ticket"), &YzkLotFixtureWitness::seek_cooked);
        ClassDB::bind_method(D_METHOD("cancel_seek"), &YzkLotFixtureWitness::cancel_seek);
        ClassDB::bind_method(D_METHOD("close"), &YzkLotFixtureWitness::close);
        ClassDB::bind_method(D_METHOD("idle"), &YzkLotFixtureWitness::idle);
        ClassDB::bind_method(D_METHOD("budget"), &YzkLotFixtureWitness::budget);
    }
public:
    // A bounded PackedByteArray copy is detached on the main thread. The
    // workers below see only immutable neutral types, never Godot API.
    int64_t submit_open(const PackedByteArray &bytes) try {
        const auto n = bytes.size();
        if (n < 64 || static_cast<std::uint64_t>(n) > lot::LotMovie::kMaxEncodedBytes ||
            !idle() || snapshot_)
            return 0;
        auto reservation = budget_.acquire(charge(MediaBytes::scratch, kOpenPeak));
        if (!reservation) return 0;
        const auto *src = bytes.ptr();
        if (!src) return 0;
        auto input = std::make_shared<const Bytes>(src, src + static_cast<std::size_t>(n));
        return static_cast<int64_t>(opener_.submit(kOpenPeak, [input](const auto &cancel) -> codec::Result<lot::LotMovie> {
            if (cancel.requested() || !fixture_allowed(*input))
                return {{}, {codec::ErrorCode::invalid_input, "Not a pinned SDK LOT fixture."}};
            return lot::LotMovie::open({input->data(), input->size()});
        }, std::move(*reservation)));
    } catch (...) { return 0; }

    Dictionary poll_open(int64_t ticket) try {
        auto reply = waiting();
        if (ticket <= 0) return reply;
        opener_.consume(static_cast<uint64_t>(ticket), [&](auto &event) {
            if (event.failure || !event.value) {
                reply = failure("LOT fixture open worker failed.");
                return;
            }
            if (!*event.value) {
                reply = failure(event.value->status.message());
                return;
            }
            auto &movie = event.value->value;
            const auto &q = movie.memory_quote();
            auto lease = event.lease.transfer(MediaBytes::scratch, {q.source_bytes, 0, 0, q.index_bytes});
            if (!lease) {
                reply = failure("LOT fixture source publication reservation failed.");
                return;
            }
            const auto &m = movie.metadata();
            reply["width"] = static_cast<int64_t>(m.width);
            reply["height"] = static_cast<int64_t>(m.height);
            reply["stored_frames"] = static_cast<int64_t>(m.frames.size());
            reply["duration_ms"] = static_cast<int64_t>(m.duration_ms);
            reply["has_audio"] = m.has_audio();
            reply["declared_samples"] = static_cast<int64_t>(m.declared_samples);
            snapshot_ = std::make_shared<const OwnedMovie>(OwnedMovie{std::move(*lease), std::move(movie)});
            reply["status"] = 1;
        });
        return reply;
    } catch (...) { return failure("LOT fixture open publication failed."); }

    int64_t submit_seek(int64_t index, int64_t filter, bool hold_cooked) try {
        if (!snapshot_ || index < 0 ||
            static_cast<std::uint64_t>(index) >= snapshot_->movie.metadata().frames.size() ||
            (filter != 0 && filter != 1024 && filter != 2048))
            return 0;
        const auto &quote = snapshot_->movie.memory_quote();
        const auto bytes = quote.surface_bytes;
        const auto peak = std::max(quote.lapped_picture_peak_bytes, quote.dct_picture_peak_bytes) + 8 * bytes;
        auto lease = budget_.acquire(charge(MediaBytes::scratch, peak));
        if (!lease) return 0;
        auto source = std::make_shared<const FrameSource>(snapshot_);
        auto fence = hold_cooked ? std::make_shared<SeekFence>() : nullptr;
        auto ticket = seeker_.submit(peak, [source, fence, index, filter, bytes](const auto &cancel) {
            auto batch = decode_mei_seek(*source, static_cast<std::size_t>(index),
                static_cast<uint32_t>(filter), static_cast<std::size_t>(2 * bytes), cancel);
            // Reproducible active cancellation: a genuine, already cooked
            // unpublished frame waits for cancellation, never for Godot.
            if (fence && batch.status == MeiBatch::Status::Ready) {
                fence->cooked.store(true, std::memory_order_release);
                while (!cancel.requested()) std::this_thread::sleep_for(1ms);
            }
            return batch;
        }, std::move(*lease));
        if (ticket == 0) return 0;
        fence_ = std::move(fence);
        fence_ticket_ = ticket;
        return static_cast<int64_t>(ticket);
    } catch (...) { return 0; }

    bool seek_cooked(int64_t ticket) const {
        return ticket > 0 && uint64_t(ticket) == fence_ticket_ && fence_ &&
            fence_->cooked.load(std::memory_order_acquire);
    }

    Dictionary poll_seek(int64_t ticket) try {
        Dictionary reply = waiting();
        if (!snapshot_ || ticket <= 0) return reply;
        seeker_.consume(static_cast<uint64_t>(ticket), [&](auto &event) {
            if (event.failure || !event.value || event.value->status != MeiBatch::Status::Ready ||
                event.value->frames.empty()) {
                reply = failure("LOT fixture seek worker failed.");
                return;
            }
            const auto &batch = *event.value;
            const auto &frame = batch.frames.front();
            PackedByteArray output;
            if (output.resize(static_cast<int64_t>(frame.pixels.size())) != OK || !output.ptrw()) {
                reply = failure("LOT fixture pixel publication failed.");
                return;
            }
            std::memcpy(output.ptrw(), frame.pixels.data(), frame.pixels.size());
            // The test viewer holds this reservation alongside the displayed
            // texture. This models CPU publication, not measured GPU residency.
            auto lease = event.lease.transfer(MediaBytes::scratch,
                charge(MediaBytes::frame, 2 * frame.pixels.size()));
            if (!lease) {
                reply = failure("LOT fixture display reservation failed.");
                return;
            }
            Ref<YzkLotFixtureFrameLease> token;
            token.instantiate();
            token->lease = std::move(*lease);
            reply["rgba"] = output;
            reply["lease"] = token;
            reply["index"] = static_cast<int64_t>(frame.index);
            reply["anchor"] = static_cast<int64_t>(batch.anchor_index);
            reply["ready_count"] = static_cast<int64_t>(batch.frames.size());
            reply["status"] = 1;
        });
        return reply;
    } catch (...) { return failure("LOT fixture frame publication failed."); }

    void cancel_seek() {
        seeker_.cancel();
        fence_.reset();
        fence_ticket_ = 0;
    }
    void close() {
        cancel_seek();
        opener_.cancel();
        snapshot_.reset();
    }
    bool idle() const { return opener_.idle() && seeker_.idle(); }
    Dictionary budget() const {
        auto state = budget_.snapshot();
        Dictionary result;
        result["total"] = static_cast<int64_t>(state.total);
        result["high_water"] = static_cast<int64_t>(state.high_water);
        result["limit"] = static_cast<int64_t>(state.limit);
        result["source"] = static_cast<int64_t>(state.by_kind[static_cast<std::size_t>(MediaBytes::source)]);
        result["frame"] = static_cast<int64_t>(state.by_kind[static_cast<std::size_t>(MediaBytes::frame)]);
        return result;
    }
private:
    MediaBudget budget_{kBridgeLimit};
    std::shared_ptr<const OwnedMovie> snapshot_;
    std::shared_ptr<SeekFence> fence_;
    std::uint64_t fence_ticket_ = 0;
    DecodeWorker<codec::Result<lot::LotMovie>> opener_{kOpenPeak};
    MeiWorker seeker_{kBridgeLimit};
};

void lot_witness_initialize(ModuleInitializationLevel level) {
    if (level == MODULE_INITIALIZATION_LEVEL_SCENE) {
        GDREGISTER_CLASS(YzkLotFixtureFrameLease);
        GDREGISTER_CLASS(YzkLotFixtureWitness);
    }
}
void lot_witness_deinitialize(ModuleInitializationLevel) {}
} // namespace godot

extern "C" GDExtensionBool GDE_EXPORT yzk_lot_fixture_witness_init(
    GDExtensionInterfaceGetProcAddress get_proc_address, GDExtensionClassLibraryPtr library,
    GDExtensionInitialization *initialization) {
    godot::GDExtensionBinding::InitObject init(get_proc_address, library, initialization);
    init.register_initializer(godot::lot_witness_initialize);
    init.register_terminator(godot::lot_witness_deinitialize);
    init.set_minimum_library_initialization_level(godot::MODULE_INITIALIZATION_LEVEL_SCENE);
    return init.init();
}
