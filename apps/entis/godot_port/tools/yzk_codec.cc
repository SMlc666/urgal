// SPDX-License-Identifier: GPL-3.0-or-later
// In-process native codec shared library for Godot Yosuga no Sora port.
#include <cstddef>
#include <cstdint>
#include <cstdlib>
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstring>
#include <limits>
#include <mutex>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

#include "codec/core/container.h"
#include "codec/core/codec_limits.h"
#include "codec/core/shading.h"
#include "codec/core/erisan.h"
#include "codec/core/mei_audio.h"
#include "codec/core/mei_frame.h"
#include "codec/core/still_audio.h"
#if defined(YZK_CODEC_LOT_NATIVE_PREVIEW)
#include "codec/core/lot_movie.h"
#endif

#include "codec/media/mei_prefetch.h"
#include "codec/media/mei_adaptive_bridge.h"
#include "codec/media/mei_open.h"
#include "codec/media/mei_pcm_pipeline.h"
#include "codec/core/mei_pcm_stream.h"

#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/classes/ref.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/defs.hpp>
#include <godot_cpp/godot.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>

#include <godot_cpp/variant/typed_array.hpp>

#if defined(_WIN32)
#define YZK_EXPORT __declspec(dllexport)
#else
#define YZK_EXPORT __attribute__((visibility("default")))
#endif

extern "C" YZK_EXPORT int yzk_decode_erisan(const uint8_t *, size_t, uint8_t *, size_t);

namespace {

namespace codec = yzk::codec;
namespace media = yzk::media;
using media::MediaBudget;
using media::MediaBytes;
using media::MediaCharges;
using media::charge;
using media::process_media_budget;
constexpr uint64_t kIndexAllowance = 8ULL << 20;
constexpr char kProcessBudgetError[] = "Process media working-set budget is occupied.";

MediaCharges playback_charge(uint64_t pcm, uint64_t frame) {
    return {0, pcm, frame, 0};
}
constexpr int64_t kProcessBudgetBusy = -2;

using codec::kMaxCodecInputBytes;
using codec::kMaxCodecOutputBytes;
using codec::kMaxMeiWorkingSetBytes;
using codec::MeiFrameRecord;

godot::Dictionary codec_failure(const char *message) {
    godot::Dictionary result;
    result["ok"] = false;
    result["error"] = godot::String::utf8(message);
    return result;
}

godot::Dictionary codec_failure(const std::string &message) {
    return codec_failure(message.c_str());
}

uint8_t *allocate_packed_output(godot::PackedByteArray &output, size_t count) {
    if (count > static_cast<size_t>(std::numeric_limits<int64_t>::max())
        || output.resize(static_cast<int64_t>(count)) != godot::OK)
        throw std::runtime_error("Cannot allocate codec output.");
    if (count == 0) return nullptr;
    uint8_t *destination = output.ptrw();
    if (!destination)
        throw std::runtime_error("Cannot access codec output.");
    return destination;
}

godot::PackedByteArray copy_packed_output(const void *source, size_t count) {
    godot::PackedByteArray output;
    uint8_t *destination = allocate_packed_output(output, count);
    if (count != 0) std::memcpy(destination, source, count);
    return output;
}

codec::ByteView bytes(const godot::PackedByteArray &input) {
    return {input.ptr(), static_cast<size_t>(input.size())};
}

uint8_t *allocate_sink(void *state, size_t size) {
    return allocate_packed_output(*static_cast<godot::PackedByteArray *>(state), size);
}

} // namespace

namespace godot {

// Result byte arrays are Copy-on-Write. The same token travels with every
// logical owner (queue, predictor, detached WAV or display) instead of
// reserving for each reference to the same backing allocation.
class YzkMediaReservation final : public RefCounted {
    GDCLASS(YzkMediaReservation, RefCounted)
protected:
    static void _bind_methods() {}
public:
    MediaBudget::Lease lease;
};

static Ref<YzkMediaReservation> publish_charge(MediaBudget::Lease &peak, MediaCharges amounts) {
    auto donated = peak.transfer(MediaBytes::scratch, amounts);
    if (!donated)
        throw std::runtime_error("Media publication exceeded its admitted reservation.");
    Ref<YzkMediaReservation> owner;
    owner.instantiate();
    owner->lease = std::move(*donated);
    return owner;
}

namespace {

struct ShadingShape {
    int64_t width, height;
    uint64_t rgba_bytes;
    uint64_t row_bytes;
};

constexpr uint64_t kShadingLevelCount = 5;

std::optional<ShadingShape> shading_shape(int64_t width, int64_t height) {
    if (width <= 0 || height <= 0 || width > 8192 || height > 8192 || width * height > 33554432)
        return std::nullopt;
    return ShadingShape{width, height, static_cast<uint64_t>(width * height * 4),
        static_cast<uint64_t>(width * 4 * (height <= 2 ? 1 : 3))};
}

Array generate_shading_levels(const PackedByteArray &rgba, const ShadingShape &shape) {
    if (static_cast<uint64_t>(rgba.size()) != shape.rgba_bytes)
        return {};
    const media::CodecLaneScope lane;
    Array staged;
    const auto sink = [](void *state, const uint8_t *data, size_t size) {
        static_cast<Array *>(state)->push_back(copy_packed_output(data, size));
        return true;
    };
    const auto result = codec::build_shading_levels(bytes(rgba), shape.width, shape.height, sink, &staged);
    return result && staged.size() == static_cast<int64_t>(kShadingLevelCount) ? staged : Array{};
}

} // namespace

// One synchronous build and one handoff. The sprite obtains this token before
// readback, keeps it through engine upload, and stores it with its five cached
// textures. The token never owns any Godot array/texture itself.
class YzkShadingReservation final : public RefCounted {
    GDCLASS(YzkShadingReservation, RefCounted)
    MediaBudget::Lease lease_;
    ShadingShape shape_{};
    bool attempted_ = false, built_ = false, finished_ = false;

protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("build_levels", "rgba"), &YzkShadingReservation::build_levels);
        ClassDB::bind_method(D_METHOD("finish_upload"), &YzkShadingReservation::finish_upload);
    }

public:
    void initialize(ShadingShape shape, MediaBudget::Lease lease) {
        shape_ = shape;
        lease_ = std::move(lease);
    }

    Array build_levels(const PackedByteArray &rgba) try {
        if (!lease_ || attempted_)
            return {};
        attempted_ = true;
        auto levels = generate_shading_levels(rgba, shape_);
        built_ = levels.size() == static_cast<int64_t>(kShadingLevelCount);
        return levels;
    } catch (...) {
        return {};
    }

    bool finish_upload() {
        if (!built_ || finished_)
            return false;
        // Keep a logical five-level quota until the explicit owner clears.
        // This is not a measurement of texture-driver or GPU residency.
        finished_ = lease_.resize(charge(MediaBytes::frame, kShadingLevelCount * shape_.rgba_bytes));
        return finished_;
    }
};

struct ReservedMeiSource {
    MediaBudget::Lease lease;
    std::shared_ptr<const codec::ImmutableMeiSource> source;
};

#include "codec/media/mei_scalar_source.inc"
#include "codec/media/mei_scheduled_source.inc"

class YzkCodec final : public RefCounted {
    GDCLASS(YzkCodec, RefCounted)

    // Metadata and the COW snapshot must die before their budget charge.
    struct MeiMovieOwnership {
        std::shared_ptr<MediaBudget::Lease> source_lease;
        MediaBudget::Lease metadata_lease;
    };
    struct MeiMovieIndex : MeiMovieOwnership, codec::MeiIndexMetadata {
        PackedByteArray source;
        std::shared_ptr<const codec::ImmutableMeiSource> prepared_source;
        bool allow_streaming_audio = false;
        bool attempted = false;
        bool valid = false;
        std::string error;
        uint64_t build_count = 0;
        uint64_t reuse_count = 0;
        uint64_t validation_us = 0;
    };

    mutable std::mutex mei_index_mutex_;
    mutable MeiMovieIndex mei_index_;

