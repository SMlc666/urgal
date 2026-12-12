#pragma once

#include <cstddef>
#include <cstdint>
#include <vector>

namespace urgal::mpeg1 {

// Clean-room ISO/IEC 11172-3 MPEG-1 Layer II (MP2) Audio Decoder.
// Decodes MP2 frames to interleaved 16-bit Stereo PCM using Highway-dispatched 512-tap synthesis.
class Mp2AudioDecoder {
public:
    Mp2AudioDecoder();

    void reset();
    void feed_data(const uint8_t* data, size_t len, double pts = -1.0);

    int sample_rate() const { return sample_rate_; }
    int channels() const { return 2; } // Always outputs interleaved stereo int16 PCM

    // Decodes one MP2 frame (1152 stereo sample pairs = 2304 int16_t values) and appends to pcm_out.
    // Returns true if a frame was decoded, false if more data is needed.
    bool decode_frame_pcm(std::vector<int16_t>& pcm_out);

private:
    struct BitReader {
        const uint8_t* data = nullptr;
        size_t size = 0;
        size_t bit_pos = 0;
        uint32_t read_bits(int n);
    };

    void synth_channel(int ch, const float samples[32], int16_t* pcm_out, int stride);

    std::vector<uint8_t> es_buf_;
    size_t es_pos_ = 0;
    int sample_rate_ = 44100;

    // 1024-element synthesis FIFO per channel (2 channels)
    alignas(64) float v_buf_[2][1024];
    float cos_n_[64][32];
    float scalefactors_[64];
};

} // namespace urgal::mpeg1
