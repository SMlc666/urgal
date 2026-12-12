// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "../byte_view.h"
#include "types.h"

#include <cstring>

namespace yzk::codec::vendor {

inline au::bstr copy_input(ByteView input) {
    au::bstr encoded(input.size);
    if (input.size != 0)
        std::memcpy(encoded.get<char>(), input.data, input.size);
    return encoded;
}

} // namespace yzk::codec::vendor