    // Main-thread COW guard. The worker's neutral source never calls Godot:
    // it receives an immutable pointer, and the worker joins before this
    // snapshot can be released. Rebind only when there are no outstanding jobs.
    std::shared_ptr<MediaBudget::Lease> mei_background_input_lease_;
    MediaBudget::Lease mei_background_index_lease_;
    PackedByteArray mei_background_input_;
    std::shared_ptr<const codec::ImmutableMeiSource> mei_background_owned_;
    // Godot-owned COW input is read-only and retained on the controller thread.
    // Keep both before the worker so its destructor joins before dropping input.
    mutable MediaBudget::Lease mei_open_input_lease_;
    mutable PackedByteArray mei_open_input_;
    std::unique_ptr<yzk::media::MeiOpenWorker> mei_open_worker_;
    std::shared_ptr<const MeiScalarSource> mei_background_source_;
    std::unique_ptr<yzk::media::MeiWorker> mei_worker_;



    void release_idle_mei_open_input() const {
        if (mei_open_input_lease_ && (!mei_open_worker_ || mei_open_worker_->idle())) {
            mei_open_input_ = PackedByteArray();
            mei_open_input_lease_ = {};
        }
    }

    codec::ByteView current_mei_input(const PackedByteArray &input) const {
        if (input.is_empty() && mei_index_.prepared_source)
            return mei_index_.prepared_source->view();
        return bytes(input);
    }

    bool get_or_build_mei_index(const PackedByteArray &input, std::string &error) const {
        if (input.is_empty() && mei_index_.prepared_source) {
            ++mei_index_.reuse_count;
            return true;
        }
        // Holding this snapshot keeps the backing allocation alive. Godot's
        // PackedByteArray copy-on-write makes writes detach from the shared
        // storage, so a live snapshot plus size/pointer identity is a stable
        // immutable-content key without rescanning a large movie on every seek.
        if (mei_index_.attempted && mei_index_.source.size() == input.size()
            && mei_index_.source.ptr() == input.ptr()) {
            ++mei_index_.reuse_count;
            error = mei_index_.error;
            return mei_index_.valid;
        }

        // Publish only valid indexes. A failed inspection or admission
        // neither keeps a new COW snapshot nor changes the existing owner.
        MeiMovieIndex candidate;
        candidate.build_count = mei_index_.build_count + 1;
        candidate.reuse_count = mei_index_.reuse_count;
        candidate.validation_us = mei_index_.validation_us;
        candidate.attempted = true;
        uint64_t parser_allowance = kIndexAllowance;
#if defined(YZK_CODEC_LOT_NATIVE_PREVIEW)
        if (input.size() <= codec::lot::LotMovie::kMaxEncodedBytes)
            parser_allowance = std::max<uint64_t>(parser_allowance, codec::lot::LotMovie::kParserAllowanceBytes);
#endif
        auto peak = process_media_budget().acquire(charge(MediaBytes::scratch,
            static_cast<uint64_t>(input.size()) + parser_allowance));
        if (!peak) {
            error = kProcessBudgetError;
            return false;
        }
        candidate.source = input;
        const auto started = std::chrono::steady_clock::now();
        auto parsed = codec::detail::inspect_mei_for_native_playback(
            {input.ptr(), static_cast<size_t>(input.size())});
        if (parsed.status.code == codec::ErrorCode::allocation_failure
            || parsed.status.code == codec::ErrorCode::internal_error) {
            // As before, transient errors never publish an attempted cache key.
            error = parsed.status.message();
            return false;
        }
        candidate.valid = static_cast<bool>(parsed);
        if (!candidate.valid) {
            error = parsed.status.message();
            return false;
        }
        const auto indexed_bytes = parsed.value.metadata_estimate_bytes;
        auto ownership = peak->transfer(MediaBytes::scratch, charge(MediaBytes::source, input.size()));
        auto metadata = peak->transfer(MediaBytes::scratch, charge(MediaBytes::scratch, indexed_bytes));
        if (!ownership || !metadata) {
            error = kProcessBudgetError;
            return false;
        }
        candidate.source_lease = std::make_shared<MediaBudget::Lease>(std::move(*ownership));
        candidate.metadata_lease = std::move(*metadata);
        static_cast<codec::MeiIndexMetadata &>(candidate) = std::move(parsed.value);
        const auto elapsed = std::chrono::duration_cast<std::chrono::microseconds>(
            std::chrono::steady_clock::now() - started).count();
        candidate.validation_us += static_cast<uint64_t>(std::max<int64_t>(elapsed, 0));
        error = candidate.error;
        MeiMovieIndex retiring = std::move(mei_index_);
        mei_index_ = std::move(candidate);
        return true;
    }

protected:
    static void _bind_methods();

public:
    PackedByteArray remap_rgba8(const PackedByteArray &rgba, const PackedByteArray &red,
        const PackedByteArray &green, const PackedByteArray &blue, const PackedByteArray &alpha,
        bool premultiply) const;
    bool blend_translated_rgba8(const Ref<Image> &target, const Ref<Image> &source,
        const Rect2i &source_rect, const Vector2i &destination, double opacity) const;
    Dictionary decode_erisan(const PackedByteArray &input, int64_t expected_size) const;
    Dictionary encode_native_context(const PackedByteArray &input) const;
    Dictionary decode_native_context(const PackedByteArray &input, int64_t expected_size) const;
    Dictionary decode_eri(const PackedByteArray &input) const;
    Dictionary decode_mio(const PackedByteArray &input) const;
    Dictionary decode_mei(const PackedByteArray &input) const;
    Dictionary get_mei_index_stats() const;
    Dictionary get_process_media_budget() const;
    Dictionary decode_mei_i_frame(const PackedByteArray &input, int64_t frame_index,
        int64_t play_mode_flags = 0) const;
    Dictionary decode_mei_p_frame(const PackedByteArray &input, int64_t frame_index,
        const PackedByteArray &previous_rgba, int64_t play_mode_flags = 0) const;
    Dictionary decode_mei_b_frame(const PackedByteArray &input, int64_t frame_index,
        const PackedByteArray &previous_rgba, const PackedByteArray &next_rgba,
        int64_t play_mode_flags = 0) const;
    int64_t queue_mei_background(const PackedByteArray &input, int64_t index,
        const PackedByteArray &previous, int64_t flags, bool seek, int64_t queue_bytes,
        int64_t retained_bytes, bool adaptive_tiles = false);
    Dictionary get_mei_tile_stats() const;
    Dictionary poll_mei_background(int64_t generation);
    int64_t queue_mei_open(const String &filename, bool include_pcm = false);
    int64_t queue_mei_open_bytes(const PackedByteArray &input);
    int64_t get_mei_pcm_transport_version() const { return 1; }
    Dictionary create_prepared_pcm_reader();
    Dictionary poll_mei_open(int64_t generation);
    void cancel_mei_background(bool wait = false);
    bool mei_background_idle() const;
    Array build_shading_levels(const PackedByteArray &rgba, int64_t width, int64_t height) const;
    Dictionary begin_shading_levels(int64_t width, int64_t height) const;
};

Dictionary YzkCodec::get_process_media_budget() const {
    const auto snapshot = process_media_budget().snapshot();
    Dictionary result;
    result["limit_bytes"] = static_cast<int64_t>(snapshot.limit);
    result["reserved_bytes"] = static_cast<int64_t>(snapshot.total);
    result["high_water_bytes"] = static_cast<int64_t>(snapshot.high_water);
    result["refusals"] = static_cast<int64_t>(snapshot.refused);
    result["source_bytes"] = static_cast<int64_t>(snapshot.by_kind[0]);
    result["pcm_bytes"] = static_cast<int64_t>(snapshot.by_kind[1]);
    result["frame_bytes"] = static_cast<int64_t>(snapshot.by_kind[2]);
    result["scratch_bytes"] = static_cast<int64_t>(snapshot.by_kind[3]);
    return result;
}

