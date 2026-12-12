#pragma once

#include "mpeg_ps.hpp"
#include "mpeg1_video.hpp"
#include "mp2_audio.hpp"
#include "mpeg1_kernels.hpp"

#include <cstdint>
#include <string>
#include <vector>

namespace urgal::mpeg1 {

// Unified clean-room MPEG-1 Program Stream + Video + MP2 Audio Decoder.
class UrgalMpeg1DecoderCore {
public:
    UrgalMpeg1DecoderCore() = default;

    bool open(const std::string& path);
    void close();
    bool seek_start();

    bool is_open() const { return demuxer_.is_open(); }
    int width() const { return video_.width(); }
    int height() const { return video_.height(); }
    double fps() const { return video_.fps(); }
    int sample_rate() const { return audio_.sample_rate(); }
    double video_pts() const { return last_video_pts_; }
    const char* simd_target() const { return active_simd_target_name(); }

    // Decodes next display-order video frame into RGBA8 (size = width * height * 4).
    bool decode_video_frame_rgba(std::vector<uint8_t>& rgba_out);

    // Decodes at least `min_stereo_samples` stereo PCM pairs (or until EOF) into interleaved int16 PCM.
    // Returns number of stereo sample pairs decoded (0 on EOF).
    size_t decode_audio_pcm(std::vector<int16_t>& pcm_out, size_t min_stereo_samples = 1152);

private:
    bool pump_video();
    bool pump_audio();

    MpegPsDemuxer demuxer_;
    Mpeg1VideoDecoder video_;
    Mp2AudioDecoder audio_;
    double last_video_pts_ = 0.0;
};

} // namespace urgal::mpeg1
