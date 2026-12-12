// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "byte_view.h"
#include "result.h"

#include <vector>

namespace yzk::codec {

enum class ErisanMode {
    native_context,
    noa_archive,
};

// Keep the two wire contracts distinct: a native context is a bounded
// literal stream; NOA additionally validates the 4-byte XOR footer.
Result<std::vector<std::uint8_t>> encode_native_context(ByteView input) noexcept;
Status validate_erisan_buffers(ByteView input, std::size_t output_size,
    ErisanMode mode) noexcept;
Status decode_erisan_into(ByteView input, MutableByteView output,
    ErisanMode mode) noexcept;

} // namespace yzk::codec