void YzkCodec::_bind_methods() {
    ClassDB::bind_method(D_METHOD("remap_rgba8", "rgba", "red", "green", "blue", "alpha", "premultiply"),
        &YzkCodec::remap_rgba8);
    ClassDB::bind_method(D_METHOD("blend_translated_rgba8", "target", "source", "source_rect", "destination", "opacity"),
        &YzkCodec::blend_translated_rgba8);
    ClassDB::bind_method(D_METHOD("get_process_media_budget"), &YzkCodec::get_process_media_budget);
    ClassDB::bind_method(D_METHOD("decode_erisan", "input", "expected_size"), &YzkCodec::decode_erisan);
    ClassDB::bind_method(D_METHOD("encode_native_context", "input"), &YzkCodec::encode_native_context);
    ClassDB::bind_method(D_METHOD("decode_native_context", "input", "expected_size"), &YzkCodec::decode_native_context);
    ClassDB::bind_method(D_METHOD("decode_eri", "input"), &YzkCodec::decode_eri);
    ClassDB::bind_method(D_METHOD("decode_mio", "input"), &YzkCodec::decode_mio);
    ClassDB::bind_method(D_METHOD("decode_mei", "input"), &YzkCodec::decode_mei);
    ClassDB::bind_method(D_METHOD("get_mei_index_stats"), &YzkCodec::get_mei_index_stats);
    ClassDB::bind_method(D_METHOD("decode_mei_i_frame", "input", "frame_index", "play_mode_flags"), &YzkCodec::decode_mei_i_frame, DEFVAL(0));
    ClassDB::bind_method(D_METHOD("decode_mei_p_frame", "input", "frame_index", "previous_rgba", "play_mode_flags"), &YzkCodec::decode_mei_p_frame, DEFVAL(0));
    ClassDB::bind_method(D_METHOD("decode_mei_b_frame", "input", "frame_index", "previous_rgba", "next_rgba", "play_mode_flags"), &YzkCodec::decode_mei_b_frame, DEFVAL(0));
    ClassDB::bind_method(D_METHOD("queue_mei_background", "input", "index", "previous", "flags",
        "seek", "queue_bytes", "retained_bytes", "adaptive_tiles"), &YzkCodec::queue_mei_background, DEFVAL(false));
    ClassDB::bind_method(D_METHOD("get_mei_tile_stats"), &YzkCodec::get_mei_tile_stats);
    ClassDB::bind_method(D_METHOD("poll_mei_background", "generation"), &YzkCodec::poll_mei_background);
    ClassDB::bind_method(D_METHOD("queue_mei_open", "filename", "include_pcm"), &YzkCodec::queue_mei_open, DEFVAL(false));
    ClassDB::bind_method(D_METHOD("queue_mei_open_bytes", "input"), &YzkCodec::queue_mei_open_bytes);
    ClassDB::bind_method(D_METHOD("get_mei_pcm_transport_version"), &YzkCodec::get_mei_pcm_transport_version);
    ClassDB::bind_method(D_METHOD("create_prepared_pcm_reader"), &YzkCodec::create_prepared_pcm_reader);
    ClassDB::bind_method(D_METHOD("poll_mei_open", "generation"), &YzkCodec::poll_mei_open);
    ClassDB::bind_method(D_METHOD("cancel_mei_background", "wait"), &YzkCodec::cancel_mei_background, DEFVAL(false));
    ClassDB::bind_method(D_METHOD("mei_background_idle"), &YzkCodec::mei_background_idle);
    ClassDB::bind_method(D_METHOD("build_shading_levels", "rgba", "width", "height"), &YzkCodec::build_shading_levels);
    ClassDB::bind_method(D_METHOD("begin_shading_levels", "width", "height"), &YzkCodec::begin_shading_levels);
}

bool YzkCodec::blend_translated_rgba8(const Ref<Image> &target, const Ref<Image> &source,
        const Rect2i &source_rect, const Vector2i &destination, double opacity) const {
    if (target.is_null() || source.is_null() || target.ptr() == source.ptr() ||
        target->get_format() != Image::FORMAT_RGBA8 || source->get_format() != Image::FORMAT_RGBA8 ||
        target->has_mipmaps() || source->has_mipmaps() ||
        !std::isfinite(opacity) || opacity <= 0.0 || opacity >= 1.0)
        return false;
    const Vector2i span = source_rect.size;
    const auto fits = [span](const Vector2i &pos, const Vector2i &size) {
        return span.x > 0 && span.y > 0 && int64_t(size.x) * size.y <= (1 << 20) &&
            pos.x >= 0 && pos.y >= 0 && pos.x <= size.x - span.x && pos.y <= size.y - span.y;
    };
    if (!fits(source_rect.position, source->get_size()) || !fits(destination, target->get_size()))
        return false;

    // Use this Godot build's Color.blend, not an independently rounded alpha
    // or a compiler-dependent reimplementation. This is the 4.7 builtin's API hash.
    const StringName blend_name("blend");
    const auto blend = gdextension_interface::variant_get_ptr_builtin_method(
        GDEXTENSION_VARIANT_TYPE_COLOR, blend_name._native_ptr(), 3803690977);
    if (!blend)
        return false;
    const Vector2i from_size = source->get_size(), to_size = target->get_size();
    const PackedByteArray from_bytes = source->get_data();
    PackedByteArray to_bytes = target->get_data();
    if (from_bytes.size() != int64_t(from_size.x) * from_size.y * 4 ||
        to_bytes.size() != int64_t(to_size.x) * to_size.y * 4 || !from_bytes.ptr() || !to_bytes.ptrw())
        return false;
    const auto unpack = [](const uint8_t *p) {
        // Image's RGBA8 conversion divides in double and stores a float.
        return Color(p[0] / 255.0, p[1] / 255.0, p[2] / 255.0, p[3] / 255.0);
    };
    const auto pack = [](float v) { return static_cast<uint8_t>(std::clamp(v * 255.0, 0.0, 255.0)); };
    for (int32_t y = 0; y < span.y; ++y) {
        const auto *from = from_bytes.ptr() + 4 * ((source_rect.position.y + y) * from_size.x + source_rect.position.x);
        auto *to = to_bytes.ptrw() + 4 * ((destination.y + y) * to_size.x + destination.x);
        for (int32_t x = 0; x < span.x; ++x, from += 4, to += 4) {
            Color over = unpack(from);
            over.a = static_cast<float>(static_cast<double>(over.a) * opacity);
            if (over.a <= 0.0f)
                continue; // Legacy readback preserves destination hidden RGB.
            Color below = unpack(to), out;
            const GDExtensionConstTypePtr args[] = {&over};
            blend(&below, args, &out, 1);
            to[0] = pack(out.r);
            to[1] = pack(out.g);
            to[2] = pack(out.b);
            to[3] = pack(out.a);
        }
    }
    target->set_data(to_size.x, to_size.y, false, Image::FORMAT_RGBA8, to_bytes);
    return true;
}

PackedByteArray YzkCodec::remap_rgba8(const PackedByteArray &rgba, const PackedByteArray &red,
        const PackedByteArray &green, const PackedByteArray &blue, const PackedByteArray &alpha,
        bool premultiply) const {
    const auto size = static_cast<std::size_t>(rgba.size());
    if (size == 0 || size % 4 != 0 || size > kMaxCodecOutputBytes
        || red.size() != 256 || green.size() != 256 || blue.size() != 256 || alpha.size() != 256)
        return {};

    PackedByteArray result;
    if (result.resize(rgba.size()) != godot::OK)
        return {};
    auto *output = result.ptrw();
    if (!output)
        return {};

    const auto *source = rgba.ptr();
    const auto *r = red.ptr();
    const auto *g = green.ptr();
    const auto *b = blue.ptr();
    const auto *a = alpha.ptr();
    for (std::size_t i = 0; i < size; i += 4) {
        const unsigned opacity = a[source[i + 3]];
        if (premultiply && opacity != 255) {
            output[i] = (r[source[i]] * opacity + 127) / 255;
            output[i + 1] = (g[source[i + 1]] * opacity + 127) / 255;
            output[i + 2] = (b[source[i + 2]] * opacity + 127) / 255;
        } else {
            output[i] = r[source[i]];
            output[i + 1] = g[source[i + 1]];
            output[i + 2] = b[source[i + 2]];
        }
        output[i + 3] = opacity;
    }
    return result;
}

