// SPDX-License-Identifier: GPL-3.0-or-later
#include "mei_audio.h"
#include "codec_limits.h"
#include "pcm_output.h"
#include "vendor/arc_memory.h"

#include "dec/entis/audio/common.h"
#include "dec/entis/common/sections.h"
#include "dec/entis/mio_audio_decoder.h"
#include "io/file.h"
#include "io/memory_byte_stream.h"
#include "logger.h"
#include "res/audio.h"

#include <algorithm>
#include <cstring>
#include <memory>
#include <new>

namespace yzk::codec {

namespace {

constexpr std::uint64_t kMeiDctFixedScratchBytes = 1ULL * 1024ULL * 1024ULL;

static uint64_t frame_bytes(const MeiIndexMetadata &index) {
    return static_cast<uint64_t>(index.width) * index.height * 4;
}

static uint64_t coefficient_bytes(const MeiIndexMetadata &index) {
    const uint64_t blocks_wide = (index.width + 15) / 16;
    const uint64_t blocks_high = (index.height + 15) / 16;
    return blocks_wide * blocks_high * 64 * mei_blocks_per_macroblock(index.chroma, index.video_has_alpha);
}

} // namespace

uint64_t estimate_mei_open_working_set(
    size_t input_bytes, const MeiIndexMetadata &index) {
    const MioDecodeEstimate &audio = index.audio_estimate;
    const uint64_t input_size = input_bytes;
    const uint64_t video_live = frame_bytes(index) * 6
        + coefficient_bytes(index) * 4
        + static_cast<uint64_t>(index.frames.size()) * 512;
    if (!index.has_audio())
        return input_size + index.metadata_estimate_bytes + video_live;
    const uint64_t expected_audio_bytes = static_cast<uint64_t>(index.declared_samples)
        * index.channels * (index.bits_per_sample / 8);
    const uint64_t copy_phase = input_size * 3 + index.metadata_estimate_bytes;

    // Header and Stream readers are sequential; their larger visited
    // table coexists with the outer table. Budget their exact preflight
    // counts, the filtered SoundStm table and the growing MioChunk vector.
    const uint64_t mio_metadata =
        (audio.outer_section_count + audio.max_nested_section_count + audio.chunk_count)
            * 3 * sizeof(au::dec::entis::common::Section)
        + audio.chunk_count * 3 * sizeof(au::dec::entis::audio::MioChunk);
    const uint64_t compressed_live = audio.compressed_chunk_bytes
        + audio.max_compressed_chunk_bytes * 2 + mio_metadata;

    // bstr::operator+= grows a vector while the previous storage remains
    // live, keeps the active decoded chunk, then MioAudioDecoder copies
    // the completed aggregate into Audio::samples. This 3x aggregate plus
    // one chunk covers those peak live buffers for the pinned toolchain.
    const uint64_t aggregate_audio = audio.decoded_audio_bytes * 3
        + audio.max_decoded_chunk_bytes;
    const uint64_t decoder_scratch = audio.transformation == 0x03020000U
        ? audio.max_decoded_chunk_bytes * 2
        : audio.max_decoded_chunk_bytes * 8 + kMeiDctFixedScratchBytes;
    const uint64_t decode_phase = input_size * 2 + index.metadata_estimate_bytes
        + compressed_live + aggregate_audio + decoder_scratch
        + expected_audio_bytes + video_live;
    return std::max(copy_phase, decode_phase);
}

uint64_t estimate_mei_frame_working_set(
    size_t input_bytes, const MeiIndexMetadata &index,
    uint64_t previous_bytes, uint64_t next_bytes) {
    // I/P/B reconstruction can retain the input references, independent
    // copies of them, coefficient/motion tables, RGBA/reference surfaces,
    // and a loop-filter scratch surface at the same time. The multipliers
    // are intentionally conservative for the maximum supported frame.
    return static_cast<uint64_t>(input_bytes) + index.metadata_estimate_bytes
        + previous_bytes + next_bytes + frame_bytes(index) * 12
        + coefficient_bytes(index) * 4 + 2ULL * 1024ULL * 1024ULL;
}


Status detail::decode_mei_audio_preflighted(ByteView movie, const MeiIndexMetadata &index,
    AllocateOutput output) noexcept try {
    if (!movie.data || movie.size < 64 || movie.size > kMaxCodecInputBytes || !output.call)
        return {ErrorCode::invalid_input, "MEI input or PCM output is outside the supported bounds."};
    const auto working_set = estimate_mei_open_working_set(movie.size, index);
    if (working_set > kMaxMeiWorkingSetBytes)
        return {ErrorCode::exhausted, "MEI estimated live working set would exceed the 256 MiB session budget."};

    if (!index.has_audio()) return {};

    // MEI and MIO share SoundInf/SoundStm coding. Adapt only an owned copy
    // of the signature and release it before the decoder allocates chunks.
    std::unique_ptr<au::io::BaseByteStream> stream;
    {
        au::bstr encoded = vendor::copy_input(movie);
        static constexpr char mio_title[] = "Music Interleaved and Orthogonal";
        static_assert(sizeof(mio_title) - 1 == 32);
        std::memcpy(encoded.get<char>() + 16, mio_title, sizeof(mio_title) - 1);
        stream = std::make_unique<au::io::MemoryByteStream>(encoded);
    }
    au::io::File file("input.mio", std::move(stream));
    au::dec::entis::MioAudioDecoder decoder;
    au::Logger logger;
    logger.mute();
    const au::res::Audio audio = decoder.decode(logger, file);
    const auto expected_audio_bytes = static_cast<std::uint64_t>(index.declared_samples)
        * index.channels * (index.bits_per_sample / 8);
    if (audio.samples.empty() || audio.samples.size() != index.audio_estimate.decoded_audio_bytes
        || audio.samples.size() > kMaxCodecOutputBytes
        || expected_audio_bytes != index.audio_estimate.declared_audio_bytes
        || audio.channel_count != index.channels || audio.sample_rate != index.sample_rate
        || audio.bits_per_sample != index.bits_per_sample)
        return {ErrorCode::invalid_input, "Decoded MEI audio is outside the supported bounds."};
    return write_declared_pcm({audio.samples.get<const std::uint8_t>(), audio.samples.size()},
        index.audio_estimate, output);
} catch (const std::bad_alloc &) {
    return {ErrorCode::allocation_failure, "Cannot allocate MEI audio buffers."};
} catch (const std::exception &error) {
    return {ErrorCode::internal_error, error.what()};
} catch (...) {
    return {ErrorCode::internal_error, "Unknown native MEI decoder error."};
}

Status decode_mei_audio_into(ByteView movie, AllocateOutput output) noexcept {
    const auto inspected = inspect_mei(movie);
    if (!inspected) return inspected.status;
    return detail::decode_mei_audio_preflighted(movie, inspected.value, output);
}

Status decode_mei_audio(ByteView movie, ConsumeOutput output) noexcept try {
    if (!output.call) return {ErrorCode::invalid_input, "MEI PCM output destination is missing."};
    detail::StagedPcm staged;
    auto status = decode_mei_audio_into(movie, staged.destination());
    if (status && !staged.bytes.empty() && !staged.consume(output))
        return {ErrorCode::sink_rejected, "MEI output destination rejected the PCM data."};
    return status;
} catch (const std::bad_alloc &) {
    return {ErrorCode::allocation_failure, "Cannot allocate MEI audio buffers."};
} catch (...) {
    return {ErrorCode::internal_error, "Unknown native MEI decoder error."};
}

} // namespace yzk::codec
