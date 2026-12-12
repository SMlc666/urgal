#if defined(URGAL_CODEC_USE_HIGHWAY)
#undef HWY_TARGET_INCLUDE
#define HWY_TARGET_INCLUDE "mpeg1_kernels_hwy.cpp"
#include <hwy/foreach_target.h>
#include <hwy/highway.h>
#endif

#include "mpeg1_kernels.hpp"
#include <algorithm>
#include <cmath>
#include <cstring>

#if defined(URGAL_CODEC_USE_HIGHWAY)
HWY_BEFORE_NAMESPACE();
namespace urgal::mpeg1::HWY_NAMESPACE {
namespace hn = hwy::HWY_NAMESPACE;

static inline uint8_t clamp_u8_i32(int32_t v) {
    return static_cast<uint8_t>(v < 0 ? 0 : (v > 255 ? 255 : v));
}

static void idct_row_scalar(int32_t* blk) {
    constexpr int W1 = 2841, W2 = 2676, W3 = 2408, W5 = 1609, W6 = 1108, W7 = 565;
    int32_t x0 = (blk[0] << 11) + 128;
    int32_t x1 = blk[4] << 11;
    int32_t x2 = blk[6], x3 = blk[2], x4 = blk[1], x5 = blk[7], x6 = blk[5], x7 = blk[3];
    if ((x1 | x2 | x3 | x4 | x5 | x6 | x7) == 0) {
        int32_t v = blk[0] << 3;
        for (int i = 0; i < 8; ++i) blk[i] = v;
        return;
    }
    int32_t x8 = W7 * (x4 + x5);
    x4 = x8 + (W1 - W7) * x4;
    x5 = x8 - (W1 + W7) * x5;
    x8 = W3 * (x6 + x7);
    x6 = x8 - (W3 - W5) * x6;
    x7 = x8 - (W3 + W5) * x7;

    x8 = x0 + x1; x0 -= x1;
    x1 = W6 * (x3 + x2);
    x2 = x1 - (W2 + W6) * x2;
    x3 = x1 + (W2 - W6) * x3;
    x1 = x4 + x6; x4 -= x6;
    x6 = x5 + x7; x5 -= x7;

    x7 = x8 + x3; x8 -= x3;
    x3 = x0 + x2; x0 -= x2;
    x2 = (181 * (x4 + x5) + 128) >> 8;
    x4 = (181 * (x4 - x5) + 128) >> 8;

    blk[0] = (x7 + x1) >> 8;
    blk[1] = (x3 + x2) >> 8;
    blk[2] = (x0 + x4) >> 8;
    blk[3] = (x8 + x6) >> 8;
    blk[4] = (x8 - x6) >> 8;
    blk[5] = (x0 - x4) >> 8;
    blk[6] = (x3 - x2) >> 8;
    blk[7] = (x7 - x1) >> 8;
}

void Idct8x8Hwy(const int16_t in[64], uint8_t* dst, int stride, bool intra) {
    alignas(32) int32_t tmp[64];
    for (int i = 0; i < 64; ++i) tmp[i] = in[i];
    for (int r = 0; r < 8; ++r) idct_row_scalar(tmp + r * 8);

    // Vectorized 8-column pass using Google Highway int32_t lanes (exact Chen-Wang integer math)
    const hn::CappedTag<int32_t, 8> d32;
    const size_t N = hn::Lanes(d32);
    const auto vW1 = hn::Set(d32, 2841);
    const auto vW2 = hn::Set(d32, 2676);
    const auto vW3 = hn::Set(d32, 2408);
    const auto vW5 = hn::Set(d32, 1609);
    const auto vW6 = hn::Set(d32, 1108);
    const auto vW7 = hn::Set(d32, 565);
    const auto v181 = hn::Set(d32, 181);
    const auto v128 = hn::Set(d32, 128);
    const auto v8192 = hn::Set(d32, 8192);

    alignas(32) int32_t out_rows[8][8];
    for (size_t c = 0; c < 8; c += N) {
        auto x0 = hn::Add(hn::ShiftLeft<8>(hn::LoadU(d32, tmp + 0 * 8 + c)), v8192);
        auto x1 = hn::ShiftLeft<8>(hn::LoadU(d32, tmp + 4 * 8 + c));
        auto x2 = hn::LoadU(d32, tmp + 6 * 8 + c);
        auto x3 = hn::LoadU(d32, tmp + 2 * 8 + c);
        auto x4 = hn::LoadU(d32, tmp + 1 * 8 + c);
        auto x5 = hn::LoadU(d32, tmp + 7 * 8 + c);
        auto x6 = hn::LoadU(d32, tmp + 5 * 8 + c);
        auto x7 = hn::LoadU(d32, tmp + 3 * 8 + c);

        auto x8 = hn::Mul(vW7, hn::Add(x4, x5));
        x4 = hn::ShiftRight<3>(hn::Add(x8, hn::Mul(hn::Sub(vW1, vW7), x4)));
        x5 = hn::ShiftRight<3>(hn::Sub(x8, hn::Mul(hn::Add(vW1, vW7), x5)));
        x8 = hn::Mul(vW3, hn::Add(x6, x7));
        x6 = hn::ShiftRight<3>(hn::Sub(x8, hn::Mul(hn::Sub(vW3, vW5), x6)));
        x7 = hn::ShiftRight<3>(hn::Sub(x8, hn::Mul(hn::Add(vW3, vW5), x7)));

        x8 = hn::Add(x0, x1); x0 = hn::Sub(x0, x1);
        x1 = hn::Mul(vW6, hn::Add(x3, x2));
        x2 = hn::ShiftRight<3>(hn::Sub(x1, hn::Mul(hn::Add(vW2, vW6), x2)));
        x3 = hn::ShiftRight<3>(hn::Add(x1, hn::Mul(hn::Sub(vW2, vW6), x3)));
        x1 = hn::Add(x4, x6); x4 = hn::Sub(x4, x6);
        x6 = hn::Add(x5, x7); x5 = hn::Sub(x5, x7);

        x7 = hn::Add(x8, x3); x8 = hn::Sub(x8, x3);
        x3 = hn::Add(x0, x2); x0 = hn::Sub(x0, x2);
        x2 = hn::ShiftRight<8>(hn::Add(hn::Mul(v181, hn::Add(x4, x5)), v128));
        x4 = hn::ShiftRight<8>(hn::Add(hn::Mul(v181, hn::Sub(x4, x5)), v128));

        hn::StoreU(hn::ShiftRight<14>(hn::Add(x7, x1)), d32, out_rows[0] + c);
        hn::StoreU(hn::ShiftRight<14>(hn::Add(x3, x2)), d32, out_rows[1] + c);
        hn::StoreU(hn::ShiftRight<14>(hn::Add(x0, x4)), d32, out_rows[2] + c);
        hn::StoreU(hn::ShiftRight<14>(hn::Add(x8, x6)), d32, out_rows[3] + c);
        hn::StoreU(hn::ShiftRight<14>(hn::Sub(x8, x6)), d32, out_rows[4] + c);
        hn::StoreU(hn::ShiftRight<14>(hn::Sub(x0, x4)), d32, out_rows[5] + c);
        hn::StoreU(hn::ShiftRight<14>(hn::Sub(x3, x2)), d32, out_rows[6] + c);
        hn::StoreU(hn::ShiftRight<14>(hn::Sub(x7, x1)), d32, out_rows[7] + c);
    }

    for (int r = 0; r < 8; ++r) {
        uint8_t* row_dst = dst + r * stride;
        if (intra) {
            for (int c = 0; c < 8; ++c) row_dst[c] = clamp_u8_i32(out_rows[r][c]);
        } else {
            for (int c = 0; c < 8; ++c) row_dst[c] = clamp_u8_i32(static_cast<int32_t>(row_dst[c]) + out_rows[r][c]);
        }
    }
}

void McBlockHwy(uint8_t* dst, int dst_stride,
                const uint8_t* src, int src_stride,
                int w, int h, int half_x, int half_y, bool avg_with_dst) {
    // Use Google Highway AverageRound for (a + b + 1) >> 1 when w == 8 or w == 16
    const hn::CappedTag<uint8_t, 16> d8;
    const size_t N = hn::Lanes(d8);
    if (half_x && half_y) {
        // Bilinear 4-tap: (a + b + c + d + 2) >> 2 (exact scalar parity)
        for (int y = 0; y < h; ++y) {
            const uint8_t* s0 = src + y * src_stride;
            const uint8_t* s1 = s0 + src_stride;
            uint8_t* d = dst + y * dst_stride;
            for (int x = 0; x < w; ++x) {
                uint8_t p = static_cast<uint8_t>((s0[x] + s0[x + 1] + s1[x] + s1[x + 1] + 2) >> 2);
                d[x] = avg_with_dst ? static_cast<uint8_t>((d[x] + p + 1) >> 1) : p;
            }
        }
        return;
    }

    for (int y = 0; y < h; ++y) {
        const uint8_t* s0 = src + y * src_stride;
        const uint8_t* s1 = s0 + src_stride;
        uint8_t* d = dst + y * dst_stride;
        int x = 0;
        for (; x + static_cast<int>(N) <= w; x += static_cast<int>(N)) {
            auto v0 = hn::LoadU(d8, s0 + x);
            auto pred = v0;
            if (half_x) {
                pred = hn::AverageRound(v0, hn::LoadU(d8, s0 + x + 1));
            } else if (half_y) {
                pred = hn::AverageRound(v0, hn::LoadU(d8, s1 + x));
            }
            if (avg_with_dst) {
                pred = hn::AverageRound(hn::LoadU(d8, d + x), pred);
            }
            hn::StoreU(pred, d8, d + x);
        }
        for (; x < w; ++x) {
            uint8_t p = s0[x];
            if (half_x) p = static_cast<uint8_t>((s0[x] + s0[x + 1] + 1) >> 1);
            else if (half_y) p = static_cast<uint8_t>((s0[x] + s1[x] + 1) >> 1);
            d[x] = avg_with_dst ? static_cast<uint8_t>((d[x] + p + 1) >> 1) : p;
        }
    }
}

void Yuv420ToRgbaHwy(const uint8_t* y_plane, int y_stride,
                     const uint8_t* u_plane, int u_stride,
                     const uint8_t* v_plane, int v_stride,
                     uint8_t* rgba_out, int width, int height) {
    const hn::ScalableTag<int32_t> d32;
    const size_t N = hn::Lanes(d32);
    const auto v16 = hn::Set(d32, 16);
    const auto v128 = hn::Set(d32, 128);
    const auto v298 = hn::Set(d32, 298);
    const auto v409 = hn::Set(d32, 409);
    const auto v100 = hn::Set(d32, 100);
    const auto v208 = hn::Set(d32, 208);
    const auto v516 = hn::Set(d32, 516);
    const auto v0 = hn::Zero(d32);
    const auto v255 = hn::Set(d32, 255);

    alignas(64) int32_t buf_y[16], buf_u[16], buf_v[16];
    alignas(64) int32_t out_r[16], out_g[16], out_b[16];

    for (int y = 0; y < height; ++y) {
        const uint8_t* yr = y_plane + y * y_stride;
        const uint8_t* ur = u_plane + (y >> 1) * u_stride;
        const uint8_t* vr = v_plane + (y >> 1) * v_stride;
        uint8_t* dst = rgba_out + y * width * 4;
        int x = 0;
        if (N <= 16) {
            for (; x + static_cast<int>(N) <= width; x += static_cast<int>(N)) {
                for (size_t i = 0; i < N; ++i) {
                    buf_y[i] = yr[x + i];
                    buf_u[i] = ur[(x + i) >> 1];
                    buf_v[i] = vr[(x + i) >> 1];
                }
                auto vy = hn::Mul(v298, hn::Sub(hn::Load(d32, buf_y), v16));
                auto vu = hn::Sub(hn::Load(d32, buf_u), v128);
                auto vv = hn::Sub(hn::Load(d32, buf_v), v128);
                auto r = hn::Clamp(hn::ShiftRight<8>(hn::Add(hn::Add(vy, hn::Mul(v409, vv)), v128)), v0, v255);
                auto g = hn::Clamp(hn::ShiftRight<8>(hn::Add(hn::Sub(hn::Sub(vy, hn::Mul(v100, vu)), hn::Mul(v208, vv)), v128)), v0, v255);
                auto b = hn::Clamp(hn::ShiftRight<8>(hn::Add(hn::Add(vy, hn::Mul(v516, vu)), v128)), v0, v255);
                hn::Store(r, d32, out_r);
                hn::Store(g, d32, out_g);
                hn::Store(b, d32, out_b);
                for (size_t i = 0; i < N; ++i) {
                    uint8_t* p = dst + (x + i) * 4;
                    p[0] = static_cast<uint8_t>(out_r[i]);
                    p[1] = static_cast<uint8_t>(out_g[i]);
                    p[2] = static_cast<uint8_t>(out_b[i]);
                    p[3] = 255;
                }
            }
        }
        for (; x < width; ++x) {
            int32_t c = static_cast<int32_t>(yr[x]) - 16;
            int32_t d = static_cast<int32_t>(ur[x >> 1]) - 128;
            int32_t e = static_cast<int32_t>(vr[x >> 1]) - 128;
            uint8_t* p = dst + x * 4;
            p[0] = clamp_u8_i32((298 * c + 409 * e + 128) >> 8);
            p[1] = clamp_u8_i32((298 * c - 100 * d - 208 * e + 128) >> 8);
            p[2] = clamp_u8_i32((298 * c + 516 * d + 128) >> 8);
            p[3] = 255;
        }
    }
}

void Mp2Synth32Hwy(const float* v_buf, const float* d_win, int16_t* pcm_out, int channel_stride) {
    const hn::ScalableTag<float> df;
    const size_t N = hn::Lanes(df);
    alignas(64) float sums[32];
    for (int i = 0; i < 32; ++i) sums[i] = 0.0f;

    for (int j = 0; j < 16; ++j) {
        const int v_off = (j & 1) ? (j * 64 + 32) : (j * 64);
        const float* vp = v_buf + v_off;
        const float* wp = d_win + j * 32;
        int i = 0;
        for (; i + static_cast<int>(N) <= 32; i += static_cast<int>(N)) {
            auto acc = hn::LoadU(df, sums + i);
            acc = hn::MulAdd(hn::LoadU(df, vp + i), hn::LoadU(df, wp + i), acc);
            hn::StoreU(acc, df, sums + i);
        }
        for (; i < 32; ++i) sums[i] += vp[i] * wp[i];
    }

    for (int i = 0; i < 32; ++i) {
        float s = sums[i] * 32768.0f;
        int32_t q = static_cast<int32_t>(s >= 0.0f ? s + 0.5f : s - 0.5f);
        if (q < -32768) q = -32768;
        if (q > 32767) q = 32767;
        pcm_out[i * channel_stride] = static_cast<int16_t>(q);
    }
}

const char* TargetNameHwy() {
    return hwy::TargetName(HWY_TARGET);
}

} // namespace urgal::mpeg1::HWY_NAMESPACE
HWY_AFTER_NAMESPACE();
#endif // URGAL_CODEC_USE_HIGHWAY