Dictionary YzkCodec::get_mei_index_stats() const try {
    std::lock_guard<std::mutex> index_lock(mei_index_mutex_);
    Dictionary result;
    result["attempted"] = mei_index_.attempted;
    result["valid"] = mei_index_.valid;
    result["frame_count"] = static_cast<int64_t>(mei_index_.frames.size());
    result["input_size"] = mei_index_.prepared_source
        ? static_cast<int64_t>(mei_index_.prepared_source->view().size) : mei_index_.source.size();
    result["build_count"] = static_cast<int64_t>(mei_index_.build_count);
    result["reuse_count"] = static_cast<int64_t>(mei_index_.reuse_count);
    result["validation_us"] = static_cast<int64_t>(mei_index_.validation_us);
    return result;
} catch (const std::exception &error) {
    return codec_failure(error.what());
} catch (...) {
    return codec_failure("Unknown native codec error.");
}

Array YzkCodec::build_shading_levels(const PackedByteArray &rgba, int64_t width, int64_t height) const try {
    const auto shape = shading_shape(width, height);
    if (!shape || static_cast<uint64_t>(rgba.size()) != shape->rgba_bytes)
        return {};
    // Legacy array callers cannot retain a token. This covers the borrowed
    // RGBA, in-place kernel image, row scratch and five staged outputs only
    // until return; the engine sprite path always uses the owned API.
    auto peak = process_media_budget().acquire(charge(MediaBytes::scratch,
        (kShadingLevelCount + 2) * shape->rgba_bytes + shape->row_bytes));
    if (!peak)
        return {};
    return generate_shading_levels(rgba, *shape);
} catch (...) {
    return {}; // Empty array on failure is the existing public contract.
}

Dictionary YzkCodec::begin_shading_levels(int64_t width, int64_t height) const try {
    const auto shape = shading_shape(width, height);
    if (!shape)
        return codec_failure("Invalid native Shading dimensions.");
    // Baseline RGBA, an in-place work image, five packed levels, and one
    // overlapping CPU staging image for conversion/upload. The project
    // invokes this before acquiring or converting the source Image.
    const uint64_t estimate = (kShadingLevelCount + 3) * shape->rgba_bytes + shape->row_bytes;
    if (estimate > process_media_budget().snapshot().limit)
        return codec_failure("Native Shading exceeds the process media working-set limit.");
    auto lease = process_media_budget().acquire(charge(MediaBytes::scratch, estimate));
    if (!lease) {
        auto pending = codec_failure(kProcessBudgetError);
        pending["busy"] = true;
        return pending;
    }
    Ref<YzkShadingReservation> owner;
    owner.instantiate();
    owner->initialize(*shape, std::move(*lease));
    Dictionary result;
    result["ok"] = true;
    result["reservation"] = owner;
    return result;
} catch (...) {
    return codec_failure("Could not prepare native Shading.");
}

Dictionary YzkCodec::encode_native_context(const PackedByteArray &input) const try {
    const auto encoded = codec::encode_native_context(bytes(input));
    if (!encoded) return codec_failure(encoded.status.message());
    const PackedByteArray output = copy_packed_output(encoded.value.data(), encoded.value.size());
    Dictionary result;
    result["ok"] = true;
    result["data"] = output;
    return result;
} catch (...) {
    return codec_failure("Native context ERISA-N encoding failed or input exceeds its bound.");
}

Dictionary YzkCodec::decode_native_context(const PackedByteArray &input, int64_t expected_size) const try {
    constexpr auto mode = codec::ErisanMode::native_context;
    const auto count = expected_size > 0 && static_cast<uint64_t>(expected_size) <= SIZE_MAX
        ? static_cast<size_t>(expected_size) : 0;
    const auto checked = codec::validate_erisan_buffers(bytes(input), count, mode);
    if (!checked) return codec_failure(checked.message());
    PackedByteArray output;
    const auto status = codec::decode_erisan_into(bytes(input),
        {allocate_packed_output(output, count), count}, mode);
    if (!status) return codec_failure(status.message());
    Dictionary result;
    result["ok"] = true;
    result["data"] = output;
    return result;
} catch (...) {
    return codec_failure("Native context ERISA-N decoding failed.");
}

Dictionary YzkCodec::decode_erisan(const PackedByteArray &input, int64_t expected_size) const try {
    constexpr auto mode = codec::ErisanMode::noa_archive;
    const auto count = expected_size > 0 && static_cast<uint64_t>(expected_size) <= SIZE_MAX
        ? static_cast<size_t>(expected_size) : 0;
    const auto checked = codec::validate_erisan_buffers(bytes(input), count, mode);
    if (!checked) {
        Dictionary result = codec_failure(checked.message());
        result["code"] = -1;
        return result;
    }
    PackedByteArray output;
    uint8_t *destination = allocate_packed_output(output, count);
    const int code = yzk_decode_erisan(input.ptr(), static_cast<size_t>(input.size()), destination, count);
    if (code != 0) {
        Dictionary result = codec_failure(code == -4
            ? "ERISAN stream ended before its declared output size."
            : "ERISAN decoding failed; inspect the returned error code.");
        result["code"] = code;
        return result;
    }
    Dictionary result;
    result["ok"] = true;
    result["data"] = output;
    return result;
} catch (const std::exception &error) {
    return codec_failure(error.what());
} catch (...) {
    return codec_failure("Unknown native codec error.");
}

Dictionary YzkCodec::decode_eri(const PackedByteArray &input) const try {
    const media::CodecLaneScope lane;
    auto peak = process_media_budget().acquire(charge(MediaBytes::scratch, kIndexAllowance));
    if (!peak) return codec_failure(kProcessBudgetError);
    const auto view = bytes(input);
    const auto inspected = codec::detail::inspect_eri_read_plan(view);
    if (!inspected) return codec_failure(inspected.status.message());
    const auto &plan = inspected.value;
    const auto rgba = static_cast<uint64_t>(plan.shape.width) * plan.shape.height * 4;
    // The same validated plan chooses the decoder and the lease. The DCT
    // quote already includes the single packed output, so classify it as
    // frame bytes without charging it again. Preserve the lossless vendor
    // input/section, composition, padded-block and scratch allowances.
    const auto scratch = plan.dct_frame_size != 0
        ? plan.dct_working_set_bytes - rgba
        : 3 * static_cast<uint64_t>(view.size) + 2 * rgba
            + plan.lossless_padded_bytes + plan.lossless_scratch_bytes;
    if (!peak->resize({0, 0, rgba, kIndexAllowance + scratch}))
        return codec_failure(kProcessBudgetError);
    PackedByteArray pixels;
    const auto decoded = codec::detail::decode_eri_preflighted(view, plan, {allocate_sink, &pixels});
    if (!decoded) return codec_failure(decoded.status.message());
    Dictionary result;
    result["ok"] = true;
    result["width"] = static_cast<int64_t>(decoded.value.width);
    result["height"] = static_cast<int64_t>(decoded.value.height);
    result["data"] = pixels;
    return result;
} catch (const std::exception &error) {
    return codec_failure(error.what());
} catch (...) {
    return codec_failure("Unknown native ERI decoder error.");
}

Dictionary YzkCodec::decode_mio(const PackedByteArray &input) const try {
    const media::CodecLaneScope lane;
    auto peak = process_media_budget().acquire(charge(MediaBytes::scratch, kIndexAllowance));
    if (!peak) return codec_failure(kProcessBudgetError);
    const auto shape = codec::inspect_mio(bytes(input));
    if (!shape) return codec_failure(shape.status.message());
    const auto &mio = shape.value;
    const auto scratch = kIndexAllowance + 2 * static_cast<uint64_t>(input.size())
        + mio.compressed_chunk_bytes + 2 * mio.max_compressed_chunk_bytes
        + 3 * mio.decoded_audio_bytes + 9 * mio.max_decoded_chunk_bytes;
    if (!peak->resize({0, mio.declared_audio_bytes, 0, scratch}))
        return codec_failure(kProcessBudgetError);
    PackedByteArray samples;
    const auto decoded = codec::decode_mio_into(bytes(input), {allocate_sink, &samples});
    if (!decoded) return codec_failure(decoded.status.message());
    Dictionary result;
    result["ok"] = true;
    result["channels"] = static_cast<int64_t>(decoded.value.channels);
    result["sample_rate"] = static_cast<int64_t>(decoded.value.sample_rate);
    result["bits_per_sample"] = static_cast<int64_t>(decoded.value.bits_per_sample);
    result["pcm_encoding"] = decoded.value.bits_per_sample == 8 ? "pcm_u8" : "pcm_s16le";
    result["data"] = samples;
    return result;
} catch (const std::exception &error) {
    return codec_failure(error.what());
} catch (...) {
    return codec_failure("Unknown native MIO decoder error.");
}

