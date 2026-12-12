// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "container.h"
#include "output_sink.h"

#include <vector>

namespace yzk::codec::detail {

Status write_declared_pcm(ByteView padded_pcm, const MioDecodeEstimate &estimate,
    AllocateOutput output);

struct StagedPcm {
    std::vector<std::uint8_t> bytes;

    AllocateOutput destination() noexcept {
        return {[](void *state, std::size_t size) {
            auto &buffer = static_cast<StagedPcm *>(state)->bytes;
            buffer.resize(size);
            return buffer.data();
        }, this};
    }
    bool consume(ConsumeOutput sink) const {
        return sink.call && sink.call(sink.state, {bytes.data(), bytes.size()});
    }
};

} // namespace yzk::codec::detail
