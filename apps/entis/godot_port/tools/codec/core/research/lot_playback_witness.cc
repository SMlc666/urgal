// SPDX-License-Identifier: GPL-3.0-or-later
// Replays independently authored positive LOT controls through the neutral
// research index, or a plain DCT diagnostic through the production index.
// Only anchors survive across picture iterations.
#include "lot_playback.h"
#include "../mei_audio.h"
#include "../lot_movie.h"

#include <fstream>
#include <iostream>
#include <string_view>
#include <utility>

namespace {

using namespace yzk::codec;
using Bytes = std::vector<std::uint8_t>;

ByteView view(const Bytes &bytes) {
    return {bytes.data(), bytes.size()};
}

const Bytes &prediction(const research::LotMixedPicture &frame) {
    return frame.reference_rgba.empty() ? frame.rgba : frame.reference_rgba;
}

bool emit_pixels(const Bytes &rgba, std::size_t size, bool alpha) {
    if (rgba.size() != size) return false;
    for (std::size_t offset = 0; offset < size; offset += 4)
        std::cout.write(reinterpret_cast<const char *>(rgba.data() + offset), alpha ? 4 : 3);
    return static_cast<bool>(std::cout);
}

} // namespace

int main(int argc, char **argv) {
    if (argc < 3 || argc > 5) return 2;
    bool pure_dct = false, pcm16 = false, guarded = false;
    for (int i = 3; i < argc; ++i) {
        const std::string_view option(argv[i]);
        if (option == "--pure-dct") pure_dct = true;
        else if (option == "--pcm16") pcm16 = true;
        else if (option == "--guarded-core") guarded = true;
        else return 2;
    }
    if (pure_dct && guarded) return 2;
#if !defined(YZK_CODEC_LOT_CORE_API)
    if (guarded) return 2;
#endif
    const std::string_view mode(argv[2]);
    if (mode != "0" && mode != "1024" && mode != "2048") return 2;
    const unsigned flags = mode == "2048" ? 2048 : mode == "1024" ? 1024 : 0;

    std::ifstream media(argv[1], std::ios::binary | std::ios::ate);
    const auto size = media.tellg();
    if (size < 64 || size > 2 * 1024 * 1024) return 2;
    Bytes bytes(static_cast<std::size_t>(size));
    if (!media.seekg(0) || !media.read(reinterpret_cast<char *>(bytes.data()), size)) return 2;

    if (!pure_dct && inspect_mei(view(bytes))) { // Must remain protected even in the witness build.
        std::cerr << "Ordinary MEI index accepted LOT unexpectedly.\n";
        return 1;
    }
    Result<MeiIndexMetadata> index;
    const MeiIndexMetadata *metadata = nullptr;
#if defined(YZK_CODEC_LOT_CORE_API)
    Result<lot::LotMovie> bounded;
    if (guarded) {
        bounded = lot::LotMovie::open(view(bytes));
        if (!bounded) {
            std::cerr << bounded.status.message() << '\n';
            return 1;
        }
        const auto &quote = bounded.value.memory_quote();
        if (quote.peak_bytes == 0 || quote.peak_bytes > lot::LotMovie::kMaxWorkingBytes
            || quote.lapped_picture_peak_bytes <= quote.source_bytes + quote.surface_bytes)
            return 2;
        const auto below = lot::LotMovie::open(view(bytes), quote.peak_bytes - 1);
        if (below || below.status.code != ErrorCode::exhausted) return 2;
        metadata = &bounded.value.metadata();
        if (!metadata->has_audio()) {
            bool called = false;
            const auto observe = [](void *state, std::size_t) -> std::uint8_t * {
                *static_cast<bool *>(state) = true;
                return nullptr;
            };
            if (!bounded.value.read_pcm({observe, &called}) || called) return 2;
        }
        // Decode must not depend on mutable caller-owned source bytes.
        Bytes{}.swap(bytes);
    }
#endif
    if (!metadata) {
        index = pure_dct ? inspect_mei(view(bytes)) : research::inspect_lot_mixed_movie(view(bytes));
        if (!index) {
            std::cerr << index.status.message() << '\n';
            return 1;
        }
        metadata = &index.value;
    }
    const auto &movie = *metadata;
    const auto &frames = movie.frames;
    if (frames.empty() || frames.front().picture_type != 'I') return 2;
    if (pcm16) {
        if (!movie.has_audio() || movie.channels != 1 || movie.bits_per_sample != 16) return 2;
        const auto allocate = [](void *context, std::size_t size) -> std::uint8_t * {
            auto &output = *static_cast<Bytes *>(context);
            output.resize(size);
            return output.data();
        };
        Bytes samples;
        const AllocateOutput sink{allocate, &samples};
#if defined(YZK_CODEC_LOT_CORE_API)
        const auto status = guarded ? bounded.value.read_pcm(sink)
            : detail::decode_mei_audio_preflighted(view(bytes), movie, sink);
#else
        const auto status = detail::decode_mei_audio_preflighted(view(bytes), movie, sink);
#endif
        if (!status) {
            std::cerr << status.message() << '\n';
            return 1;
        }
        std::cout.write(reinterpret_cast<const char *>(samples.data()), samples.size());
        return !std::cout;
    }
    const auto surface_bytes = movie.width * movie.height * 4;
    const auto decode = [&](std::size_t i, ByteView previous = {}, ByteView next = {}) {
        const auto &frame = frames[i];
        auto result = [&]() -> Result<research::LotMixedPicture> {
#if defined(YZK_CODEC_LOT_CORE_API)
            if (guarded) {
                const auto transform = bounded.value.transform_at(i);
                if (!transform || (frame.picture_type == 'I'
                    ? transform.value != lot::PacketTransform::lapped_intra
                    : transform.value != lot::PacketTransform::ordinary_dct))
                    return {{}, {ErrorCode::internal_error, "Unexpected guarded packet transform."}};
                auto decoded = bounded.value.decode(i, static_cast<lot::FilterMode>(flags),
                    frame.picture_type == 'I' ? ByteView{} : previous, next);
                if (!decoded) return {{}, decoded.status};
                return {{std::move(decoded.value.display), std::move(decoded.value.reference)}, {}};
            }
#endif
            const ByteView payload{bytes.data() + frame.offset, frame.payload_size};
            if (!pure_dct)
                return research::decode_lot_mixed_picture(
                    payload, movie.width, movie.height, frame, previous, next, flags);
            auto dct = decode_mei_frame(payload, movie.width, movie.height, frame, previous, next, flags);
            if (!dct) return {{}, dct.status};
            return {{std::move(dct.value.rgba), std::move(dct.value.reference_rgba)}, {}};
        }();
        if (!result) std::cerr << "Picture " << i << ": " << result.status.message() << '\n';
        return result;
    };
    auto first = decode(0);
    if (!first || !emit_pixels(first.value.rgba, surface_bytes, movie.video_has_alpha)
        || !emit_pixels(prediction(first.value), surface_bytes, movie.video_has_alpha)) return 1;
    Bytes previous = first.value.reference_rgba.empty()
        ? std::move(first.value.rgba) : std::move(first.value.reference_rgba);
    first = {};
    std::size_t anchor = 0;
    for (std::size_t i = 1; i < frames.size(); ++i) {
        if (frames[i].picture_type == 'B') continue;
        auto next = decode(i, view(previous));
        if (!next) return 1;
        for (std::size_t b = anchor + 1; b < i; ++b) {
            const auto between = decode(b, view(previous), view(prediction(next.value)));
            // The sequential SDK exposes the displayed B surface in both
            // slots: a B picture never becomes an anchor.
            if (!between || !emit_pixels(between.value.rgba, surface_bytes, movie.video_has_alpha)
                || !emit_pixels(between.value.rgba, surface_bytes, movie.video_has_alpha)) return 1;
        }
        if (!emit_pixels(next.value.rgba, surface_bytes, movie.video_has_alpha)
            || !emit_pixels(prediction(next.value), surface_bytes, movie.video_has_alpha)) return 1;
        previous = next.value.reference_rgba.empty()
            ? std::move(next.value.rgba) : std::move(next.value.reference_rgba);
        anchor = i;
    }
    return anchor + 1 == frames.size() ? 0 : 2;
}
