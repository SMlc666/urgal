// SPDX-License-Identifier: GPL-3.0-or-later
#include "container.h"
#if defined(YZK_CODEC_LOT_REFERENCE) || defined(YZK_CODEC_LOT_CORE_API)
#include "research/lot_playback.h"
#endif
#if defined(YZK_CODEC_LOT_CORE_API)
#include "lot_movie.h"
#endif

#include "codec_limits.h"

#include <algorithm>
#include <cstring>
#include <initializer_list>
#include <limits>
#include <new>
#include <string_view>
#include <utility>

namespace yzk::codec {
namespace {

constexpr char kEriSignature[] =
    "Entis\x1a\x00\x00\x00\x01\x00\x03\x00\x00\x00\x00"
    "Entis Rasterized Image";

struct SectionRange {
    std::string name;
    size_t offset = 0;
    size_t size = 0;
};

uint32_t read_u32_le(const uint8_t *data) {
    return static_cast<uint32_t>(data[0])
        | (static_cast<uint32_t>(data[1]) << 8)
        | (static_cast<uint32_t>(data[2]) << 16)
        | (static_cast<uint32_t>(data[3]) << 24);
}

uint64_t read_u64_le(const uint8_t *data) {
    return static_cast<uint64_t>(read_u32_le(data))
        | (static_cast<uint64_t>(read_u32_le(data + 4)) << 32);
}

bool read_sections(
    const uint8_t *data,
    size_t begin,
    size_t end,
    std::vector<SectionRange> &sections) {
    sections.clear();
    if (!data || begin > end) return false;
    size_t cursor = begin;
    while (cursor < end) {
        if (end - cursor < 16 || sections.size() >= kMaxSectionCount) return false;
        std::string name(reinterpret_cast<const char *>(data + cursor), 8);
        // Match the pinned SectionReader: only an ASCII space ends a tag.
        const size_t trim_at = name.find(' ');
        if (trim_at != std::string::npos) name.resize(trim_at);
        const uint64_t section_size_u64 = read_u64_le(data + cursor + 8);
        cursor += 16;
        if (section_size_u64 > static_cast<uint64_t>(end - cursor)) return false;
        const size_t section_size = static_cast<size_t>(section_size_u64);
        sections.push_back({name, cursor, section_size});
        cursor += section_size;
    }
    return cursor == end;
}

const SectionRange *find_unique_section(
    const std::vector<SectionRange> &sections, std::string_view name) {
    const SectionRange *match = nullptr;
    for (const SectionRange &section : sections) {
        if (section.name != name) continue;
        if (match) return nullptr;
        match = &section;
    }
    return match;
}

struct ContainerSections {
    std::vector<SectionRange> top;
    std::vector<SectionRange> header;
    std::vector<SectionRange> stream;
    size_t header_offset = 0;
    size_t stream_offset = 0;
};

bool read_container_sections(const uint8_t *data, size_t size,
    ContainerSections &sections) {
    if (!read_sections(data, 0x40, size, sections.top)) return false;
    const auto *header = find_unique_section(sections.top, "Header");
    const auto *stream = find_unique_section(sections.top, "Stream");
    if (!header || !stream) return false;
    sections.header_offset = header->offset;
    sections.stream_offset = stream->offset;
    return read_sections(data, header->offset, header->offset + header->size, sections.header)
        && read_sections(data, stream->offset, stream->offset + stream->size, sections.stream);
}

// The pinned arc_unpacker starts its nested SectionReaders at Header/Stream
// payload offsets, but each scans to EOF, including later top-level siblings.
// Bounded child tables plus the already-validated suffix are exactly what
// those readers traverse. Reject consumed records outside their parent and
// charge every visited section, including suffix records that are skipped.
bool validate_native_section_scope(const ContainerSections &sections,
    size_t begin, size_t child_count, std::initializer_list<std::string_view> consumed,
    size_t &scanned_count) {
    scanned_count = child_count;
    for (const SectionRange &section : sections.top) {
        if (section.offset <= begin) continue;
        if (++scanned_count > kMaxSectionCount
            || std::find(consumed.begin(), consumed.end(), section.name) != consumed.end())
            return false;
    }
    return true;
}

int64_t read_s32_le(const uint8_t *data) {
    const uint32_t bits = read_u32_le(data);
    return bits <= static_cast<uint32_t>(std::numeric_limits<int32_t>::max())
        ? static_cast<int64_t>(bits) : static_cast<int64_t>(bits) - (int64_t{1} << 32);
}

bool validate_eri_shape(const uint8_t *data, size_t size, const char *&error,
    ErrorCode &error_code, detail::EriReadPlan &plan) {
    ContainerSections sections;
    size_t scanned_count = 0;
    if (!read_container_sections(data, size, sections)
        || !validate_native_section_scope(sections, sections.header_offset,
            sections.header.size(), {"ImageInf", "descript"}, scanned_count)
        || !validate_native_section_scope(sections, sections.stream_offset,
            sections.stream.size(), {"ImageFrm", "DiffeFrm"}, scanned_count)) {
        error = "ERI section table is malformed or extends outside its decoder scope.";
        return false;
    }
    const SectionRange *image_info = find_unique_section(sections.header, "ImageInf");
    // The pinned decoder unconditionally reads all 68 bytes, even though
    // the wrapper needs only a subset for preflight.
    if (!image_info || image_info->size < 68) {
        error = "ERI ImageInf section is missing, duplicate, or truncated.";
        return false;
    }
    const size_t description_count = std::count_if(sections.header.begin(), sections.header.end(),
        [](const SectionRange &section) { return section.name == "descript"; });
    if (description_count > 1) {
        error = "ERI has duplicate description sections.";
        return false;
    }
    const auto *description = find_unique_section(sections.header, "descript");
    if (description && description->size > 1024U * 1024U) {
        error = "ERI description exceeds its metadata limit.";
        return false;
    }

    const auto *info = data + image_info->offset;
    const int64_t width_signed = read_s32_le(info + 16);
    const int64_t height_signed = read_s32_le(info + 20);
    const uint64_t width = width_signed < 0 ? -width_signed : width_signed;
    const uint64_t height = height_signed < 0 ? -height_signed : height_signed;
    if (width == 0 || height == 0 || width > 16384 || height > 16384) {
        error = "ERI dimensions are outside supported bounds.";
        return false;
    }

    size_t frame_count = 0;
    bool has_delta = false;
    const SectionRange *first_frame = nullptr;
    for (const SectionRange &section : sections.stream) {
        const bool differential = section.name == "DiffeFrm";
        if (section.name != "ImageFrm" && !differential) continue;
        if (section.size < 5) {
            error = "ERI image frame section is truncated.";
            return false;
        }
        has_delta |= differential;
        if (!first_frame) first_frame = &section;
        ++frame_count;
    }
    const uint64_t pixels = width * height;
    if (frame_count == 0 || frame_count > (kMaxCodecOutputBytes / 4) / pixels) {
        error = "ERI has no image frames or would exceed the output limit.";
        return false;
    }

    const uint32_t format = read_u32_le(info + 12);
    const uint32_t format_type = format & 0x00ffffffU;
    const uint32_t format_flags = format >> 24;
    const uint32_t bit_depth = read_u32_le(info + 24);
    const uint32_t degree = read_u32_le(info + 52);
    constexpr uint32_t kDct = 1;
    if (read_u32_le(info + 4) == kDct) {
        const auto chroma = static_cast<MeiChromaSampling>(read_u32_le(info + 32));
        static constexpr uint8_t kIntraPacket[] = {0x28, 0, 1, 8};
        const bool independent = (!description || description->size == 0)
            && sections.stream.size() == 1 && frame_count == 1 && !has_delta;
        // The vendor authors standalone DCT with the Gamma declaration, but
        // its 0x28 intra payload uses exactly the same ERINA grammar as MEI.
        // Qualify an opaque, top-down still; no differential/blending,
        // alpha, filtering, lapped transform, or external image reference.
        if (std::memcmp(data, kEriSignature, sizeof(kEriSignature) - 1) != 0
            || read_u32_le(info) != 0x00020300 || read_u32_le(info + 8) != 0xffffffff
            || format != 1 || bit_depth != 32 || degree != 3
            || width_signed <= 0 || height_signed >= 0
            || read_u32_le(info + 28) != 0
            || read_u64_le(info + 36) != 0 || read_u64_le(info + 44) != 0
            || read_u32_le(info + 56) != 0
            || read_u32_le(info + 60) != 0 || read_u32_le(info + 64) != 0
            || mei_blocks_per_macroblock(chroma) == 0 || !independent
            || std::memcmp(data + first_frame->offset, kIntraPacket, sizeof(kIntraPacket)) != 0) {
            error_code = ErrorCode::unsupported;
            error = "Unsupported ERI DCT still (expected one top-down RGB32 ERINA intra frame, 4:1:1 or 4:4:4).";
            return false;
        }
        // The frame kernel includes its own live estimate. Also charge the
        // entire original container and the caller's output surface; padding
        // the rectangle to macroblocks covers coefficients and staging.
        // Six 4-byte frame stages, four copies of the worst-case three
        // coefficient bytes, one 4-byte output, and room for small tables.
        constexpr uint64_t kBytesPerPaddedPixel = 6 * 4 + 4 * 3 + 4 + 8;
        const uint64_t padded_pixels = ((width + 15) / 16) * ((height + 15) / 16) * 256;
        const uint64_t dct_working_set_bytes = size + kBytesPerPaddedPixel * padded_pixels;
        if (dct_working_set_bytes > kMaxMeiWorkingSetBytes) {
            error_code = ErrorCode::exhausted;
            error = "ERI DCT still would exceed the native working-set budget.";
            return false;
        }
        plan.shape = {static_cast<size_t>(width), static_cast<size_t>(height)};
        plan.dct_frame_offset = first_frame->offset;
        plan.dct_frame_size = first_frame->size;
        plan.chroma = chroma;
        plan.dct_working_set_bytes = dct_working_set_bytes;
        return true;
    }
    if ((format_type != 1 && format_type != 2) || format_flags > 0x1f || degree == 0 || degree > 14) {
        error = "ERI pixel format or blocking degree is outside supported bounds.";
        return false;
    }
    // Matches get_channel_count() and the first allocations in the pinned
    // ERI lossless decoder. Check padded (not merely visible) bytes and the
    // per-block permutation, sample buffers, and predictor row/column state.
    const uint64_t channels = format_type == 2 || bit_depth <= 8 ? 1 : (format_flags & 4U ? 4 : 3);
    const uint64_t side = uint64_t{1} << degree;
    const uint64_t padded_width = ((width + side - 1) / side) * side;
    const uint64_t padded_height = ((height + side - 1) / side) * side;
    const uint64_t block_samples = side * side * channels;
    const uint64_t scratch = block_samples * (4 * sizeof(int) + 2)
        + (padded_width + padded_height) * channels;
    if (padded_width * padded_height * channels > kMaxCodecOutputBytes
        || scratch > kMaxCodecOutputBytes) {
        error = "ERI padded image or block scratch exceeds its decode limit.";
        return false;
    }

    plan.shape.width = static_cast<size_t>(width);
    plan.shape.height = static_cast<size_t>(height * frame_count);
    plan.lossless_padded_bytes = padded_width * padded_height * channels;
    plan.lossless_scratch_bytes = scratch;
    const auto *file_header = find_unique_section(sections.header, "FileHdr");
    const bool qualified_gamma = sections.top.size() == 2
        && sections.header.size() == (description ? 3U : 2U)
        && (!description || description->size <= 4096) && image_info->size == 68
        && file_header && file_header->size == 20
        && std::memcmp(data, kEriSignature, sizeof(kEriSignature) - 1) == 0
        && read_u32_le(info) == 0x00020100U
        && read_u32_le(info + 4) == 0x03020000U // lossless
        && read_u32_le(info + 8) == 0xffffffffU // Gamma
        && width_signed > 0 && degree == 3
        && read_u32_le(info + 28) == 0 && read_u32_le(info + 32) == 0
        && read_u64_le(info + 36) == 0 && read_u64_le(info + 44) == 0
        && read_u32_le(info + 56) == 0 && read_u32_le(info + 60) == 0
        && read_u32_le(info + 64) == 0;
    const uint8_t components = format == 1 && bit_depth == 24 ? 3
        : format == 0x04000001U && bit_depth == 32 ? 4 : 0;
    if (has_delta) {
        if (!qualified_gamma || (description && description->size != 0) || components == 0
            || first_frame->name != "ImageFrm" || frame_count > 4096
            || frame_count != sections.stream.size()
            || read_u32_le(data + file_header->offset) != 0x00020100U
            || read_u32_le(data + file_header->offset + 4) != 1
            || read_u32_le(data + file_header->offset + 12) != frame_count) {
            error_code = ErrorCode::unsupported;
            error = "Unsupported lossless ERI animation chain.";
            return false;
        }
        plan.chain.reserve(frame_count);
        size_t largest_packet = 0;
        for (const auto &section : sections.stream) {
            if (read_u32_le(data + section.offset) != 1) {
                error_code = ErrorCode::unsupported;
                error = "Unsupported lossless ERI animation packet.";
                return false;
            }
            largest_packet = std::max(largest_packet, section.size);
            plan.chain.push_back({section.offset, section.size, section.name == "DiffeFrm"});
        }
        const uint64_t working_set = size + 2ULL * largest_packet + 4 * pixels * frame_count
            + 2 * plan.lossless_padded_bytes + plan.lossless_scratch_bytes
            + frame_count * sizeof(detail::EriChainPacket);
        if (working_set > kMaxMeiWorkingSetBytes) {
            error_code = ErrorCode::exhausted;
            error = "ERI animation chain exceeds the working-set limit.";
            return false;
        }
        plan.chain_frame_height = static_cast<size_t>(height);
        plan.chain_components = components;
        plan.chain_bottom_up = height_signed > 0;
    } else if (qualified_gamma && height_signed < 0
        && read_u32_le(data + file_header->offset + 12) == 1
        && frame_count == 1 && sections.stream.size() == 1
        && read_u32_le(data + first_frame->offset) == 1) {
        plan.explicit_reference_components = components;
    }
    return true;
}

bool validate_mio_size(const uint8_t *data, const ContainerSections &sections,
    const char *&error, MioDecodeEstimate &estimate) {
    size_t header_scan_count = 0, stream_scan_count = 0;
    if (!validate_native_section_scope(sections, sections.header_offset,
        sections.header.size(), {"SoundInf"}, header_scan_count)
        || !validate_native_section_scope(sections, sections.stream_offset,
        sections.stream.size(), {"SoundStm"}, stream_scan_count)) {
        error = "MIO section table extends outside its decoder scope.";
        return false;
    }
    const SectionRange *sound_info_entry = find_unique_section(sections.header, "SoundInf");
    if (!sound_info_entry || sound_info_entry->size < 40) {
        error = "MIO SoundInf section is missing, duplicate, or truncated.";
        return false;
    }
    const SectionRange &sound_info = *sound_info_entry;
    const uint32_t channels = read_u32_le(data + sound_info.offset + 12);
    const uint32_t sample_rate = read_u32_le(data + sound_info.offset + 16);
    const uint32_t header_samples = read_u32_le(data + sound_info.offset + 28);
    const uint32_t bits_per_sample = read_u32_le(data + sound_info.offset + 36);
    const uint32_t transformation = read_u32_le(data + sound_info.offset + 4);
    const uint32_t architecture = read_u32_le(data + sound_info.offset + 8);
    const uint32_t subband_degree = read_u32_le(data + sound_info.offset + 24);
    const uint32_t lapped_degree = read_u32_le(data + sound_info.offset + 32);
    const bool lossless = transformation == 0x03020000U;
    const bool lossy = transformation == 0x00000005U || transformation == 0x00000105U;
    if (channels == 0 || channels > 8 || sample_rate < 8000 || sample_rate > 384000
        || (!lossless && !lossy)
        || (lossless && (bits_per_sample != 8 && bits_per_sample != 16))
        || (lossless && bits_per_sample == 8 && (channels > 2 || architecture != 0xfffffffcU))
        || (lossy && bits_per_sample != 16)
        || (lossy && (subband_degree < 8 || subband_degree > 11 || lapped_degree != 1))) {
        error = "MIO audio format fields are outside supported bounds.";
        return false;
    }
    // Lossless PCM8 is unsigned and exactly one byte per sample. Lossy
    // signed PCM16 chunks pad the decoder's allocation to a subband boundary.
    const uint64_t pcm_bytes_per_sample = bits_per_sample / 8;
    estimate.pcm_bytes_per_sample = static_cast<uint32_t>(pcm_bytes_per_sample);
    const uint64_t block_width = lossless ? 1ULL : (1ULL << subband_degree);
    uint64_t total_samples = 0;
    uint64_t declared_samples = 0;
    uint64_t compressed_chunk_bytes = 0;
    uint64_t max_decoded_chunk_bytes = 0;
    uint64_t max_compressed_chunk_bytes = 0;
    uint64_t chunk_count = 0;
    for (const SectionRange &section : sections.stream) {
        if (section.name != "SoundStm") continue;
        if (section.size < 8) {
            error = "MIO SoundStm chunk is truncated.";
            return false;
        }
        const uint64_t chunk_samples = read_u32_le(data + section.offset + 4);
        const uint64_t padded_samples = ((chunk_samples + block_width - 1) / block_width) * block_width;
        const uint64_t chunk_pcm_bytes = padded_samples * channels * pcm_bytes_per_sample;
        if (padded_samples > std::numeric_limits<uint64_t>::max() - total_samples) {
            error = "Decoded MIO audio sample count overflows.";
            return false;
        }
        if (section.size - 8 > std::numeric_limits<uint64_t>::max() - compressed_chunk_bytes) {
            error = "Decoded MIO compressed chunk size overflows.";
            return false;
        }
        total_samples += padded_samples;
        compressed_chunk_bytes += section.size - 8;
        max_decoded_chunk_bytes = std::max(max_decoded_chunk_bytes, chunk_pcm_bytes);
        max_compressed_chunk_bytes = std::max<uint64_t>(max_compressed_chunk_bytes, section.size - 8);
        ++chunk_count;
        if (total_samples > kMaxCodecOutputBytes / channels / pcm_bytes_per_sample) {
            error = "Decoded MIO audio would exceed the output limit.";
            return false;
        }
        declared_samples += chunk_samples;
        estimate.pcm_ranges.push_back({
            static_cast<size_t>(chunk_samples * channels * pcm_bytes_per_sample),
            static_cast<size_t>(chunk_pcm_bytes),
            section.offset + 8,
            section.size - 8,
            static_cast<std::uint32_t>(chunk_samples),
            data[section.offset],
            data[section.offset + 1] != 0,
        });
    }
    if (total_samples == 0 || header_samples == 0) {
        error = "MIO contains no samples.";
        return false;
    }
    if (declared_samples != header_samples) {
        error = "MIO SoundStm sample totals disagree with SoundInf.";
        return false;
    }
    estimate.sound_info_offset = sound_info.offset;
    estimate.decoded_audio_bytes = total_samples * channels * pcm_bytes_per_sample;
    estimate.declared_audio_bytes = declared_samples * channels * pcm_bytes_per_sample;
    estimate.compressed_chunk_bytes = compressed_chunk_bytes;
    estimate.max_decoded_chunk_bytes = max_decoded_chunk_bytes;
    estimate.max_compressed_chunk_bytes = max_compressed_chunk_bytes;
    estimate.chunk_count = chunk_count;
    estimate.outer_section_count = sections.top.size();
    estimate.max_nested_section_count = std::max(header_scan_count, stream_scan_count);
    estimate.transformation = transformation;
    estimate.subband_degree = subband_degree;
    return true;
}

enum class MeiIndexProfile {
    dct,
#if defined(YZK_CODEC_LOT_REFERENCE)
    lot_mixed_research,
#endif
#if defined(YZK_CODEC_LOT_CORE_API)
    lot_guarded_core,
#endif
#if defined(YZK_CODEC_LOT_NATIVE_PREVIEW)
    native_preview,
#endif
};

bool validate_mei_size(
    const uint8_t *data,
    size_t size,
    const char *&error,
    size_t &width,
    size_t &height,
    std::vector<MeiFrameRecord> &frame_records,
    MeiChromaSampling &chroma,
    bool &video_has_alpha,
    [[maybe_unused]] MeiVideoProfile &video_profile,
    uint32_t &declared_frames,
    uint32_t &duration_ms,
    uint32_t &declared_samples,
    uint32_t &channels,
    uint32_t &sample_rate,
    uint32_t &bits_per_sample,
    MioDecodeEstimate &audio_estimate,
    uint64_t &metadata_estimate_bytes,
    [[maybe_unused]] MeiIndexProfile profile) {
    static constexpr uint8_t prefix[] = {'E','n','t','i','s',0x1a,0,0};
    static constexpr char title[] = "Moving Entis Image";
    if (!data || size < 64 || std::memcmp(data, prefix, sizeof(prefix)) != 0
        || std::memcmp(data + 16, title, sizeof(title) - 1) != 0) {
        error = "Input is not an Entis MEI movie.";
        return false;
    }
    ContainerSections sections;
    if (!read_container_sections(data, size, sections)) {
        error = "MEI section table is malformed or incomplete.";
        return false;
    }
    const auto *file_info = find_unique_section(sections.header, "FileHdr");
    const auto *image_info = find_unique_section(sections.header, "ImageInf");
    if (!file_info || !image_info || file_info->size < 20 || image_info->size < 68) {
        error = "MEI FileHdr or ImageInf metadata is missing, duplicate, or truncated.";
        return false;
    }
    // The official writer omits SoundInf and all sound chunks on video-only
    // movies. Its FileHdr EFH_CONTAIN_WAVE bit remains clear in that case.
    constexpr uint32_t kContainsWave = 0x100;
    const size_t sound_headers = std::count_if(sections.header.begin(), sections.header.end(),
        [](const SectionRange &section) { return section.name == "SoundInf"; });
    const auto *sound_info = find_unique_section(sections.header, "SoundInf");
    if (sound_headers > 1 || (sound_info && sound_info->size < 40)) {
        error = "MEI SoundInf metadata is duplicate or truncated.";
        return false;
    }
    if (!sound_info
        && ((read_u32_le(data + file_info->offset + 4) & kContainsWave) != 0
            || std::any_of(sections.stream.begin(), sections.stream.end(),
                [](const SectionRange &section) { return section.name == "SoundStm"; }))) {
        error = "MEI declares audio but has no SoundInf metadata.";
        return false;
    }
    const uint8_t *image = data + image_info->offset;
    // Qualify the 8x8 DCT layouts independently. For 0x28
    // frames, Entis declares Gamma in ImageInf even though the frame
    // uses ERINA for its coefficients.
    // The actual frame entropy format is checked separately.
    constexpr uint32_t kDctEri = 1;
    constexpr uint32_t kRunLengthGamma = 0xffffffffU;
    constexpr uint32_t kRgbImage = 1;
    constexpr uint32_t kRgbaImage = 0x04000001;
    constexpr uint32_t kDctBlockDegree = 3;
    const uint32_t format = read_u32_le(image + 12);
    const uint32_t bits_per_pixel = read_u32_le(image + 24);
    video_has_alpha = format == kRgbaImage;
    chroma = static_cast<MeiChromaSampling>(read_u32_le(image + 32));
    uint32_t transformation = kDctEri;
#if defined(YZK_CODEC_LOT_REFERENCE) || defined(YZK_CODEC_LOT_CORE_API)
    constexpr uint32_t kLotEri = 5;
    bool lot_research = profile != MeiIndexProfile::dct;
#if defined(YZK_CODEC_LOT_NATIVE_PREVIEW)
    if (profile == MeiIndexProfile::native_preview) {
        lot_research = read_u32_le(image + 4) == kLotEri;
        if (lot_research && size > lot::LotMovie::kMaxEncodedBytes) {
            error = "Guarded LOT source exceeds its encoded bound.";
            return false;
        }
    }
#endif
    if (lot_research) {
        transformation = kLotEri;
        video_profile = MeiVideoProfile::lapped_intra;
        if ((format != kRgbImage && format != kRgbaImage) || bits_per_pixel != 32) {
            error = "LOT research requires RGB32 or RGBA32.";
            return false;
        }
        if (sound_info) {
            const auto *audio = data + sound_info->offset;
            constexpr uint32_t kLosslessEri = 0x03020000;
            constexpr uint32_t kRunLengthHuffman = 0xfffffffc;
            if ((read_u32_le(data + file_info->offset + 4) & kContainsWave) == 0
                || read_u32_le(audio + 4) != kLosslessEri
                || read_u32_le(audio + 8) != kRunLengthHuffman
                || read_u32_le(audio + 12) != 1 || read_u32_le(audio + 28) > 65536
                || read_u32_le(audio + 36) != 16) {
                error = "LOT research qualifies only a bounded lossless Huffman PCM16 mono soundtrack.";
                return false;
            }
        }
    }
#endif
    if (read_u32_le(image + 4) != transformation || read_u32_le(image + 8) != kRunLengthGamma
        || (format != kRgbImage && format != kRgbaImage)
        || (video_has_alpha ? bits_per_pixel != 32 : (bits_per_pixel != 24 && bits_per_pixel != 32))
        || mei_blocks_per_macroblock(chroma, video_has_alpha) == 0 || read_u32_le(image + 52) != kDctBlockDegree) {
        error = "MEI image uses an unsupported profile (expected legacy 8x8 DCT RGB/RGBA 4:1:1 or 4:4:4).";
        return false;
    }
    const int64_t width_signed = read_s32_le(image + 16);
    const int64_t height_signed = read_s32_le(image + 20);
    if (width_signed == 0 || height_signed == 0) {
        error = "MEI image dimensions are invalid.";
        return false;
    }
    width = static_cast<size_t>(width_signed < 0 ? -width_signed : width_signed);
    height = static_cast<size_t>(height_signed < 0 ? -height_signed : height_signed);
    if (width > 16384 || height > 16384 || width > kMaxCodecOutputBytes / 4 / height) {
        error = "MEI image dimensions exceed supported bounds.";
        return false;
    }
#if defined(YZK_CODEC_LOT_REFERENCE) || defined(YZK_CODEC_LOT_CORE_API)
    if (lot_research && (width_signed <= 0 || height_signed >= 0 || width > 1024 || height > 1024)) {
        error = "LOT research requires a bounded, top-down canvas.";
        return false;
    }
#endif
#if defined(YZK_CODEC_LOT_CORE_API)
    const bool guarded_lot = profile == MeiIndexProfile::lot_guarded_core
#if defined(YZK_CODEC_LOT_NATIVE_PREVIEW)
        || (profile == MeiIndexProfile::native_preview && lot_research)
#endif
        ;
    if (guarded_lot
        && (!lot::LotMovie::admits_canvas(width, height)
            || (sound_info && read_u32_le(data + sound_info->offset + 16) != 32000))) {
        error = "Guarded LOT requires a qualified RGB/RGBA canvas up to 1024×1024 and optional mono 32 kHz PCM16.";
        return false;
    }
#endif
    duration_ms = read_u32_le(data + file_info->offset + 16);
    declared_frames = read_u32_le(data + file_info->offset + 12);
    if (sound_info) {
        channels = read_u32_le(data + sound_info->offset + 12);
        sample_rate = read_u32_le(data + sound_info->offset + 16);
        declared_samples = read_u32_le(data + sound_info->offset + 28);
        bits_per_sample = read_u32_le(data + sound_info->offset + 36);
        if (declared_samples == 0 || channels == 0
            || (bits_per_sample != 8 && bits_per_sample != 16 && bits_per_sample != 24 && bits_per_sample != 32)
            || declared_samples > kMaxCodecOutputBytes / channels / (bits_per_sample / 8)) {
            error = "MEI declares invalid audio parameters.";
            return false;
        }
        if (!validate_mio_size(data, sections, error, audio_estimate)) return false;
    }
    frame_records.clear();
    for (const SectionRange &section : sections.stream) {
        if (section.name != "ImageFrm" && section.name != "DiffeFrm") continue;
        if (section.size < 4) {
            error = "MEI image frame header is truncated.";
            return false;
        }
        const uint8_t *frame = data + section.offset;
        if (frame[0] != 0x28 || frame[3] != 8) {
            error = "MEI frame uses an unsupported ERI frame header.";
            return false;
        }
        MeiFrameRecord record;
        record.record_type = section.name;
        record.offset = section.offset;
        record.payload_size = section.size;
        record.eri_version = frame[0];
        record.operation_flags = frame[1];
        record.encode_type = frame[2];
        record.bit_count = frame[3];
        record.chroma = chroma;
        record.video_has_alpha = video_has_alpha;
        record.profile = video_profile;
        record.picture_type = section.name == "ImageFrm"
            ? 'I' : ((frame[1] & 0x02) != 0 ? 'B' : 'P');
#if defined(YZK_CODEC_LOT_REFERENCE) || defined(YZK_CODEC_LOT_CORE_API)
        if (lot_research && (record.payload_size > 2U * 1024U * 1024U
            || (record.picture_type == 'I'
                ? record.encode_type != 0 || record.operation_flags != 4
                : record.encode_type != 1 || (record.operation_flags != 5 && record.operation_flags != 7)))) {
            error = "LOT research requires LOT anchors and ordinary DCT delta packets.";
            return false;
        }
#endif
        frame_records.push_back(std::move(record));
    }
    if (frame_records.empty() || frame_records.size() > kMaxSectionCount || declared_frames == 0
        || declared_frames > kMaxSectionCount) {
        error = "MEI has no frames or an invalid declared frame count.";
        return false;
    }
#if defined(YZK_CODEC_LOT_REFERENCE) || defined(YZK_CODEC_LOT_CORE_API)
    if (lot_research && (frame_records.front().picture_type != 'I'
        || frame_records.back().picture_type == 'B')) {
        error = "LOT research requires an initial anchor and no unresolved trailing B pictures.";
        return false;
    }
#endif
    // The three bounded parser tables are destroyed after indexing. The
    // persistent index keeps frame records and decoded audio chunk ranges.
    metadata_estimate_bytes = static_cast<uint64_t>(frame_records.capacity()) * sizeof(MeiFrameRecord)
        + static_cast<uint64_t>(audio_estimate.pcm_ranges.capacity()) * sizeof(MioChunkPcmRange);
    return true;
}

} // namespace

Result<detail::EriReadPlan> detail::inspect_eri_read_plan(ByteView input) noexcept try {
    if (!input.data || input.size < 64 || input.size > kMaxCodecInputBytes)
        return {{}, {ErrorCode::invalid_input, "ERI input size is outside the supported bounds."}};
    EriReadPlan plan;
    const char *error = nullptr;
    ErrorCode error_code = ErrorCode::invalid_input;
    if (!validate_eri_shape(input.data, input.size, error, error_code, plan))
        return {{}, {error_code, error}};
    return {std::move(plan), {}};
} catch (const std::bad_alloc &) {
    return {{}, {ErrorCode::allocation_failure, "Cannot allocate the ERI section table."}};
} catch (...) {
    return {{}, {ErrorCode::internal_error, "Unknown native ERI section parsing error."}};
}

Result<EriDecodeShape> inspect_eri(ByteView input) noexcept {
    const auto result = detail::inspect_eri_read_plan(input);
    return {result.value.shape, result.status};
}

Result<MioDecodeEstimate> inspect_mio(ByteView input) noexcept try {
    if (!input.data || input.size < 64 || input.size > kMaxCodecInputBytes)
        return {{}, {ErrorCode::invalid_input, "MIO input size is outside the supported bounds."}};
    ContainerSections sections;
    if (!read_container_sections(input.data, input.size, sections))
        return {{}, {ErrorCode::invalid_input, "MIO section table is malformed or incomplete."}};
    MioDecodeEstimate estimate;
    const char *error = nullptr;
    if (!validate_mio_size(input.data, sections, error, estimate))
        return {{}, {ErrorCode::invalid_input, error}};
    return {std::move(estimate), {}};
} catch (const std::bad_alloc &) {
    return {{}, {ErrorCode::allocation_failure, "Cannot allocate the MIO section table."}};
} catch (...) {
    return {{}, {ErrorCode::internal_error, "Unknown native MIO section parsing error."}};
}

namespace {

Result<MeiIndexMetadata> inspect_mei_profile(ByteView input, MeiIndexProfile profile) noexcept try {
    if (!input.data || input.size < 64 || input.size > kMaxCodecInputBytes)
        return {{}, {ErrorCode::invalid_input, "MEI input size is outside the supported bounds."}};
    MeiIndexMetadata index;
    const char *error = nullptr;
    if (!validate_mei_size(input.data, input.size, error, index.width, index.height, index.frames, index.chroma, index.video_has_alpha,
            index.profile, index.declared_frames, index.duration_ms, index.declared_samples, index.channels,
            index.sample_rate, index.bits_per_sample, index.audio_estimate,
            index.metadata_estimate_bytes, profile))
        return {{}, {ErrorCode::invalid_input, error}};
    return {std::move(index), {}};
} catch (const std::bad_alloc &) {
    return {{}, {ErrorCode::allocation_failure, "Cannot allocate the MEI index."}};
} catch (...) {
    return {{}, {ErrorCode::internal_error, "Unknown native MEI section parsing error."}};
}

} // namespace

Result<MeiIndexMetadata> inspect_mei(ByteView input) noexcept {
    return inspect_mei_profile(input, MeiIndexProfile::dct);
}

#if defined(YZK_CODEC_LOT_NATIVE_PREVIEW)
Result<MeiIndexMetadata> detail::inspect_mei_native_preview(ByteView input) noexcept try {
    auto result = inspect_mei_profile(input, MeiIndexProfile::native_preview);
    if (!result || result.value.profile != MeiVideoProfile::lapped_intra)
        return result;
    const auto &index = result.value;
    if (index.duration_ms == 0 || index.declared_frames != index.frames.size())
        return {{}, {ErrorCode::unsupported, "Guarded LOT preview requires a complete timed frame index."}};
    const auto quote = lot::detail::quote_for_owned_index(input.size, input.size, index);
    if (quote.peak_bytes > lot::LotMovie::kMaxWorkingBytes)
        return {{}, {ErrorCode::exhausted, "Guarded LOT movie exceeds its decode reservation."}};
    return result;
} catch (const std::bad_alloc &) {
    return {{}, {ErrorCode::allocation_failure, "Cannot allocate the guarded LOT preview index."}};
} catch (...) {
    return {{}, {ErrorCode::internal_error, "Cannot read guarded LOT preview bounds."}};
}
#endif

#if defined(YZK_CODEC_LOT_REFERENCE)
namespace research {

Result<MeiIndexMetadata> inspect_lot_mixed_movie(ByteView input) noexcept {
    if (input.size > 2U * 1024U * 1024U)
        return {{}, {ErrorCode::exhausted, "LOT movie exceeds the research input cap."}};
    return inspect_mei_profile(input, MeiIndexProfile::lot_mixed_research);
}

} // namespace research
#endif

#if defined(YZK_CODEC_LOT_CORE_API)
namespace lot::detail {

Result<MeiIndexMetadata> inspect_guarded_lot(ByteView input) noexcept {
    if (input.size > LotMovie::kMaxEncodedBytes)
        return {{}, {ErrorCode::exhausted, "Guarded LOT movie exceeds the input cap."}};
    return inspect_mei_profile(input, MeiIndexProfile::lot_guarded_core);
}

} // namespace lot::detail
#endif

} // namespace yzk::codec
