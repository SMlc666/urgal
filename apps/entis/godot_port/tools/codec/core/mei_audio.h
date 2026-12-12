// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "container.h"
#include "output_sink.h"

namespace yzk::codec {

// These estimators use metadata from inspect_mei(), not arbitrary fields.
// They include conservative working buffers and bytes already owned by
// the caller; do not treat them as measurements of live process memory.
std::uint64_t estimate_mei_open_working_set(std::size_t input_bytes,
    const MeiIndexMetadata &index);
std::uint64_t estimate_mei_frame_working_set(std::size_t input_bytes,
    const MeiIndexMetadata &index, std::uint64_t previous_bytes, std::uint64_t next_bytes);

// Public audio extraction validates the same immutable movie bytes it reads.
// Interleaved bytes follow the native format in inspected metadata: unsigned
// PCM8 for 8 bits, signed little-endian PCM for 16 bits.
// On a valid video-only MEI both APIs succeed without calling the PCM sink.
Status decode_mei_audio_into(ByteView movie, AllocateOutput output) noexcept;
Status decode_mei_audio(ByteView movie, ConsumeOutput output) noexcept;

namespace detail {

// Only for a bridge which owns an immutable snapshot and cached the complete
// result of inspect_mei() for those exact same bytes. Standalone callers
// should use decode_mei_audio(), which does not trust foreign metadata.
Status decode_mei_audio_preflighted(ByteView movie, const MeiIndexMetadata &index,
    AllocateOutput output) noexcept;

} // namespace detail

} // namespace yzk::codec