static Dictionary pack_mei_open(const codec::MeiIndexMetadata &index, const PackedByteArray &samples,
    const codec::Result<codec::DecodedMeiFrame> &decoded_first) {
    const size_t width = index.width, height = index.height;
    const std::vector<MeiFrameRecord> &frame_records = index.frames;
    const uint32_t declared_frames = index.declared_frames;
    const uint32_t duration_ms = index.duration_ms;
    const uint32_t declared_samples = index.declared_samples;
    const uint32_t channels = index.channels;
    const uint32_t sample_rate = index.sample_rate;
    const uint32_t bits_per_sample = index.bits_per_sample;
    if (decoded_first.status.code == codec::ErrorCode::allocation_failure
        || decoded_first.status.code == codec::ErrorCode::internal_error)
        return codec_failure(decoded_first.status.message());
    const auto &first = decoded_first.value;
    const bool first_frame_entropy_decoded = first.entropy_decoded;
    const bool first_frame_decoded = static_cast<bool>(decoded_first);
    Dictionary result;
    result["ok"] = true;
    result["width"] = static_cast<int64_t>(width);
    result["height"] = static_cast<int64_t>(height);
    result["frame_count"] = static_cast<int64_t>(declared_frames);
    result["frame_record_count"] = static_cast<int64_t>(frame_records.size());
#if defined(YZK_CODEC_LOT_NATIVE_PREVIEW)
    const bool lot = index.profile == codec::MeiVideoProfile::lapped_intra;
    result["video_profile"] = lot ? "lot" : "dct";
    result["supports_streaming_pcm"] = !index.has_audio() || ((bits_per_sample == 16 || (!lot && bits_per_sample == 8)) && channels >= 1 && channels <= 2);
#endif
    Array frame_info;
    if (frame_info.resize(static_cast<int64_t>(frame_records.size())) != OK)
        return codec_failure("Cannot allocate MEI frame metadata.");
    for (size_t index = 0; index < frame_records.size(); ++index) {
        const MeiFrameRecord &frame = frame_records[index];
        Dictionary item;
        item["index"] = static_cast<int64_t>(index);
        item["record_type"] = frame.record_type.c_str();
        item["picture_type"] = String::utf8(&frame.picture_type, 1);
        item["payload_size"] = static_cast<int64_t>(frame.payload_size);
        item["eri_version"] = frame.eri_version;
        item["operation_flags"] = frame.operation_flags;
        item["encode_type"] = frame.encode_type;
        item["bit_count"] = frame.bit_count;
        frame_info[static_cast<int64_t>(index)] = item;
    }
    result["video_frame_info"] = frame_info;
    result["duration_ms"] = static_cast<int64_t>(duration_ms);
    result["video_has_alpha"] = index.video_has_alpha;
    result["sample_count_per_channel"] = static_cast<int64_t>(declared_samples);
    result["channels"] = static_cast<int64_t>(channels);
    result["sample_rate"] = static_cast<int64_t>(sample_rate);
    result["bits_per_sample"] = static_cast<int64_t>(bits_per_sample);
    result["has_audio"] = index.has_audio();
    result["pcm_encoding"] = !index.has_audio() ? "" : (bits_per_sample == 8 ? "pcm_u8" : "pcm_s16le");
    result["audio_data"] = samples;
    result["first_frame_entropy_decoded"] = first_frame_entropy_decoded;
    result["first_frame_decoded"] = first_frame_decoded;
    result["first_frame_coefficient_count"] = static_cast<int64_t>(first.coefficients.size());
    result["first_frame_min_luma"] = first.minimum_luma;
    result["first_frame_max_luma"] = first.maximum_luma;
    if (first_frame_entropy_decoded) {
        const PackedByteArray coefficient_bytes = copy_packed_output(first.coefficients.data(), first.coefficients.size());
        result["first_frame_coefficients"] = coefficient_bytes;
    }
    if (first_frame_decoded) {
        const PackedByteArray rgba = copy_packed_output(first.rgba.data(), first.rgba.size());
        result["first_frame_rgba"] = rgba;
        PackedByteArray reference_rgba;
        if (first.reference_rgba.empty()) {
            reference_rgba = rgba;
        } else {
            reference_rgba = copy_packed_output(first.reference_rgba.data(), first.reference_rgba.size());
        }
        result["first_frame_reference_rgba"] = reference_rgba;
    }
    result["video_frames_decoded"] = false;
    result["video_error"] = first_frame_decoded
        ? "First I-frame reconstructed; remaining I/P/B frames are pending."
        : String::utf8(decoded_first.status.message());
    return result;
}

Dictionary YzkCodec::decode_mei(const PackedByteArray &input) const {
    try {
        const media::CodecLaneScope lane;
        std::lock_guard<std::mutex> index_lock(mei_index_mutex_);
        if (input.size() < 64 || static_cast<size_t>(input.size()) > kMaxCodecInputBytes)
            return codec_failure("MEI input size is outside the supported bounds.");
        std::string validation_error;
        if (!get_or_build_mei_index(input, validation_error))
            return codec_failure(validation_error);
        const MeiMovieIndex &index = mei_index_;
        const auto &frame_records = index.frames;
        const size_t width = index.width, height = index.height;
        auto estimated = codec::estimate_mei_open_working_set(input.size(), index);
#if defined(YZK_CODEC_LOT_NATIVE_PREVIEW)
        if (index.profile == codec::MeiVideoProfile::lapped_intra) {
            if (index.has_audio())
                return codec_failure("Audible guarded LOT requires prepared native PCM streaming.");
            const auto quote = codec::lot::detail::quote_for_owned_index(input.size(), input.size(), index);
            estimated = std::max(estimated, quote.lapped_picture_peak_bytes
                + 2 * index.audio_estimate.declared_audio_bytes);
        }
#endif
        if (estimated > kMaxMeiWorkingSetBytes)
            return codec_failure("MEI estimated live working set would exceed the 256 MiB session budget.");
        auto peak = process_media_budget().acquire(charge(MediaBytes::scratch,
            estimated - input.size() - index.metadata_estimate_bytes));
        if (!peak) return codec_failure(kProcessBudgetError);
        PackedByteArray samples;
        const auto audio_status = codec::detail::decode_mei_audio_preflighted(
            bytes(input), index, {allocate_sink, &samples});
        if (!audio_status) return codec_failure(audio_status.message());
        const MeiFrameRecord &first_frame = frame_records.front();
        const auto decoded_first = codec::decode_mei_first_frame(
            {input.ptr() + first_frame.offset, first_frame.payload_size}, width, height, first_frame);
        auto result = pack_mei_open(index, samples, decoded_first);
        if (static_cast<bool>(result["ok"])) {
            const auto &frame = decoded_first.value;
            result["media_reservation"] = publish_charge(*peak, playback_charge(0,
                frame.rgba.size() + frame.reference_rgba.size() + frame.coefficients.size()));
            result["pcm_reservation"] = publish_charge(*peak, playback_charge(
                2 * static_cast<uint64_t>(samples.size()), 0));
        }
        return result;
    } catch (const std::exception &error) {
        return codec_failure(error.what());
    } catch (...) {
        return codec_failure("Unknown native MEI decoder error.");
    }
}

static Dictionary pack_mei_frame(const codec::Result<codec::DecodedMeiFrame> &decoded,
    int64_t frame_index, size_t width, size_t height, MediaBudget::Lease &peak) {
    if (!decoded) return codec_failure(decoded.status.message());
    const auto &frame = decoded.value;
    const PackedByteArray pixels = copy_packed_output(frame.rgba.data(), frame.rgba.size());
    const PackedByteArray reference_pixels = frame.reference_rgba.empty() ? pixels
        : copy_packed_output(frame.reference_rgba.data(), frame.reference_rgba.size());
    Dictionary result;
    result["ok"] = true;
    result["frame_index"] = frame_index;
    result["width"] = static_cast<int64_t>(width);
    result["height"] = static_cast<int64_t>(height);
    result["rgba"] = pixels;
    result["reference_rgba"] = reference_pixels;
    result["coefficient_count"] = static_cast<int64_t>(frame.coefficients.size());
    result["min_luma"] = frame.minimum_luma;
    result["max_luma"] = frame.maximum_luma;
    result["media_reservation"] = publish_charge(peak,
        playback_charge(0, frame.rgba.size() + frame.reference_rgba.size()));
    return result;
}

