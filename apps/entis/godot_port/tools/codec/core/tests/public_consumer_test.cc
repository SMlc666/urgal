// SPDX-License-Identifier: GPL-3.0-or-later
// Keep the ordinary C library headers in the same search path as the codec's
// public headers. Android libc++ obtains these macros from its own <limits.h>.
#include <climits>
#include <limits.h>

#include "container.h"
#include "erisan.h"
#include "mei_audio.h"
#include "mei_frame.h"
#include "shading.h"
#include "still_audio.h"

static_assert(CHAR_BIT >= 8 && INT_MAX >= 32767, "Standard limits must be visible");

int main() {
    const std::uint8_t pixel[] = {42, 60, 75, 255};
    unsigned levels = 0;
    const auto count_level = [](void *state, const std::uint8_t *rgba, std::size_t bytes) {
        if (!rgba || bytes != 4)
            return false;
        ++*static_cast<unsigned *>(state);
        return true;
    };
    const auto status = yzk::codec::build_shading_levels(
        {pixel, sizeof(pixel)}, 1, 1, count_level, &levels);
    const auto reference = yzk::codec::decode_eri_with_reference({}, {}, {});
    return status && levels == 5 && reference.status.code == yzk::codec::ErrorCode::invalid_input ? 0 : 1;
}
