// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "byte_view.h"
#include "result.h"

#include <string>
#include <vector>

namespace yzk::codec {

struct EriDecodeShape {
    std::size_t width = 0;
    std::size_t height = 0; // Includes vertically stacked image records.
};

struct MioChunkPcmRange {
    std::size_t declared_bytes;
    std::size_t padded_bytes;
    std::size_t compressed_offset;
    std::size_t compressed_bytes;
    std::uint32_t samples;
    std::uint8_t version;
    bool initial;
};

struct MioDecodeEstimate {
    std::size_t sound_info_offset = 0;
    std::uint32_t pcm_bytes_per_sample = 0;
    std::uint64_t decoded_audio_bytes = 0;
    std::uint64_t declared_audio_bytes = 0;
    std::vector<MioChunkPcmRange> pcm_ranges;
    std::uint64_t compressed_chunk_bytes = 0;
    std::uint64_t max_decoded_chunk_bytes = 0;
    std::uint64_t max_compressed_chunk_bytes = 0;
    std::uint64_t chunk_count = 0;
    std::uint64_t outer_section_count = 0;
    std::uint64_t max_nested_section_count = 0;
    std::uint32_t transformation = 0;
    std::uint32_t subband_degree = 0;
};

enum class MeiChromaSampling : std::uint32_t {
    yuv411 = 0x00040101,
    yuv444 = 0x00040404,
};

constexpr std::size_t mei_blocks_per_macroblock(MeiChromaSampling sampling, bool alpha = false) noexcept {
    switch (sampling) {
    case MeiChromaSampling::yuv411: return alpha ? 10 : 6;
    case MeiChromaSampling::yuv444: return alpha ? 16 : 12;
    }
    return 0;
}

enum class MeiVideoProfile : std::uint8_t { dct, lapped_intra };

struct MeiFrameRecord {
    std::string record_type;
    std::size_t offset = 0;
    std::size_t payload_size = 0;
    std::uint8_t eri_version = 0;
    std::uint8_t operation_flags = 0;
    std::uint8_t encode_type = 0;
    std::uint8_t bit_count = 0;
    char picture_type = 'P';
    MeiChromaSampling chroma = MeiChromaSampling::yuv411;
    bool video_has_alpha = false;
    MeiVideoProfile profile = MeiVideoProfile::dct;
};

// Owns its metadata but not the movie bytes. Offsets are only valid against
// the exact original immutable input and do not contain raw source pointers.
struct MeiIndexMetadata {
    std::size_t width = 0;
    std::size_t height = 0;
    std::vector<MeiFrameRecord> frames;
    MeiChromaSampling chroma = MeiChromaSampling::yuv411;
    bool video_has_alpha = false;
    std::uint32_t declared_frames = 0;
    std::uint32_t duration_ms = 0;
    std::uint32_t declared_samples = 0;
    std::uint32_t channels = 0;
    std::uint32_t sample_rate = 0;
    std::uint32_t bits_per_sample = 0;
    MioDecodeEstimate audio_estimate;
    std::uint64_t metadata_estimate_bytes = 0;
    MeiVideoProfile profile = MeiVideoProfile::dct;

    // Video-only MEI has no SoundInf, no SoundStm, and zero PCM metadata.
    bool has_audio() const noexcept { return channels != 0; }
};

// These calculate decode bounds and metadata; they never decode payloads.
Result<EriDecodeShape> inspect_eri(ByteView input) noexcept;
Result<MioDecodeEstimate> inspect_mio(ByteView input) noexcept;
Result<MeiIndexMetadata> inspect_mei(ByteView input) noexcept;

namespace detail {
#if defined(YZK_CODEC_LOT_NATIVE_PREVIEW)
Result<MeiIndexMetadata> inspect_mei_native_preview(ByteView input) noexcept;
#endif
static inline Result<MeiIndexMetadata> inspect_mei_for_native_playback(ByteView input) noexcept {
#if defined(YZK_CODEC_LOT_NATIVE_PREVIEW)
    return inspect_mei_native_preview(input);
#else
    return inspect_mei(input);
#endif
}
struct EriChainPacket {
    std::size_t offset;
    std::size_t size;
    bool differential;
};

struct EriReadPlan {
    EriDecodeShape shape;
    // Nonzero size selects the qualified, independent DCT still payload.
    std::size_t dct_frame_offset = 0;
    std::size_t dct_frame_size = 0;
    MeiChromaSampling chroma = MeiChromaSampling::yuv411;
    // For DCT, the validated container, decoder working buffers and one
    // caller output. For lossless, the native vendor padded/scratch estimate.
    std::uint64_t dct_working_set_bytes = 0;
    std::uint64_t lossless_padded_bytes = 0;
    std::uint64_t lossless_scratch_bytes = 0;
    // Nonzero only for the SDK-qualified one-picture explicit-reference profile.
    std::uint8_t explicit_reference_components = 0;
    std::vector<EriChainPacket> chain;
    std::size_t chain_frame_height = 0;
    std::uint8_t chain_components = 0;
    bool chain_bottom_up = false;
};

Result<EriReadPlan> inspect_eri_read_plan(ByteView input) noexcept;
} // namespace detail

} // namespace yzk::codec