Dictionary YzkCodec::decode_mei_i_frame(const PackedByteArray &input, int64_t frame_index,
    int64_t play_mode_flags) const try {
    const media::CodecLaneScope lane;
    std::lock_guard<std::mutex> index_lock(mei_index_mutex_);
    const auto view = current_mei_input(input);
    if (view.size < 64 || view.size > kMaxCodecInputBytes)
        return codec_failure("MEI input size is outside the supported bounds.");
    std::string validation_error;
    if (!get_or_build_mei_index(input, validation_error))
        return codec_failure(validation_error);
    const MeiMovieIndex &index = mei_index_;
    const size_t width = index.width, height = index.height;
    const std::vector<MeiFrameRecord> &frame_records = index.frames;
    const auto estimated = codec::estimate_mei_frame_working_set(view.size, index, 0, 0);
    if (estimated > kMaxMeiWorkingSetBytes)
        return codec_failure("MEI frame estimated live working set would exceed the 256 MiB session budget.");
    if (frame_index < 0 || static_cast<uint64_t>(frame_index) >= frame_records.size())
        return codec_failure("MEI frame index is outside the stream.");
    const MeiFrameRecord &frame = frame_records[static_cast<size_t>(frame_index)];
    if (frame.picture_type != 'I' || frame.record_type != "ImageFrm")
        return codec_failure("Selected MEI frame is differential and needs reference frames.");
    auto peak = process_media_budget().acquire(charge(MediaBytes::scratch,
        estimated - view.size - index.metadata_estimate_bytes));
    if (!peak) return codec_failure(kProcessBudgetError);
    return pack_mei_frame(codec::decode_mei_frame(
        {view.data + frame.offset, frame.payload_size}, width, height, frame,
        {}, {}, static_cast<uint32_t>(play_mode_flags)), frame_index, width, height, *peak);
} catch (const std::exception &error) {
    return codec_failure(error.what());
} catch (...) {
    return codec_failure("Unknown native codec error.");
}

Dictionary YzkCodec::decode_mei_p_frame(const PackedByteArray &input, int64_t frame_index,
    const PackedByteArray &previous_rgba, int64_t play_mode_flags) const try {
    const media::CodecLaneScope lane;
    std::lock_guard<std::mutex> index_lock(mei_index_mutex_);
    const auto view = current_mei_input(input);
    if (view.size < 64 || view.size > kMaxCodecInputBytes)
        return codec_failure("MEI input size is outside the supported bounds.");
    std::string validation_error;
    if (!get_or_build_mei_index(input, validation_error))
        return codec_failure(validation_error);
    const MeiMovieIndex &index = mei_index_;
    const size_t width = index.width, height = index.height;
    const std::vector<MeiFrameRecord> &frame_records = index.frames;
    const auto estimated = codec::estimate_mei_frame_working_set(view.size, index, static_cast<uint64_t>(previous_rgba.size()), 0);
    if (estimated > kMaxMeiWorkingSetBytes)
        return codec_failure("MEI frame estimated live working set would exceed the 256 MiB session budget.");
    if (frame_index < 0 || static_cast<uint64_t>(frame_index) >= frame_records.size())
        return codec_failure("MEI frame index is outside the stream.");
    const MeiFrameRecord &frame = frame_records[static_cast<size_t>(frame_index)];
    if (frame.picture_type != 'P' || frame.record_type != "DiffeFrm")
        return codec_failure("Selected MEI frame is not a unidirectional P-frame.");
    if (width > SIZE_MAX / height / 4 || previous_rgba.size() != static_cast<int64_t>(width * height * 4))
        return codec_failure("Previous MEI reference frame has invalid dimensions.");
    auto peak = process_media_budget().acquire(charge(MediaBytes::scratch,
        estimated - view.size - index.metadata_estimate_bytes - previous_rgba.size()));
    if (!peak) return codec_failure(kProcessBudgetError);
    return pack_mei_frame(codec::decode_mei_frame(
        {view.data + frame.offset, frame.payload_size}, width, height, frame,
        bytes(previous_rgba), {}, static_cast<uint32_t>(play_mode_flags)), frame_index, width, height, *peak);
} catch (const std::exception &error) {
    return codec_failure(error.what());
} catch (...) {
    return codec_failure("Unknown native codec error.");
}

Dictionary YzkCodec::decode_mei_b_frame(const PackedByteArray &input, int64_t frame_index,
    const PackedByteArray &previous_rgba, const PackedByteArray &next_rgba,
    int64_t play_mode_flags) const try {
    const media::CodecLaneScope lane;
    std::lock_guard<std::mutex> index_lock(mei_index_mutex_);
    const auto view = current_mei_input(input);
    if (view.size < 64 || view.size > kMaxCodecInputBytes)
        return codec_failure("MEI input size is outside the supported bounds.");
    std::string validation_error;
    if (!get_or_build_mei_index(input, validation_error))
        return codec_failure(validation_error);
    const MeiMovieIndex &index = mei_index_;
    const size_t width = index.width, height = index.height;
    const std::vector<MeiFrameRecord> &frame_records = index.frames;
    const auto estimated = codec::estimate_mei_frame_working_set(view.size, index, static_cast<uint64_t>(previous_rgba.size()), static_cast<uint64_t>(next_rgba.size()));
    if (estimated > kMaxMeiWorkingSetBytes)
        return codec_failure("MEI frame estimated live working set would exceed the 256 MiB session budget.");
    if (frame_index < 0 || static_cast<uint64_t>(frame_index) >= frame_records.size())
        return codec_failure("MEI frame index is outside the stream.");
    const MeiFrameRecord &frame = frame_records[static_cast<size_t>(frame_index)];
    if (frame.picture_type != 'B' || frame.record_type != "DiffeFrm")
        return codec_failure("Selected MEI frame is not a bidirectional B-frame.");
    if (width > SIZE_MAX / height / 4
        || previous_rgba.size() != static_cast<int64_t>(width * height * 4)
        || next_rgba.size() != static_cast<int64_t>(width * height * 4))
        return codec_failure("MEI B-frame reference images have invalid dimensions.");
    auto peak = process_media_budget().acquire(charge(MediaBytes::scratch,
        estimated - view.size - index.metadata_estimate_bytes - previous_rgba.size() - next_rgba.size()));
    if (!peak) return codec_failure(kProcessBudgetError);
    return pack_mei_frame(codec::decode_mei_frame(
        {view.data + frame.offset, frame.payload_size}, width, height, frame,
        bytes(previous_rgba), bytes(next_rgba), static_cast<uint32_t>(play_mode_flags)), frame_index, width, height, *peak);
} catch (const std::exception &error) {
    return codec_failure(error.what());
} catch (...) {
    return codec_failure("Unknown native codec error.");
}

Dictionary YzkCodec::get_mei_tile_stats() const {
    auto &state = media::adaptive_bridge_state();
    Dictionary result;
    result["lane_limit"] = static_cast<int64_t>(state.lane_limit);
    result["active_lanes"] = static_cast<int64_t>(state.active_lanes.load());
    result["helper_starts"] = static_cast<int64_t>(state.helper_starts.load());
    result["parallel_dispatches"] = static_cast<int64_t>(state.parallel_dispatches.load());
    result["serial_dispatches"] = static_cast<int64_t>(state.serial_dispatches.load());
    result["memory_refusals"] = static_cast<int64_t>(state.memory_refusals.load());
    return result;
}

