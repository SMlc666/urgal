// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "../mei_frame.h"

namespace yzk::codec::research {

// Evidence-only entry points, linked only by the optional standalone target.
// Qualifies top-down, block-aligned RGB LOT containers with LOT anchors
// (packet type 0), DCT deltas (packet type 1), and no audio or bounded
// lossless mono PCM16 audio. No production API recognizes this variant.
Result<MeiIndexMetadata> inspect_lot_mixed_movie(ByteView input) noexcept;

struct LotMixedPicture {
    std::vector<std::uint8_t> rgba;
    // Empty means displayed RGBA is also the prediction surface.
    std::vector<std::uint8_t> reference_rgba;
};

Result<LotMixedPicture> decode_lot_mixed_picture(ByteView payload,
    std::size_t width, std::size_t height, const MeiFrameRecord &record,
    ByteView previous = {}, ByteView next = {}, std::uint32_t flags = 0) noexcept;

} // namespace yzk::codec::research
