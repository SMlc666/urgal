// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include <cstddef>
#include <cstdint>
#include <vector>

namespace yzk {
// Restricted ERISA-N writer: adaptive literals and an EOF symbol, no LZ phrases.
constexpr size_t kMaxNativeContextRawBytes = 512U * 1024U;
std::vector<uint8_t> encode_erisan_literals(const uint8_t *data, size_t size);
}
