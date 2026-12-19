#include "../codecs/mpeg1/mpeg1_decoder.hpp"
#include "../codecs/mpeg1/mpeg1_kernels.hpp"

#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <limits>
#include <random>
#include <string>
#include <vector>

using namespace urgal::mpeg1;

// Hand-built MPEG-1 mono frames: only subband 0 uses the 3-level grouped
// quantizer. Scale index 3 and the first codeword (2,1,1) give an impulse of
// 2/3 followed by silence. All four bit-allocation tables must yield the same
// waveform. Reference points are signed 16-bit PCM from FFmpeg mp2float,
// with no gain normalization, shifting, resampling or leading samples removed.
static int test_mp2_impulse() {
    struct Case {
        int kbps, sample_rate, header_byte, allocation_bits;
    };
    constexpr Case cases[] = {
        {64, 44100, 0x40, 88}, // B.2a: 11*4 + 12*3 + 4*2
        {96, 44100, 0x60, 94}, // B.2b: 11*4 + 12*3 + 7*2
        {48, 44100, 0x20, 26}, // B.2c: 2*4 + 6*3
        {48, 32000, 0x28, 38}, // B.2d: 2*4 + 10*3
        {96, 48000, 0x64, 88}, // high-rate 48 kHz also uses B.2a
    };
    constexpr int reference[][2] = {
        {13, 0}, {31, 6}, {48, 35}, {63, 51}, {64, 50}, {95, 90},
        {120, 616}, {128, 480}, {145, 5}, {169, 2576}, {191, 1762},
        {192, 1550}, {214, 1885}, {240, 21340}, {255, 18522},
        {256, 17687}, {271, 1068}, {288, -8836}, {304, -3325},
        {313, 326}, {320, 1550}, {336, 0}, {352, -1215}, {368, -15},
        {384, 480}, {400, 0}, {415, -116}, {435, 62}, {449, 47},
        {479, -7}, {496, -2}, {511, 0},
    };
    for (const auto& c : cases) {
        std::vector<uint8_t> frame(144000 * c.kbps / c.sample_rate, 0);
        frame[0] = 0xff;
        frame[1] = 0xfd;
        frame[2] = static_cast<uint8_t>(c.header_byte);
        frame[3] = 0xc0;
        frame[4] = 0x10; // allocation index 1 at subband 0
        int pos = 32 + c.allocation_bits;
        auto put = [&](int value, int bits) {
            for (int i = bits - 1; i >= 0; --i, ++pos)
                frame[pos / 8] |= ((value >> i) & 1) << (7 - pos % 8);
        };
        put(2, 2); // one scale for all three parts
        put(3, 6);
        put(14, 5);
        for (int i = 1; i < 12; ++i) put(13, 5); // (1,1,1) = silence

        Mp2AudioDecoder decoder;
        std::vector<int16_t> pcm;
        decoder.feed_data(frame.data(), frame.size());
        if (!decoder.decode_frame_pcm(pcm) || decoder.sample_rate() != c.sample_rate ||
            pcm.size() != 2304 || decoder.decode_frame_pcm(pcm)) {
            std::printf("[FAIL] MP2 frame size/rate: %d kbps %d Hz\n", c.kbps, c.sample_rate);
            return 1;
        }
        for (const auto& pair : reference) {
            int actual = pcm[pair[0] * 2];
            if (std::abs(actual - pair[1]) > 1) {
                std::printf("[FAIL] MP2 %d kbps %d Hz sample %d: %d vs %d\n",
                            c.kbps, c.sample_rate, pair[0], actual, pair[1]);
                return 1;
            }
        }
        for (int i = 0; i < 1152; ++i) {
            if (pcm[2 * i] != pcm[2 * i + 1] || (i >= 512 && pcm[2 * i] != 0)) {
                std::printf("[FAIL] MP2 mono duplication or non-silent tail at %d\n", i);
                return 1;
            }
        }
    }
    std::printf("[PASS] MP2 reference impulse: 5 formats, maximum tolerance 1 LSB\n");
    return 0;
}

