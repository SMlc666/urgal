// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "container.h"

namespace yzk::codec {

struct DecodedMeiFrame {
    std::vector<std::int8_t> coefficients;
    std::vector<std::uint8_t> rgba;
    // A distinct prediction surface when required by play/filter flags.
    // Empty means this result's displayed RGBA is also its reference.
    std::vector<std::uint8_t> reference_rgba;
    bool entropy_decoded = false;
    int minimum_luma = 0;
    int maximum_luma = 0;
};

// An optional caller-owned synchronous scheduler for disjoint macroblock
// rows. For each run it must invoke the task exactly once per row, on
// non-overlapping contiguous ranges in [0, row_count), and return only
// after every invocation completes. It may execute entirely serially.
// Neither the executor nor any borrowed pixels are retained.
struct MeiTileExecutor {
    using Task = void (*)(void *task_state, std::size_t begin, std::size_t end) noexcept;
    using Run = void (*)(void *scheduler, std::size_t row_count, Task task, void *task_state) noexcept;
    Run run = nullptr;
    void *scheduler = nullptr;
};

// All inputs are immutable throughout the synchronous call; output owns its bytes.
// encoded_frame
// contains the exact payload (not the surrounding container or section).
// The caller's immutable source/index contract and movie-wide budget
// remain outside the scalar reconstruction routine.
Result<DecodedMeiFrame> decode_mei_frame(ByteView encoded_frame,
    std::size_t width, std::size_t height, const MeiFrameRecord &record,
    ByteView previous_rgba = {}, ByteView next_rgba = {},
    std::uint32_t play_mode_flags = 0, MeiTileExecutor executor = {}) noexcept;

// Preserve the legacy open path: report entropy and any partially decoded
// coefficient count, and attempt a first-frame intra reconstruction before
// later frame dispatch verifies its recorded I/P/B kind.
Result<DecodedMeiFrame> decode_mei_first_frame(ByteView encoded_frame,
    std::size_t width, std::size_t height, const MeiFrameRecord &record) noexcept;

} // namespace yzk::codec