int64_t YzkCodec::queue_mei_background(const PackedByteArray &input, int64_t index,
    const PackedByteArray &previous, int64_t flags, bool seek, int64_t queue_bytes,
    int64_t retained_bytes, bool adaptive_tiles) try {
    // 0 means temporarily busy; -1 means rejected.
    const auto view = current_mei_input(input);
    if (view.size < 64 || view.size > kMaxCodecInputBytes ||
        index < 0 || queue_bytes <= 0 || queue_bytes > static_cast<int64_t>(kMaxMeiWorkingSetBytes) ||
        retained_bytes < 0 || retained_bytes > static_cast<int64_t>(kMaxMeiWorkingSetBytes))
        return -1;
    std::lock_guard<std::mutex> index_lock(mei_index_mutex_);
    std::string error;
    if (!get_or_build_mei_index(input, error))
        return error == kProcessBudgetError ? 0 : -1;
    if (static_cast<uint64_t>(index) >= mei_index_.frames.size())
        return -1;

    const auto &frames = mei_index_.frames;
    const auto rgba_bytes = static_cast<uint64_t>(mei_index_.width) * mei_index_.height * 4;
    if (!seek && previous.size() != static_cast<int64_t>(rgba_bytes))
        return -1;

    // Bound the largest group that can be retained by this request. A seek
    // may decode several GOPs, but releases each preceding display group.
    auto begin = static_cast<size_t>(index);
    if (seek)
        while (begin > 0 && frames[begin].picture_type != 'I')
            --begin;
    uint64_t max_group = 1;
    for (size_t anchor = begin; anchor < frames.size() - 1;) {
        if (seek && anchor >= static_cast<size_t>(index))
            break;
        size_t next = anchor + 1;
        while (next < frames.size() && frames[next].picture_type == 'B')
            ++next;
        max_group = std::max(max_group, static_cast<uint64_t>(next - anchor));
        anchor = next;
        if (!seek)
            break;
    }
    if (rgba_bytes == 0 || max_group > static_cast<uint64_t>(queue_bytes) / rgba_bytes)
        return -1;

    // A's kernel estimate includes source, worker scratch and both
    // predictors. Add the retained main-thread presentation data supplied by
    // the caller and reserve both worker output plus packed bridge transfer.
    const auto peak = codec::estimate_mei_frame_working_set(view.size, mei_index_, rgba_bytes, rgba_bytes)
        + static_cast<uint64_t>(retained_bytes)
        + (max_group + 1) * rgba_bytes * 2
        + static_cast<uint64_t>(frames.size()) * sizeof(MeiFrameRecord);
    if (peak > kMaxMeiWorkingSetBytes)
        return -1;

    if (mei_worker_ && !mei_worker_->idle())
        return 0;
    const uint64_t worker_index_bytes = static_cast<uint64_t>(frames.size()) * sizeof(MeiFrameRecord);
    auto global = process_media_budget().acquire(charge(MediaBytes::scratch,
        peak - view.size - mei_index_.metadata_estimate_bytes - worker_index_bytes
        - static_cast<uint64_t>(retained_bytes)));
    if (!global) return 0;
    if (!mei_background_source_ || mei_background_source_->encoded_data() != view.data
        || mei_background_source_->encoded_size() != view.size) {
        auto copied_index = process_media_budget().acquire(charge(MediaBytes::scratch, worker_index_bytes));
        if (!copied_index) return 0;
        mei_background_source_ = std::make_shared<MeiScalarSource>(
            view.data, view.size, mei_index_.width, mei_index_.height, frames);
        mei_background_index_lease_ = std::move(*copied_index);
        mei_background_input_ = input;
        mei_background_input_lease_ = mei_index_.source_lease;
        mei_background_owned_ = input.is_empty() ? mei_index_.prepared_source : nullptr;
    }
    auto source = mei_background_source_;
    auto predictor = yzk::media::Bytes{};
    if (!seek)
        predictor.assign(previous.ptr(), previous.ptr() + previous.size());
    if (!mei_worker_)
        mei_worker_ = std::make_unique<yzk::media::MeiWorker>(kMaxMeiWorkingSetBytes);
    auto submitted = mei_worker_->submit(static_cast<size_t>(peak),
        [source = std::move(source), index = static_cast<size_t>(index), flags = static_cast<uint32_t>(flags),
         seek, queue_bytes = static_cast<size_t>(queue_bytes), previous = std::move(predictor),
         adaptive_tiles, auxiliary_headroom = peak <= kMaxMeiWorkingSetBytes - media::kMeiAuxiliaryScratchBytes]
        (const yzk::media::MeiCancel &cancel) {
            const MeiScheduledSource scheduled(*source, adaptive_tiles, auxiliary_headroom);
            if (seek)
                return yzk::media::decode_mei_seek(scheduled, index, flags, queue_bytes, cancel);
            return yzk::media::decode_mei_group(scheduled, index, previous, flags, queue_bytes, cancel);
        }, std::move(*global));
    return static_cast<int64_t>(submitted);
} catch (...) {
    return -1;
}

Dictionary YzkCodec::poll_mei_background(int64_t generation) try {
    Dictionary result;
    result["status"] = 2; // Pending. All Godot publication is on this thread.
    if (generation <= 0 || !mei_worker_)
        return result;
    mei_worker_->consume(static_cast<uint64_t>(generation), [&](auto &event) {
        if (event.failure)
            std::rethrow_exception(event.failure);
        if (!event.value) {
            result["status"] = -1;
            result["error"] = "MEI worker returned no result.";
            return;
        }
        const auto &batch = *event.value;
        if (batch.status == yzk::media::MeiBatch::Status::End) {
            result["status"] = 0;
            return;
        }
        if (batch.status != yzk::media::MeiBatch::Status::Ready) {
            result["status"] = -1;
            result["error"] = String::utf8(batch.error.c_str());
            return;
        }
        TypedArray<Dictionary> frames;
        for (const auto &frame : batch.frames) {
            Dictionary item;
            item["media_reservation"] = publish_charge(event.lease, playback_charge(0, frame.pixels.size()));
            item["rgba"] = copy_packed_output(frame.pixels.data(), frame.pixels.size());
            item["index"] = static_cast<int64_t>(frame.index);
            item["width"] = static_cast<int64_t>(mei_background_source_->width());
            item["height"] = static_cast<int64_t>(mei_background_source_->height());
            frames.push_back(item);
        }
        result["frames"] = frames;
        result["anchor_index"] = static_cast<int64_t>(batch.anchor_index);
        result["anchor_rgba"] = copy_packed_output(batch.anchor_pixels.data(), batch.anchor_pixels.size());
        result["anchor_reservation"] = publish_charge(event.lease, playback_charge(0, batch.anchor_pixels.size()));
        result["status"] = 1;
    });
    return result;
} catch (const std::exception &error) {
    Dictionary result;
    result["status"] = -1;
    result["error"] = String::utf8(error.what());
    return result;
} catch (...) {
    Dictionary result;
    result["status"] = -1;
    result["error"] = "Unknown MEI worker error.";
    return result;
}

int64_t YzkCodec::queue_mei_open(const String &filename, bool include_pcm) try {
    release_idle_mei_open_input();
    // Kept for older callers, but whole PCM is not a prepared playback mode.
    if (include_pcm || filename.is_empty() || mei_index_.attempted || mei_worker_)
        return -1;
    if (mei_open_worker_ && !mei_open_worker_->idle())
        return 0;
    auto global = process_media_budget().acquire(charge(MediaBytes::scratch, kMaxMeiWorkingSetBytes));
    if (!global) return 0; // Backpressure, not a synchronous-open fallback.
    if (!mei_open_worker_)
        mei_open_worker_ = std::make_unique<yzk::media::MeiOpenWorker>(kMaxMeiWorkingSetBytes);
    const CharString utf8 = filename.utf8();
    const auto request = mei_open_worker_->submit(kMaxMeiWorkingSetBytes,
        [path = std::string(utf8.get_data(), static_cast<std::size_t>(utf8.length()))](const auto &cancel) {
            const media::CodecLaneScope lane;
            return yzk::media::open_movie_file(path, cancel);
        }, std::move(*global));
    return static_cast<int64_t>(request);
} catch (...) {
    return -1;
}

