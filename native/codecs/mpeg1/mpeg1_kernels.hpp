#pragma once

#include <cstddef>
#include <cstdint>

namespace urgal::mpeg1 {

// Runtime SIMD dispatch info (returns e.g. "AVX2", "SSE4", "SSE2", "NEON", or "Scalar")
const char* active_simd_target_name();

// Portable scalar reference kernels (always compiled for bit-exact parity verification)
void scalar_idct_8x8(const int16_t in[64], uint8_t* dst, int stride, bool intra);
void scalar_mc_block(uint8_t* dst, int dst_stride,
                     const uint8_t* src, int src_stride,
                     int w, int h, int half_x, int half_y, bool avg_with_dst);
void scalar_yuv420_to_rgba(const uint8_t* y_plane, int y_stride,
                            const uint8_t* u_plane, int u_stride,
                            const uint8_t* v_plane, int v_stride,
                            uint8_t* rgba_out, int width, int height);
void scalar_mp2_synth_32(const float* v_buf, const float* d_win,
                         int16_t* pcm_out, int channel_stride);

// Dispatched kernels (Google Highway when URGAL_CODEC_USE_HIGHWAY=1, else scalar)
void idct_8x8(const int16_t in[64], uint8_t* dst, int stride, bool intra);
void mc_block(uint8_t* dst, int dst_stride,
              const uint8_t* src, int src_stride,
              int w, int h, int half_x, int half_y, bool avg_with_dst);
void yuv420_to_rgba(const uint8_t* y_plane, int y_stride,
                    const uint8_t* u_plane, int u_stride,
                    const uint8_t* v_plane, int v_stride,
                    uint8_t* rgba_out, int width, int height);
void mp2_synth_32(const float* v_buf, const float* d_win,
                  int16_t* pcm_out, int channel_stride);

} // namespace urgal::mpeg1