static int test_kernel_parity() {
    std::mt19937 rng(42);
    int failures = 0;

    // 1. IDCT 8x8 bit-exact parity (intra & inter)
    for (int iter = 0; iter < 50; ++iter) {
        alignas(32) int16_t coeff[64];
        for (int i = 0; i < 64; ++i) coeff[i] = static_cast<int16_t>((rng() % 512) - 256);
        coeff[0] = static_cast<int16_t>((rng() % 1024) + 128);
        uint8_t dst_s[64], dst_h[64];
        for (int i = 0; i < 64; ++i) dst_s[i] = dst_h[i] = static_cast<uint8_t>(rng() & 255);
        bool intra = (iter & 1) == 0;
        scalar_idct_8x8(coeff, dst_s, 8, intra);
        idct_8x8(coeff, dst_h, 8, intra);
        if (std::memcmp(dst_s, dst_h, 64) != 0) {
            std::printf("[FAIL] IDCT parity mismatch at iter %d\n", iter);
            ++failures;
            break;
        }
    }

    // 2. MC block bit-exact parity (all half-pel modes x avg x 16x16 / 8x8)
    uint8_t src_buf[32 * 32];
    for (auto& b : src_buf) b = static_cast<uint8_t>(rng() & 255);
    for (int sz : {8, 16}) {
        for (int hx : {0, 1}) {
            for (int hy : {0, 1}) {
                for (bool avg : {false, true}) {
                    uint8_t ds[16 * 16], dh[16 * 16];
                    for (int i = 0; i < 256; ++i) ds[i] = dh[i] = static_cast<uint8_t>(rng() & 255);
                    scalar_mc_block(ds, 16, src_buf + 33, 32, sz, sz, hx, hy, avg);
                    mc_block(dh, 16, src_buf + 33, 32, sz, sz, hx, hy, avg);
                    if (std::memcmp(ds, dh, 256) != 0) {
                        std::printf("[FAIL] MC parity mismatch sz=%d hx=%d hy=%d avg=%d\n", sz, hx, hy, avg);
                        ++failures;
                    }
                }
            }
        }
    }

    // 3. YUV420 -> RGBA8 bit-exact parity (320x240)
    const int W = 320, H = 240;
    std::vector<uint8_t> y(W * H), u((W / 2) * (H / 2)), v((W / 2) * (H / 2));
    for (auto& b : y) b = static_cast<uint8_t>(16 + (rng() % 220));
    for (auto& b : u) b = static_cast<uint8_t>(16 + (rng() % 224));
    for (auto& b : v) b = static_cast<uint8_t>(16 + (rng() % 224));
    std::vector<uint8_t> rgba_s(W * H * 4), rgba_h(W * H * 4);
    scalar_yuv420_to_rgba(y.data(), W, u.data(), W / 2, v.data(), W / 2, rgba_s.data(), W, H);
    yuv420_to_rgba(y.data(), W, u.data(), W / 2, v.data(), W / 2, rgba_h.data(), W, H);
    if (rgba_s != rgba_h) {
        std::printf("[FAIL] YUV420->RGBA parity mismatch\n");
        ++failures;
    }

    // 4. MP2 512-tap synthesis window parity (allow <= 1 LSB due to FMA vs mul+add)
    alignas(64) float v_buf[1024], d_win[512];
    std::uniform_real_distribution<float> dist(-0.5f, 0.5f);
    for (int i = 0; i < 1024; ++i) v_buf[i] = dist(rng);
    for (int i = 0; i < 512; ++i) d_win[i] = dist(rng);
    int16_t pcm_s[64] = {}, pcm_h[64] = {};
    scalar_mp2_synth_32(v_buf, d_win, pcm_s, 2);
    mp2_synth_32(v_buf, d_win, pcm_h, 2);
    int max_pcm_diff = 0;
    for (int i = 0; i < 32; ++i) {
        int d = std::abs(static_cast<int>(pcm_s[i * 2]) - static_cast<int>(pcm_h[i * 2]));
        if (d > max_pcm_diff) max_pcm_diff = d;
    }
    if (max_pcm_diff > 1) {
        std::printf("[FAIL] MP2 synth parity max_diff=%d\n", max_pcm_diff);
        ++failures;
    }

    std::printf("[PARITY] SIMD Target: %s | IDCT/MC/YUV=0-bit diff | MP2 synth max_diff=%d LSB | failures=%d\n",
                active_simd_target_name(), max_pcm_diff, failures);
    return failures;
}

