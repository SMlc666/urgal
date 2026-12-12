// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "decode_worker.h"
#include "../core/mei_audio.h"
#include "../core/mei_frame.h"
#include "../core/mei_pcm_stream.h"
#include "../core/codec_limits.h"

#include <algorithm>
#include <filesystem>
#include <fstream>
#include <memory>
#include <string>

namespace yzk::media {

using MovieBytes = std::vector<uint8_t>;

struct PreparedMovie {
    std::shared_ptr<const codec::ImmutableMeiSource> source;
    codec::MeiIndexMetadata index;
    codec::Result<codec::DecodedMeiFrame> first_frame;
    uint64_t validation_us = 0;
};

using MeiOpenResult = codec::Result<PreparedMovie>;
using MeiOpenWorker = DecodeWorker<MeiOpenResult>;

inline MeiOpenResult prepare_movie_source(std::shared_ptr<const codec::ImmutableMeiSource> source,
    const MeiOpenWorker::Cancel &cancel) {
    using codec::ErrorCode;
    if (cancel.requested())
        return {{}, {ErrorCode::sink_rejected, "Movie open cancelled."}};
    PreparedMovie movie;
    movie.source = std::move(source);
    const auto begin = std::chrono::steady_clock::now();
    const auto view = movie.source->view();
    auto parsed = codec::detail::inspect_mei_for_native_playback(view);
    if (!parsed)
        return {{}, parsed.status};
    const auto micros = std::chrono::duration_cast<std::chrono::microseconds>(
        std::chrono::steady_clock::now() - begin).count();
    movie.validation_us = static_cast<uint64_t>(micros);
    movie.index = std::move(parsed.value);
    if (movie.index.has_audio() && ((movie.index.bits_per_sample != 8
               && movie.index.bits_per_sample != 16) || movie.index.channels > 2))
        return {{}, {ErrorCode::unsupported, "MEI streaming requires mono/stereo PCM8 or PCM16."}};
    if (cancel.requested())
        return {{}, {ErrorCode::sink_rejected, "Movie open cancelled."}};
    if (codec::estimate_mei_frame_working_set(view.size, movie.index, 0, 0)
        > codec::kMaxMeiWorkingSetBytes)
        return {{}, {ErrorCode::exhausted, "MEI first frame exceeds the session reservation."}};
    const auto &first = movie.index.frames.front();
    movie.first_frame = codec::decode_mei_first_frame({view.data + first.offset, first.payload_size}, movie.index.width,
        movie.index.height, first);
    if (!movie.first_frame)
        return {{}, movie.first_frame.status};
    if (first.picture_type != 'I')
        return {{}, {ErrorCode::unsupported, "MEI playback requires an initial I-frame."}};
    return {std::move(movie), {}};
}

inline MeiOpenResult open_movie_bytes(codec::ByteView input, const MeiOpenWorker::Cancel &cancel) {
    using codec::ErrorCode;
    if (!input.data || input.size < 64 || input.size > codec::kMaxCodecInputBytes)
        return {{}, {ErrorCode::invalid_input, "Packed MEI source size is outside the supported bounds."}};
    if (cancel.requested())
        return {{}, {ErrorCode::sink_rejected, "Movie open cancelled."}};
    MovieBytes copied(input.size);
    for (std::size_t offset = 0; offset < input.size;) {
        if (cancel.requested())
            return {{}, {ErrorCode::sink_rejected, "Movie open cancelled."}};
        const auto count = std::min<std::size_t>(1U << 20, input.size - offset);
        std::copy_n(input.data + offset, count, copied.data() + offset);
        offset += count;
    }
    return prepare_movie_source(
        std::make_shared<const codec::ImmutableMeiSource>(std::move(copied)), cancel);
}

inline MeiOpenResult open_movie_file(const std::string &filename,
                                     const MeiOpenWorker::Cancel &cancel) {
    using codec::ErrorCode;
    if (cancel.requested())
        return {{}, {ErrorCode::sink_rejected, "Movie open cancelled."}};
    std::ifstream file(std::filesystem::u8path(filename), std::ios::binary | std::ios::ate);
    const auto measured = file.tellg();
    // Before inspection, the only live payload is the bounded encoded bytes.
    // The core checks video/PCM reservations again against real metadata.
    if (measured < 64 || static_cast<std::uint64_t>(measured) > codec::kMaxCodecInputBytes)
        return {{}, {ErrorCode::invalid_input, "MEI file size is outside the supported bounds."}};
    auto source = std::make_shared<MovieBytes>(static_cast<std::size_t>(measured));
    file.seekg(0);
    if (!file)
        return {{}, {ErrorCode::invalid_input, "MEI file could not be opened."}};
    // The queue is cancelable between independently bounded I/O units.
    for (std::size_t offset = 0; offset < source->size();) {
        if (cancel.requested())
            return {{}, {ErrorCode::sink_rejected, "Movie open cancelled."}};
        const auto count = std::min<std::size_t>(1U << 20, source->size() - offset);
        file.read(reinterpret_cast<char *>(source->data() + offset), static_cast<std::streamsize>(count));
        if (!file)
            return {{}, {ErrorCode::invalid_input, "MEI file changed or could not be read."}};
        offset += count;
    }
    if (file.peek() != std::char_traits<char>::eof() || file.bad())
        return {{}, {ErrorCode::invalid_input, "MEI file length changed while reading."}};

    return prepare_movie_source(
        std::make_shared<const codec::ImmutableMeiSource>(std::move(*source)), cancel);
}

} // namespace yzk::media