int64_t YzkCodec::queue_mei_open_bytes(const PackedByteArray &input) try {
    release_idle_mei_open_input();
    const auto encoded = static_cast<uint64_t>(input.size());
    if (encoded < 64 || encoded > kMaxCodecInputBytes || mei_index_.attempted || mei_worker_)
        return -1;
    if (mei_open_worker_ && !mei_open_worker_->idle())
        return 0;
    // Both caller PackedByteArray storage and the new immutable worker copy
    // coexist until consume/reap. Admit them atomically before borrowing.
    auto global = process_media_budget().acquire({encoded, 0, 0, kMaxMeiWorkingSetBytes});
    if (!global)
        return 0;
    auto input_charge = global->transfer(MediaBytes::source, charge(MediaBytes::source, encoded));
    if (!input_charge)
        return -1;
    if (!mei_open_worker_)
        mei_open_worker_ = std::make_unique<yzk::media::MeiOpenWorker>(kMaxMeiWorkingSetBytes);
    mei_open_input_lease_ = std::move(*input_charge);
    mei_open_input_ = input;
    const auto view = bytes(mei_open_input_);
    const auto submitted = mei_open_worker_->submit(kMaxMeiWorkingSetBytes,
        [view](const auto &cancel) {
            const media::CodecLaneScope lane;
            return yzk::media::open_movie_bytes(view, cancel);
        }, std::move(*global));
    if (submitted == 0)
        release_idle_mei_open_input();
    return static_cast<int64_t>(submitted);
} catch (...) {
    release_idle_mei_open_input();
    return -1;
}

Dictionary YzkCodec::poll_mei_open(int64_t generation) try {
    Dictionary result;
    result["status"] = 2;
    if (generation <= 0 || !mei_open_worker_)
        return result;
    const bool consumed = mei_open_worker_->consume(static_cast<uint64_t>(generation), [&](auto &event) {
        if (event.failure)
            std::rethrow_exception(event.failure);
        if (!event.value || !*event.value) {
            result["status"] = -1;
            result["error"] = event.value ? String::utf8(event.value->status.message()) :
                 String("MEI open worker returned no result.");
            return;
        }
        auto &movie = event.value->value;
        Dictionary decoded = pack_mei_open(movie.index, PackedByteArray(), movie.first_frame);
        if (!static_cast<bool>(decoded["ok"])) {
            result["status"] = -1;
            result["error"] = decoded["error"];
            return;
        }
        const auto &frame = movie.first_frame.value;
        auto frames = publish_charge(event.lease, playback_charge(0,
            frame.rgba.size() + frame.reference_rgba.size() + frame.coefficients.size()));
        auto source = event.lease.transfer(MediaBytes::scratch, charge(MediaBytes::source, movie.source->view().size));
        auto index = event.lease.transfer(MediaBytes::scratch, charge(MediaBytes::scratch,
            movie.index.metadata_estimate_bytes));
        if (!source || !index)
            throw std::runtime_error("MEI source/index publication exceeded the admitted peak.");
        auto retained = std::make_shared<ReservedMeiSource>();
        retained->lease = std::move(*source);
        retained->source = std::move(movie.source);
        decoded["media_reservation"] = frames;
        // Move source/index only after audio, picture and script metadata are
        // fully packed. The bridge never copies the full encoded file.
        result["decoded"] = decoded;
        MeiMovieIndex opened;
        static_cast<codec::MeiIndexMetadata &>(opened) = std::move(movie.index);
        opened.prepared_source = std::shared_ptr<const codec::ImmutableMeiSource>(retained, retained->source.get());
        opened.metadata_lease = std::move(*index);
        opened.allow_streaming_audio = opened.has_audio();
        opened.attempted = true;
        opened.valid = true;
        opened.build_count = 1;
        opened.validation_us = movie.validation_us;
        MeiMovieIndex retiring = std::move(mei_index_);
        mei_index_ = std::move(opened);
        result["status"] = 1;
    });
    // Never leave an open thread alive when the frame worker begins.
    if (consumed && mei_index_.prepared_source)
        mei_open_worker_.reset();
    release_idle_mei_open_input();
    return result;
} catch (const std::exception &error) {
    release_idle_mei_open_input();
    Dictionary result;
    result["status"] = -1;
    result["error"] = String::utf8(error.what());
    return result;
} catch (...) {
    Dictionary result;
    result["status"] = -1;
    release_idle_mei_open_input();
    result["error"] = "Unknown MEI open worker error.";
    return result;
}

void YzkCodec::cancel_mei_background(bool wait) {
    if (mei_open_worker_) {
        mei_open_worker_->cancel();
        if (wait)
            mei_open_worker_->wait_idle();
    }
    if (mei_worker_) {
        mei_worker_->cancel();
        if (wait)
            mei_worker_->wait_idle();
    }
    release_idle_mei_open_input();
}

bool YzkCodec::mei_background_idle() const {
    release_idle_mei_open_input();
    return (!mei_worker_ || mei_worker_->idle()) && (!mei_open_worker_ || mei_open_worker_->idle());
}

#include "codec/media/mei_pcm_worker_bridge.inc"

Dictionary YzkCodec::create_prepared_pcm_reader() try {
    if (!mei_index_.prepared_source || !mei_index_.allow_streaming_audio)
        return codec_failure("This prepared source has no readable native PCM stream.");
    Ref<YzkMeiPcmReader> reader;
    reader.instantiate();
    const auto encoded_size = mei_index_.prepared_source->view().size;
    auto reservation = codec::MeiPcmStream::estimate_reservation(encoded_size, mei_index_);
#if defined(YZK_CODEC_LOT_NATIVE_PREVIEW)
    if (mei_index_.profile == codec::MeiVideoProfile::lapped_intra) {
        const auto quote = codec::lot::detail::quote_for_owned_index(encoded_size, encoded_size, mei_index_);
        reservation = std::max(reservation, quote.parser_peak_bytes);
    }
#endif
    const auto request = reader->queue_open_shared(mei_index_.prepared_source, reservation);
    if (request == kProcessBudgetBusy) {
        auto pending = codec_failure(kProcessBudgetError);
        pending["busy"] = true;
        return pending;
    }
    if (request <= 0)
        return codec_failure("Cannot initialize the shared PCM reader.");
    Dictionary result;
    result["ok"] = true;
    result["reader"] = reader;
    result["request"] = request;
    result["shared_encoded_bytes"] = static_cast<int64_t>(mei_index_.prepared_source->view().size);
    return result;
} catch (...) {
    return codec_failure("Unexpected prepared PCM reader failure.");
}

static void yzk_codec_initialize(ModuleInitializationLevel level) {
    if (level == MODULE_INITIALIZATION_LEVEL_SCENE) {
        GDREGISTER_CLASS(YzkCodec);
        GDREGISTER_CLASS(YzkMeiPcmReader);
        GDREGISTER_CLASS(YzkMediaReservation);
        GDREGISTER_CLASS(YzkShadingReservation);
    }
}

static void yzk_codec_deinitialize(ModuleInitializationLevel) {}

} // namespace godot

extern "C" {

YZK_EXPORT int yzk_codec_version() {
    return 100;
}

YZK_EXPORT GDExtensionBool GDE_EXPORT yzk_codec_init(
    GDExtensionInterfaceGetProcAddress get_proc_address,
    GDExtensionClassLibraryPtr library,
    GDExtensionInitialization *initialization) {
	godot::GDExtensionBinding::InitObject init_object(get_proc_address, library, initialization);
    init_object.register_initializer(godot::yzk_codec_initialize);
    init_object.register_terminator(godot::yzk_codec_deinitialize);
	init_object.set_minimum_library_initialization_level(godot::MODULE_INITIALIZATION_LEVEL_SCENE);
    return init_object.init();
}

YZK_EXPORT int yzk_decode_erisan(const uint8_t* in_data, size_t in_size, uint8_t* out_data, size_t out_size) {
    const auto status = codec::decode_erisan_into({in_data, in_size}, {out_data, out_size},
        codec::ErisanMode::noa_archive);
    using codec::ErrorCode;
    switch (status.code) {
        case ErrorCode::ok: return 0;
        case ErrorCode::invalid_input: return -1;
        case ErrorCode::checksum_mismatch: return -2;
        case ErrorCode::incomplete_stream: return -4;
        default: return -3;
    }
}

YZK_EXPORT void yzk_free(void* ptr) {
    std::free(ptr);
}

}