static double compute_psnr_rgba(const uint8_t* a, const uint8_t* b, size_t pixels) {
    double mse = 0.0;
    for (size_t i = 0; i < pixels; ++i) {
        double dr = static_cast<double>(a[i * 4 + 0]) - static_cast<double>(b[i * 4 + 0]);
        double dg = static_cast<double>(a[i * 4 + 1]) - static_cast<double>(b[i * 4 + 1]);
        double db = static_cast<double>(a[i * 4 + 2]) - static_cast<double>(b[i * 4 + 2]);
        mse += (dr * dr + dg * dg + db * db);
    }
    mse /= static_cast<double>(pixels * 3);
    if (mse < 1e-9) return 99.99;
    return 10.0 * std::log10((255.0 * 255.0) / mse);
}

static bool test_mp2_saturation() {
    std::array<float, 1024> signal{};
    std::array<float, 512> window{};
    std::fill_n(window.begin(), 32, 1.0f);
    signal[0] = std::numeric_limits<float>::infinity();
    signal[1] = -std::numeric_limits<float>::infinity();
    signal[2] = std::numeric_limits<float>::quiet_NaN();
    signal[3] = 1.5f;
    signal[4] = -1.5f;
    signal[5] = 0.5f / 32768.0f;
    signal[6] = -0.5f / 32768.0f;
    constexpr std::array<int16_t, 7> expected{32767, -32768, 0, 32767, -32768, 1, -1};
    std::array<int16_t, 32> scalar{}, dispatched{};
    scalar_mp2_synth_32(signal.data(), window.data(), scalar.data(), 1);
    mp2_synth_32(signal.data(), window.data(), dispatched.data(), 1);
    if (scalar != dispatched || !std::equal(expected.begin(), expected.end(), scalar.begin())) {
        std::fprintf(stderr, "[FAIL] MP2 saturating float-to-PCM conversion\n");
        return false;
    }
    std::printf("[PASS] MP2 finite saturation, non-finite policy and signed half rounding\n");
    return true;
}

