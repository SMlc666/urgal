// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "byte_view.h"

namespace yzk::codec {

// Output storage belongs to the caller. It is staged until success; a
// caller must discard it when decode returns an error. AllocateOutput
// provides writable storage of exactly the requested size without an
// intermediate copy. ConsumeOutput receives data valid only for that call.
struct AllocateOutput {
    std::uint8_t *(*call)(void *, std::size_t) = nullptr;
    void *state = nullptr;
};

struct ConsumeOutput {
    bool (*call)(void *, ByteView) = nullptr;
    void *state = nullptr;
};

} // namespace yzk::codec
