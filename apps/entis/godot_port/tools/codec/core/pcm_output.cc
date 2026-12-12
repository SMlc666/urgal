// SPDX-License-Identifier: GPL-3.0-or-later
#include "pcm_output.h"
#include "codec_limits.h"

#include <cstring>

namespace yzk::codec::detail {

Status write_declared_pcm(ByteView padded_pcm, const MioDecodeEstimate &estimate,
    AllocateOutput output) {
    if (!padded_pcm.data || padded_pcm.size != estimate.decoded_audio_bytes
        || estimate.declared_audio_bytes == 0 || estimate.declared_audio_bytes > kMaxCodecOutputBytes
        || !output.call)
        return {ErrorCode::invalid_input, "MIO PCM chunk totals disagree with the decoded output."};
    const auto output_bytes = static_cast<std::size_t>(estimate.declared_audio_bytes);
    auto *destination = output.call(output.state, output_bytes);
    if (!destination)
        return {ErrorCode::sink_rejected, "Cannot access codec output."};

    // AU returns decoded subband padding after each chunk. Removing it
    // separately preserves every declared sample and inserts no extra time.
    std::size_t input_offset = 0;
    std::size_t output_offset = 0;
    for (const auto &range : estimate.pcm_ranges) {
        if (range.declared_bytes > range.padded_bytes
            || range.padded_bytes > padded_pcm.size - input_offset
            || range.declared_bytes > output_bytes - output_offset)
            return {ErrorCode::invalid_input, "MIO PCM chunk falls outside its validated range."};
        if (range.declared_bytes != 0)
            std::memcpy(destination + output_offset, padded_pcm.data + input_offset, range.declared_bytes);
        input_offset += range.padded_bytes;
        output_offset += range.declared_bytes;
    }
    if (input_offset != padded_pcm.size || output_offset != output_bytes)
        return {ErrorCode::invalid_input, "MIO PCM chunk totals disagree with the decoded output."};
    return {};
}

} // namespace yzk::codec::detail