int main(int argc, char** argv) {
    if (test_kernel_parity() != 0 || test_mp2_impulse() != 0 || !test_mp2_saturation()) return 1;

    if (argc < 2) {
        std::printf("No SROP.mpg path given; kernel parity passed.\n");
        return 0;
    }

    const std::string mpg_path = argv[1];
    const std::string ref_rgba_path = (argc >= 3) ? argv[2] : "";
    const std::string ref_pcm_path = (argc >= 4) ? argv[3] : "";
    const int NUM_FRAMES = 90;

    UrgalMpeg1DecoderCore dec;
    if (!dec.open(mpg_path)) {
        std::printf("[FAIL] Failed to open %s\n", mpg_path.c_str());
        return 1;
    }
    std::printf("[OPEN] %s: %dx%d @ %.3f fps | SIMD=%s\n",
                mpg_path.c_str(), dec.width(), dec.height(), dec.fps(), dec.simd_target());
    if (dec.width() != 320 || dec.height() != 240) {
        std::printf("[FAIL] Unexpected dimensions %dx%d\n", dec.width(), dec.height());
        return 1;
    }

    FILE* ref_v = ref_rgba_path.empty() ? nullptr : std::fopen(ref_rgba_path.c_str(), "rb");
    std::vector<uint8_t> rgba, ref_frame(320 * 240 * 4);
    auto t0 = std::chrono::steady_clock::now();
    int decoded_frames = 0;
    double psnr_sum = 0.0, psnr_min = 999.0;
    int psnr_count = 0;

    for (int f = 0; f < NUM_FRAMES; ++f) {
        if (!dec.decode_video_frame_rgba(rgba)) break;
        ++decoded_frames;
        if (ref_v && std::fread(ref_frame.data(), 1, ref_frame.size(), ref_v) == ref_frame.size()) {
            double p = compute_psnr_rgba(rgba.data(), ref_frame.data(), 320 * 240);
            psnr_sum += p;
            if (p < psnr_min) psnr_min = p;
            ++psnr_count;
            if (f < 10 || f == 45 || f == 89) {
                std::printf("  Frame %2d: PSNR=%.2f dB (pts=%.3f)\n", f, p, dec.video_pts());
            }
        }
    }
    auto t1 = std::chrono::steady_clock::now();
    if (ref_v) std::fclose(ref_v);

    double elapsed_ms = std::chrono::duration<double, std::milli>(t1 - t0).count();
    double ms_per_frame = decoded_frames > 0 ? elapsed_ms / decoded_frames : 0.0;
    double avg_psnr = psnr_count > 0 ? psnr_sum / psnr_count : 0.0;
    std::printf("[VIDEO] Decoded %d/%d frames in %.2f ms (%.3f ms/frame, %.1f fps) | Avg PSNR=%.2f dB (min=%.2f dB)\n",
                decoded_frames, NUM_FRAMES, elapsed_ms, ms_per_frame,
                ms_per_frame > 0.0 ? 1000.0 / ms_per_frame : 0.0, avg_psnr, psnr_min);

    // Test MP2 audio decode (seek back to start and decode ~2 seconds = 88200 stereo pairs)
    dec.seek_start();
    std::vector<int16_t> pcm;
    size_t got_samples = dec.decode_audio_pcm(pcm, 44100 * 2);
    double rms = 0.0;
    int16_t peak = 0;
    for (int16_t s : pcm) {
        rms += static_cast<double>(s) * static_cast<double>(s);
        int16_t a = s < 0 ? static_cast<int16_t>(-s) : s;
        if (a > peak) peak = a;
    }
    rms = pcm.empty() ? 0.0 : std::sqrt(rms / pcm.size());
    std::printf("[AUDIO] Decoded %zu stereo samples @ %d Hz | peak=%d rms=%.1f\n",
                got_samples, dec.sample_rate(), peak, rms);

    // Optional cross-correlation against ffmpeg reference PCM
    if (!ref_pcm_path.empty()) {
        FILE* ref_a = std::fopen(ref_pcm_path.c_str(), "rb");
        if (ref_a) {
            std::vector<int16_t> ref_pcm(pcm.size());
            size_t nread = std::fread(ref_pcm.data(), sizeof(int16_t), ref_pcm.size(), ref_a);
            std::fclose(ref_a);
            if (nread > 20000) {
                // Find best lag in [-2048, +2048] samples (handles filterbank delay alignment)
                double best_corr = -1.0;
                int best_lag = 0;
                const size_t win = 16000;
                const size_t start = 60000;
                for (int lag = -2048; lag <= 2048; lag += 2) {
                    double dot = 0.0, na = 0.0, nb = 0.0;
                    for (size_t i = 0; i < win; ++i) {
                        double xa = pcm[start + i];
                        double xb = ref_pcm[static_cast<size_t>(static_cast<int>(start + i) + lag)];
                        dot += xa * xb;
                        na += xa * xa;
                        nb += xb * xb;
                    }
                    double c = (na > 0 && nb > 0) ? dot / std::sqrt(na * nb) : 0.0;
                    if (c > best_corr) { best_corr = c; best_lag = lag; }
                }
                std::printf("[AUDIO-REF] Best correlation vs ffmpeg MP2 = %.5f at lag=%d samples\n", best_corr, best_lag);
            }
        }
    }

    if (decoded_frames < NUM_FRAMES) return 2;
    if (psnr_count > 0 && avg_psnr < 40.0) {
        std::printf("[FAIL] Video PSNR %.2f dB below threshold!\n", avg_psnr);
        return 3;
    }
    if (got_samples < 44100) return 4;
    return 0;
}
