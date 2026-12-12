// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "../byte_view.h"
#include "../container.h"
#include "../result.h"

#include <cstdint>
#include <vector>

namespace yzk::codec::research {

// This is a test-only reconstruction; ordinary MEI/ERI APIs do not accept LOT.
// The input is an I-picture payload from an independently authored RGB sample.
// RGB is the unfiltered anchor in the qualified legacy fixed-point profile.
struct LotIResult {
    std::vector<std::int16_t> signed_planes;
    std::vector<std::uint8_t> rgb;
    // Filled instead of rgb for authored Alpha. RGB remains straight.
    std::vector<std::uint8_t> rgba;
    std::size_t columns = 0;
    std::size_t rows = 0;
    std::size_t subblocks = 0;
};

Result<LotIResult> decode_lot_i(ByteView payload, std::size_t width,
    std::size_t height, MeiChromaSampling chroma, bool keep_signed_planes = true, bool has_alpha = false) noexcept;

} // namespace yzk::codec::research
