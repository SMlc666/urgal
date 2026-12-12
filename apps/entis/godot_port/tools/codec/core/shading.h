// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "byte_view.h"
#include "result.h"

namespace yzk::codec {

// Synchronous callback. It receives ordered RGBA8 level 0 (original), then
// levels 1–4. Views are valid only during the callback. Don't retain them.
// Like the current bridge, the destination is staged, not committed piecemeal:
// if this call returns anything but ok, the caller discards all emitted data.
using ShadingSink = bool (*)(void *state, const std::uint8_t *rgba, std::size_t bytes);

Status build_shading_levels(ByteView rgba,
    std::int64_t width, std::int64_t height, ShadingSink sink, void *state) noexcept;

} // namespace yzk::codec
