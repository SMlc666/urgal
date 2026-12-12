// SPDX-License-Identifier: GPL-3.0-or-later
#include "lot_movie.h"
#include "codec_limits.h"
#include "mei_audio.h"
#include "research/lot_playback.h"

#include <algorithm>
#include <new>
#include <utility>

namespace yzk::codec::lot {
namespace detail {
Result<MeiIndexMetadata> inspect_guarded_lot(ByteView source) noexcept;
}
namespace {

ByteView view(const std::vector<std::uint8_t> &data) noexcept {
    return {data.data(), data.size()};
}

std::uint64_t parser_scratch(std::size_t source) noexcept {
    // Outer/header/stream records are disjoint 16-byte headers. Budget a
    // generous 256 bytes per possible record for vector growth, strings,
    // index publication and simultaneously retained audio range metadata.
    const auto records = std::min(source / 16, 3 * kMaxSectionCount);
    return std::uint64_t{records} * 256 + 64 * 1024;
}

} // namespace

MemoryQuote detail::quote_for_owned_index(std::size_t source_size, std::size_t source_capacity,
                      const MeiIndexMetadata &index) {
    MemoryQuote q;
    q.source_bytes = source_capacity;
    q.index_bytes = index.metadata_estimate_bytes;
    q.surface_bytes = std::uint64_t{index.width} * index.height * 4;
    q.parser_peak_bytes = q.source_bytes + parser_scratch(source_size);

    // For the lapped path, coefficients have one extra macroblock along
    // each axis. The runtime core does not keep the signed witness trace.
    const auto columns = (index.width + 15) / 16 + 1;
    const auto rows = (index.height + 15) / 16 + 1;
    const auto subblocks = mei_blocks_per_macroblock(index.chroma, index.video_has_alpha);
    const auto lapped_coefficients = std::uint64_t{columns} * rows * subblocks * 64;
    const auto overlap_bytes = std::uint64_t{columns + 1} * (index.video_has_alpha ? 8 : 6) * 32 * sizeof(std::int16_t);
    const auto operations = std::uint64_t{columns} * rows * 2;
    // Include entropy/work arrays, retained initial RGB3 output, three
    // RGBA surfaces for display/reference/filter, and constant buffers.
    const auto lapped_scratch = lapped_coefficients + overlap_bytes + operations
        + 4 * q.surface_bytes + 64 * 1024;
    q.lapped_picture_peak_bytes = q.source_bytes + q.index_bytes + lapped_scratch;
    q.dct_picture_peak_bytes = estimate_mei_frame_working_set(q.source_bytes,
        index, q.surface_bytes, q.surface_bytes);
    q.pcm_peak_bytes = index.has_audio()
        ? estimate_mei_open_working_set(q.source_bytes, index) : q.source_bytes + q.index_bytes;
    q.peak_bytes = std::max({q.parser_peak_bytes, q.lapped_picture_peak_bytes,
        q.dct_picture_peak_bytes, q.pcm_peak_bytes});
    return q;
}

Result<LotMovie> LotMovie::open(ByteView input, std::uint64_t working_limit) noexcept try {
    if (!input.data || input.size < 64)
        return {{}, {ErrorCode::invalid_input, "Guarded LOT requires a complete movie source."}};
    if (input.size > kMaxEncodedBytes || working_limit > kMaxWorkingBytes
        || input.size + parser_scratch(input.size) > working_limit)
        return {{}, {ErrorCode::exhausted, "Guarded LOT movie exceeds its input or parser budget."}};

    LotMovie movie;
    movie.source_.assign(input.data, input.data + input.size);
    if (movie.source_.capacity() + parser_scratch(input.size) > working_limit)
        return {{}, {ErrorCode::exhausted, "Guarded LOT snapshot exceeds its parser budget."}};
    auto index = detail::inspect_guarded_lot(view(movie.source_));
    if (!index) return {{}, index.status};
    movie.quote_ = detail::quote_for_owned_index(
        movie.source_.size(), movie.source_.capacity(), index.value);
    if (movie.quote_.peak_bytes > working_limit)
        return {{}, {ErrorCode::exhausted, "Guarded LOT movie exceeds its decode reservation."}};
    movie.index_ = std::move(index.value);
    return {std::move(movie), {}};
} catch (const std::bad_alloc &) {
    return {{}, {ErrorCode::allocation_failure, "Cannot allocate the guarded LOT snapshot."}};
} catch (...) {
    return {{}, {ErrorCode::internal_error, "Unknown guarded LOT open error."}};
}

Result<PacketTransform> LotMovie::transform_at(std::size_t i) const noexcept {
    if (source_.empty() || i >= index_.frames.size())
        return {{}, {ErrorCode::invalid_input, "Guarded LOT frame index is outside the snapshot."}};
    return {index_.frames[i].encode_type == 0 ? PacketTransform::lapped_intra
        : PacketTransform::ordinary_dct, {}};
}

Result<Picture> LotMovie::decode(std::size_t i, FilterMode filter,
    ByteView previous, ByteView next) const noexcept {
    if (source_.empty() || i >= index_.frames.size())
        return {{}, {ErrorCode::invalid_input, "Guarded LOT frame index is outside the snapshot."}};
    const auto &record = index_.frames[i];
    if ((record.picture_type == 'I' && (previous.size || next.size))
        || (record.picture_type == 'P' && next.size))
        return {{}, {ErrorCode::invalid_input, "Guarded LOT supplied unrelated predictors."}};
    auto picture = research::decode_lot_mixed_picture({source_.data() + record.offset, record.payload_size},
        index_.width, index_.height, record, previous, next, static_cast<std::uint32_t>(filter));
    if (!picture) return {{}, picture.status};
    return {{std::move(picture.value.rgba), std::move(picture.value.reference_rgba)}, {}};
}

Status LotMovie::read_pcm(AllocateOutput output) const noexcept {
    if (source_.empty() || !output.call)
        return {ErrorCode::invalid_input, "Guarded LOT requires an initialized source and PCM sink."};
    return yzk::codec::detail::decode_mei_audio_preflighted(view(source_), index_, output);
}

} // namespace yzk::codec::lot
