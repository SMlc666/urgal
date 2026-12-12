// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <cstddef>
#include <cstdint>

namespace yzk::codec {

inline constexpr std::size_t kMaxCodecInputBytes = 128U * 1024U * 1024U;
inline constexpr std::size_t kMaxCodecOutputBytes = 128U * 1024U * 1024U;
inline constexpr std::uint64_t kMaxMeiWorkingSetBytes = 256ULL * 1024ULL * 1024ULL;
inline constexpr std::size_t kMaxSectionCount = 32768;

} // namespace yzk::codec
