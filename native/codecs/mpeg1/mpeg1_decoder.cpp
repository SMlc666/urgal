#include "mpeg1_decoder.hpp"

namespace urgal::mpeg1 {

bool UrgalMpeg1DecoderCore::open(const std::string& path) {
    close();
    if (!demuxer_.open(path)) return false;
    video_.reset();
    audio_.reset();
    last_video_pts_ = 0.0;

    // Pump initial packets until video sequence header is parsed
    for (int i = 0; i < 128 && !video_.has_header(); ++i) {
        if (!pump_video()) break;
        if (video_.probe_header()) break;
    }
    return demuxer_.is_open();
}

void UrgalMpeg1DecoderCore::close() {
    demuxer_.close();
    video_.reset();
    audio_.reset();
    last_video_pts_ = 0.0;
}

bool UrgalMpeg1DecoderCore::seek_start() {
    if (!demuxer_.reset()) return false;
    video_.reset();
    audio_.reset();
    last_video_pts_ = 0.0;
    return true;
}

bool UrgalMpeg1DecoderCore::pump_video() {
    MpegPsDemuxer::TimedChunk chunk;
    if (!demuxer_.pop_video_chunk(chunk)) {
        video_.set_eof();
        return false;
    }
    video_.feed_data(chunk.data.data(), chunk.data.size(), chunk.pts);
    return true;
}

bool UrgalMpeg1DecoderCore::pump_audio() {
    MpegPsDemuxer::TimedChunk chunk;
    if (!demuxer_.pop_audio_chunk(chunk)) {
        return false;
    }
    audio_.feed_data(chunk.data.data(), chunk.data.size(), chunk.pts);
    return true;
}

bool UrgalMpeg1DecoderCore::decode_video_frame_rgba(std::vector<uint8_t>& rgba_out) {
    while (true) {
        if (video_.decode_frame_rgba(rgba_out, &last_video_pts_)) {
            return true;
        }
        if (!pump_video()) {
            // Try one final flush after EOF
            return video_.decode_frame_rgba(rgba_out, &last_video_pts_);
        }
    }
}

size_t UrgalMpeg1DecoderCore::decode_audio_pcm(std::vector<int16_t>& pcm_out, size_t min_stereo_samples) {
    pcm_out.clear();
    // Playback normally requests about one MP2 frame at a time. Bound bulk
    // requests as well, including the final whole frame decoded below.
    constexpr size_t max_batch_frames = 256 * 1024;
    if (min_stereo_samples > max_batch_frames) return 0;
    while (pcm_out.size() / 2 < min_stereo_samples) {
        if (audio_.decode_frame_pcm(pcm_out)) {
            continue;
        }
        if (!pump_audio()) {
            break;
        }
    }
    return pcm_out.size() / 2;
}

} // namespace urgal::mpeg1