#if !defined(URGAL_CODEC_USE_HIGHWAY) || HWY_ONCE
namespace urgal::mpeg1 {

#if defined(URGAL_CODEC_USE_HIGHWAY)
HWY_EXPORT(Idct8x8Hwy);
HWY_EXPORT(McBlockHwy);
HWY_EXPORT(Yuv420ToRgbaHwy);
HWY_EXPORT(Mp2Synth32Hwy);
HWY_EXPORT(TargetNameHwy);
#endif

static inline uint8_t clamp_u8(int32_t v) {
    return static_cast<uint8_t>(v < 0 ? 0 : (v > 255 ? 255 : v));
}

static void scalar_idct_row(int32_t* blk) {
    constexpr int W1 = 2841, W2 = 2676, W3 = 2408, W5 = 1609, W6 = 1108, W7 = 565;
    int32_t x0 = (blk[0] << 11) + 128;
    int32_t x1 = blk[4] << 11;
    int32_t x2 = blk[6], x3 = blk[2], x4 = blk[1], x5 = blk[7], x6 = blk[5], x7 = blk[3];
    if ((x1 | x2 | x3 | x4 | x5 | x6 | x7) == 0) {
        int32_t v = blk[0] << 3;
        for (int i = 0; i < 8; ++i) blk[i] = v;
        return;
    }
    int32_t x8 = W7 * (x4 + x5);
    x4 = x8 + (W1 - W7) * x4;
    x5 = x8 - (W1 + W7) * x5;
    x8 = W3 * (x6 + x7);
    x6 = x8 - (W3 - W5) * x6;
    x7 = x8 - (W3 + W5) * x7;

    x8 = x0 + x1; x0 -= x1;
    x1 = W6 * (x3 + x2);
    x2 = x1 - (W2 + W6) * x2;
    x3 = x1 + (W2 - W6) * x3;
    x1 = x4 + x6; x4 -= x6;
    x6 = x5 + x7; x5 -= x7;

    x7 = x8 + x3; x8 -= x3;
    x3 = x0 + x2; x0 -= x2;
    x2 = (181 * (x4 + x5) + 128) >> 8;
    x4 = (181 * (x4 - x5) + 128) >> 8;

    blk[0] = (x7 + x1) >> 8;
    blk[1] = (x3 + x2) >> 8;
    blk[2] = (x0 + x4) >> 8;
    blk[3] = (x8 + x6) >> 8;
    blk[4] = (x8 - x6) >> 8;
    blk[5] = (x0 - x4) >> 8;
    blk[6] = (x3 - x2) >> 8;
    blk[7] = (x7 - x1) >> 8;
}

static void scalar_idct_col(int32_t* blk) {
    constexpr int W1 = 2841, W2 = 2676, W3 = 2408, W5 = 1609, W6 = 1108, W7 = 565;
    int32_t x0 = (blk[0 * 8] << 8) + 8192;
    int32_t x1 = blk[4 * 8] << 8;
    int32_t x2 = blk[6 * 8], x3 = blk[2 * 8], x4 = blk[1 * 8], x5 = blk[7 * 8], x6 = blk[5 * 8], x7 = blk[3 * 8];

    int32_t x8 = W7 * (x4 + x5);
    x4 = (x8 + (W1 - W7) * x4) >> 3;
    x5 = (x8 - (W1 + W7) * x5) >> 3;
    x8 = W3 * (x6 + x7);
    x6 = (x8 - (W3 - W5) * x6) >> 3;
    x7 = (x8 - (W3 + W5) * x7) >> 3;

    x8 = x0 + x1; x0 -= x1;
    x1 = W6 * (x3 + x2);
    x2 = (x1 - (W2 + W6) * x2) >> 3;
    x3 = (x1 + (W2 - W6) * x3) >> 3;
    x1 = x4 + x6; x4 -= x6;
    x6 = x5 + x7; x5 -= x7;

    x7 = x8 + x3; x8 -= x3;
    x3 = x0 + x2; x0 -= x2;
    x2 = (181 * (x4 + x5) + 128) >> 8;
    x4 = (181 * (x4 - x5) + 128) >> 8;

    blk[0 * 8] = (x7 + x1) >> 14;
    blk[1 * 8] = (x3 + x2) >> 14;
    blk[2 * 8] = (x0 + x4) >> 14;
    blk[3 * 8] = (x8 + x6) >> 14;
    blk[4 * 8] = (x8 - x6) >> 14;
    blk[5 * 8] = (x0 - x4) >> 14;
    blk[6 * 8] = (x3 - x2) >> 14;
    blk[7 * 8] = (x7 - x1) >> 14;
}

void scalar_idct_8x8(const int16_t in[64], uint8_t* dst, int stride, bool intra) {
    int32_t tmp[64];
    for (int i = 0; i < 64; ++i) tmp[i] = in[i];
    for (int r = 0; r < 8; ++r) scalar_idct_row(tmp + r * 8);
    for (int c = 0; c < 8; ++c) scalar_idct_col(tmp + c);
    for (int r = 0; r < 8; ++r) {
        uint8_t* row_dst = dst + r * stride;
        if (intra) {
            for (int c = 0; c < 8; ++c) row_dst[c] = clamp_u8(tmp[r * 8 + c]);
        } else {
            for (int c = 0; c < 8; ++c) row_dst[c] = clamp_u8(static_cast<int32_t>(row_dst[c]) + tmp[r * 8 + c]);
        }
    }
}

void scalar_mc_block(uint8_t* dst, int dst_stride,
                     const uint8_t* src, int src_stride,
                     int w, int h, int half_x, int half_y, bool avg_with_dst) {
    for (int y = 0; y < h; ++y) {
        const uint8_t* s0 = src + y * src_stride;
        const uint8_t* s1 = s0 + src_stride;
        uint8_t* d = dst + y * dst_stride;
        for (int x = 0; x < w; ++x) {
            uint8_t p = s0[x];
            if (half_x && half_y) {
                p = static_cast<uint8_t>((s0[x] + s0[x + 1] + s1[x] + s1[x + 1] + 2) >> 2);
            } else if (half_x) {
                p = static_cast<uint8_t>((s0[x] + s0[x + 1] + 1) >> 1);
            } else if (half_y) {
                p = static_cast<uint8_t>((s0[x] + s1[x] + 1) >> 1);
            }
            d[x] = avg_with_dst ? static_cast<uint8_t>((d[x] + p + 1) >> 1) : p;
        }
    }
}

void scalar_yuv420_to_rgba(const uint8_t* y_plane, int y_stride,
                            const uint8_t* u_plane, int u_stride,
                            const uint8_t* v_plane, int v_stride,
                            uint8_t* rgba_out, int width, int height) {
    for (int y = 0; y < height; ++y) {
        const uint8_t* yr = y_plane + y * y_stride;
        const uint8_t* ur = u_plane + (y >> 1) * u_stride;
        const uint8_t* vr = v_plane + (y >> 1) * v_stride;
        uint8_t* dst = rgba_out + y * width * 4;
        for (int x = 0; x < width; ++x) {
            int32_t c = static_cast<int32_t>(yr[x]) - 16;
            int32_t d = static_cast<int32_t>(ur[x >> 1]) - 128;
            int32_t e = static_cast<int32_t>(vr[x >> 1]) - 128;
            uint8_t* p = dst + x * 4;
            p[0] = clamp_u8((298 * c + 409 * e + 128) >> 8);
            p[1] = clamp_u8((298 * c - 100 * d - 208 * e + 128) >> 8);
            p[2] = clamp_u8((298 * c + 516 * d + 128) >> 8);
            p[3] = 255;
        }
    }
}

void scalar_mp2_synth_32(const float* v_buf, const float* d_win,
                         int16_t* pcm_out, int channel_stride) {
    for (int i = 0; i < 32; ++i) {
        float sum = 0.0f;
        for (int j = 0; j < 16; ++j) {
            int v_off = (j & 1) ? (j * 64 + 32) : (j * 64);
            sum += v_buf[v_off + i] * d_win[j * 32 + i];
        }
        float s = sum * 32768.0f;
        int32_t q = static_cast<int32_t>(s >= 0.0f ? s + 0.5f : s - 0.5f);
        if (q < -32768) q = -32768;
        if (q > 32767) q = 32767;
        pcm_out[i * channel_stride] = static_cast<int16_t>(q);
    }
}

const char* active_simd_target_name() {
#if defined(URGAL_CODEC_USE_HIGHWAY)
    return HWY_DYNAMIC_DISPATCH(TargetNameHwy)();
#else
    return "Scalar";
#endif
}

void idct_8x8(const int16_t in[64], uint8_t* dst, int stride, bool intra) {
#if defined(URGAL_CODEC_USE_HIGHWAY)
    HWY_DYNAMIC_DISPATCH(Idct8x8Hwy)(in, dst, stride, intra);
#else
    scalar_idct_8x8(in, dst, stride, intra);
#endif
}

void mc_block(uint8_t* dst, int dst_stride,
              const uint8_t* src, int src_stride,
              int w, int h, int half_x, int half_y, bool avg_with_dst) {
#if defined(URGAL_CODEC_USE_HIGHWAY)
    HWY_DYNAMIC_DISPATCH(McBlockHwy)(dst, dst_stride, src, src_stride, w, h, half_x, half_y, avg_with_dst);
#else
    scalar_mc_block(dst, dst_stride, src, src_stride, w, h, half_x, half_y, avg_with_dst);
#endif
}

void yuv420_to_rgba(const uint8_t* y_plane, int y_stride,
                    const uint8_t* u_plane, int u_stride,
                    const uint8_t* v_plane, int v_stride,
                    uint8_t* rgba_out, int width, int height) {
#if defined(URGAL_CODEC_USE_HIGHWAY)
    HWY_DYNAMIC_DISPATCH(Yuv420ToRgbaHwy)(y_plane, y_stride, u_plane, u_stride, v_plane, v_stride, rgba_out, width, height);
#else
    scalar_yuv420_to_rgba(y_plane, y_stride, u_plane, u_stride, v_plane, v_stride, rgba_out, width, height);
#endif
}

void mp2_synth_32(const float* v_buf, const float* d_win,
                  int16_t* pcm_out, int channel_stride) {
#if defined(URGAL_CODEC_USE_HIGHWAY)
    HWY_DYNAMIC_DISPATCH(Mp2Synth32Hwy)(v_buf, d_win, pcm_out, channel_stride);
#else
    scalar_mp2_synth_32(v_buf, d_win, pcm_out, channel_stride);
#endif
}

} // namespace urgal::mpeg1
#endif
