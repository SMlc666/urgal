// SPDX-License-Identifier: GPL-3.0-or-later
#include "mei_byte_hwy.h"
#include "mei_prediction.h"

#undef HWY_TARGET_INCLUDE
#define HWY_TARGET_INCLUDE "mei_byte_hwy.cc"
#include "hwy/foreach_target.h"
#include "hwy/highway.h"

HWY_BEFORE_NAMESPACE();
namespace yzk::mei_byte_simd {
namespace HWY_NAMESPACE {

namespace hn = hwy::HWY_NAMESPACE;
using mei_prediction::Row;

std::size_t BlendPrefix(const std::uint8_t *left, const std::uint8_t *center,
    const std::uint8_t *right, std::uint8_t *output, std::size_t bytes) {
#if HWY_TARGET == HWY_SCALAR || HWY_TARGET == HWY_EMU128
    (void)left; (void)center; (void)right; (void)output; (void)bytes;
    return 0;
#else
    const hn::ScalableTag<std::uint8_t> d;
    const auto lanes = hn::Lanes(d);
    std::size_t byte = 0;
    for (; bytes - byte >= lanes; byte += lanes) {
        const auto a = hn::LoadU(d, left + byte);
        const auto b = hn::LoadU(d, center + byte);
        const auto c = hn::LoadU(d, right + byte);
        hn::StoreU(hn::AverageRound(b, hn::AverageRound(a, c)), d, output + byte);
    }
    return byte;
#endif
}

#if HWY_TARGET != HWY_SCALAR && HWY_TARGET != HWY_EMU128
namespace {

constexpr std::size_t kPixelBytes = 4;
constexpr std::size_t kGroupPixels = 4;
constexpr std::size_t kGroupBytes = kGroupPixels * kPixelBytes;
using MotionTag = hn::CappedTag<std::uint8_t, kGroupBytes>;
constexpr std::size_t kFirstLeftTap = 6;
static_assert(mei_legacy::diagonal_lower_neighbor_x(kFirstLeftTap - 1) == kFirstLeftTap);
static_assert(mei_legacy::diagonal_lower_neighbor_x(kFirstLeftTap) == kFirstLeftTap - 1);
static_assert(mei_legacy::diagonal_lower_neighbor_x(kFirstLeftTap + 1) == kFirstLeftTap);

HWY_INLINE auto PredictFour(MotionTag d, const Row &row, std::size_t column) {
    const auto offset = (row.x + column) * kPixelBytes;
    auto top = hn::LoadU(d, row.top + offset);
    if (row.half_x)
        top = hn::AverageRound(top, hn::LoadU(d, row.top + offset + kPixelBytes));
    if (!row.half_y)
        return top;
    auto bottom = hn::LoadU(d, row.bottom + offset);
    if (row.half_x) {
        auto neighbor = hn::LoadU(d, row.bottom + offset + kPixelBytes);
        // The last two pixels of the original eight-pixel diagonal group
        // take their bottom tap from the left, not the right. This condition
        // implies offset >= 4 pixels, so the left load remains in the row.
        if (mei_legacy::diagonal_lower_neighbor_x(column + kGroupPixels - 1) < column + kGroupPixels - 1) {
            const auto left = hn::LoadU(d, row.bottom + offset - kPixelBytes);
            const auto indices = hn::Iota(d, std::uint8_t{0});
            constexpr std::uint8_t first_left_byte = (kFirstLeftTap - kGroupPixels) * kPixelBytes;
            neighbor = hn::IfThenElse(hn::Lt(indices, hn::Set(d, first_left_byte)), neighbor, left);
        }
        bottom = hn::AverageRound(bottom, neighbor);
    }
    return hn::AverageRound(top, bottom);
}

} // namespace
#endif

std::size_t PredictPrefix(std::uint8_t *destination, std::size_t count, std::size_t width,
    const Row &previous, const Row &next, bool has_next) {
#if HWY_TARGET == HWY_SCALAR || HWY_TARGET == HWY_EMU128
    (void)destination; (void)count; (void)width; (void)previous; (void)next; (void)has_next;
    return 0;
#else
    const MotionTag d;
    if (hn::Lanes(d) != kGroupBytes)
        return 0;
    const auto previous_interior = width - previous.x - static_cast<std::size_t>(previous.half_x);
    const auto next_interior = width - next.x - static_cast<std::size_t>(next.half_x);
    const auto interior = std::min({count, previous_interior, next_interior});
    std::size_t column = 0;
    for (; interior - column >= kGroupPixels; column += kGroupPixels) {
        const auto a = PredictFour(d, previous, column);
        const auto value = has_next ? hn::AverageRound(a, PredictFour(d, next, column)) : a;
        hn::StoreU(value, d, destination + column * kPixelBytes);
    }
    return column;
#endif
}

const char *TargetName() {
    return hwy::TargetName(HWY_TARGET);
}

} // namespace HWY_NAMESPACE
} // namespace yzk::mei_byte_simd
HWY_AFTER_NAMESPACE();

#if HWY_ONCE
namespace yzk::mei_byte_simd {

HWY_EXPORT(BlendPrefix);
HWY_EXPORT(PredictPrefix);
HWY_EXPORT(TargetName);

std::size_t blend_prefix(const std::uint8_t *left, const std::uint8_t *center,
    const std::uint8_t *right, std::uint8_t *output, std::size_t bytes) {
    return HWY_DYNAMIC_DISPATCH(BlendPrefix)(left, center, right, output, bytes);
}

std::size_t predict_prefix(std::uint8_t *destination, std::size_t count, std::size_t width,
    const mei_prediction::Row &previous, const mei_prediction::Row &next, bool has_next) {
    return HWY_DYNAMIC_DISPATCH(PredictPrefix)(destination, count, width, previous, next, has_next);
}

const char *backend_name() {
    return HWY_DYNAMIC_DISPATCH(TargetName)();
}

} // namespace yzk::mei_byte_simd
#endif // HWY_ONCE
