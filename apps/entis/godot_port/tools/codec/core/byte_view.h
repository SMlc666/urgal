// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <cstddef>
#include <cstdint>

namespace yzk::codec {

// Synchronous calls borrow bytes, never the underlying allocation. A
// PreparedMovie introduced by a future boundary must own its bytes instead.
struct ByteView {
    const std::uint8_t *data = nullptr;
    std::size_t size = 0;
};

struct MutableByteView {
    std::uint8_t *data = nullptr;
    std::size_t size = 0;
};

} // namespace yzk::codec
