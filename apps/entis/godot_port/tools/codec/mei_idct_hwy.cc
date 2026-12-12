// SPDX-License-Identifier: GPL-3.0-or-later
#include "mei_idct.h"

#undef HWY_TARGET_INCLUDE
#define HWY_TARGET_INCLUDE "mei_idct_hwy.cc"
#include "hwy/foreach_target.h"
#include "hwy/highway.h"

HWY_BEFORE_NAMESPACE();
namespace yzk::mei_idct {
namespace HWY_NAMESPACE {
namespace hn = hwy::HWY_NAMESPACE;

#if HWY_TARGET != HWY_SCALAR
// Transposition gives the two passes the same contiguous lane layout.
HWY_INLINE void Transpose(const Block &source, Block &dest) {
    for (size_t y = 0; y < 8; ++y)
        for (size_t x = 0; x < 8; ++x)
            dest[x * 8 + y] = source[y * 8 + x];
}

// The four-tap halves fit in signed 32 bits (see simd_halves_fit). Their
// unshifted sum does not. Combine floor quotients and carry from remainders,
// avoiding signed wrap while preserving the original 14/16 shifts.
template <int kShift> void Pass(const Block &input, Block &output) {
    const hn::CappedTag<int32_t, 8> d32;
    const hn::Rebind<int16_t, decltype(d32)> d16;
    const auto remainder_mask = hn::Set(d32, (1 << kShift) - 1);
    for (size_t x = 0; x < 8; x += hn::Lanes(d32)) {
        const auto a0 = hn::PromoteTo(d32, hn::LoadU(d16, input.data() + x));
        const auto a1 = hn::PromoteTo(d32, hn::LoadU(d16, input.data() + 8 + x));
        const auto a2 = hn::PromoteTo(d32, hn::LoadU(d16, input.data() + 16 + x));
        const auto a3 = hn::PromoteTo(d32, hn::LoadU(d16, input.data() + 24 + x));
        const auto a4 = hn::PromoteTo(d32, hn::LoadU(d16, input.data() + 32 + x));
        const auto a5 = hn::PromoteTo(d32, hn::LoadU(d16, input.data() + 40 + x));
        const auto a6 = hn::PromoteTo(d32, hn::LoadU(d16, input.data() + 48 + x));
        const auto a7 = hn::PromoteTo(d32, hn::LoadU(d16, input.data() + 56 + x));
        for (size_t y = 0; y < 8; ++y) {
            const auto *w = matrix[y];
            const auto left = hn::Add(
                hn::Add(hn::Mul(a0, hn::Set(d32, w[0])), hn::Mul(a1, hn::Set(d32, w[1]))),
                hn::Add(hn::Mul(a2, hn::Set(d32, w[2])), hn::Mul(a3, hn::Set(d32, w[3]))));
            const auto right = hn::Add(
                hn::Add(hn::Mul(a4, hn::Set(d32, w[4])), hn::Mul(a5, hn::Set(d32, w[5]))),
                hn::Add(hn::Mul(a6, hn::Set(d32, w[6])), hn::Mul(a7, hn::Set(d32, w[7]))));
            const auto carry = hn::ShiftRight<kShift>(hn::Add(
                hn::And(left, remainder_mask), hn::And(right, remainder_mask)));
            const auto shifted = hn::Add(hn::Add(hn::ShiftRight<kShift>(left),
                                               hn::ShiftRight<kShift>(right)), carry);
            hn::StoreU(hn::DemoteTo(d16, shifted), d16, output.data() + y * 8 + x);
        }
    }
}
#endif

void Horizontal(const Block &spectrum, Block &horizontal) {
#if HWY_TARGET == HWY_SCALAR
    scalar_horizontal(spectrum, horizontal);
#else
    Block transposed, columns;
    Transpose(spectrum, transposed);
    Pass<14>(transposed, columns);
    Transpose(columns, horizontal);
#endif
}

void Transform(const Block &spectrum, Block &samples) {
#if HWY_TARGET == HWY_SCALAR
    sparse_transform(spectrum, samples);
#else
    Block horizontal;
    Horizontal(spectrum, horizontal);
    Pass<16>(horizontal, samples);
#endif
}
} // namespace HWY_NAMESPACE
} // namespace yzk::mei_idct
HWY_AFTER_NAMESPACE();

#if HWY_ONCE
namespace yzk::mei_idct {
HWY_EXPORT(Horizontal);
HWY_EXPORT(Transform);

void highway_horizontal(const Block &spectrum, Block &horizontal) {
    HWY_DYNAMIC_DISPATCH(Horizontal)(spectrum, horizontal);
}

void highway_transform(const Block &spectrum, Block &samples) {
    HWY_DYNAMIC_DISPATCH(Transform)(spectrum, samples);
}
} // namespace yzk::mei_idct
#endif
