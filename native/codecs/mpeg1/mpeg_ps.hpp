#pragma once

#include <cstdint>
#include <cstdio>
#include <cstring>
#include <deque>
#include <string>
#include <vector>

namespace urgal::mpeg1 {

// Clean-room ISO/IEC 11172-1 MPEG-1 Program Stream Demuxer.
// Extracts Elementary Video (0xE0..0xEF) and Audio (0xC0..0xDF) streams + 90 kHz PTS.
class MpegPsDemuxer {
public:
    struct TimedChunk {
        double pts = -1.0;
        std::vector<uint8_t> data;
    };

    bool open(const std::string& path) {
        close();
        fp_ = std::fopen(path.c_str(), "rb");
        if (!fp_) return false;
        std::fseek(fp_, 0, SEEK_END);
        file_size_ = static_cast<size_t>(std::ftell(fp_));
        std::fseek(fp_, 0, SEEK_SET);
        eof_ = false;
        buf_.clear();
        buf_pos_ = 0;
        video_pts_ = -1.0;
        audio_pts_ = -1.0;
        return true;
    }

    void close() {
        if (fp_) {
            std::fclose(fp_);
            fp_ = nullptr;
        }
        buf_.clear();
        buf_pos_ = 0;
        video_chunks_.clear();
        audio_chunks_.clear();
        eof_ = true;
    }

    bool reset() {
        if (!fp_) return false;
        std::fseek(fp_, 0, SEEK_SET);
        buf_.clear();
        buf_pos_ = 0;
        video_chunks_.clear();
        audio_chunks_.clear();
        eof_ = false;
        video_pts_ = -1.0;
        audio_pts_ = -1.0;
        return true;
    }

    bool is_open() const { return fp_ != nullptr; }
    bool is_eof() const { return eof_ && buf_pos_ >= buf_.size(); }

    // Demux packets until at least one chunk is pushed to target queue (or EOF).
    bool demux_next_packet() {
        if (!fp_) return false;
        while (true) {
            if (!ensure_bytes(4)) {
                eof_ = true;
                return false;
            }
            // Scan for 00 00 01 start code
            size_t found = buf_.size();
            for (size_t i = buf_pos_; i + 3 < buf_.size(); ++i) {
                if (buf_[i] == 0x00 && buf_[i + 1] == 0x00 && buf_[i + 2] == 0x01) {
                    found = i;
                    break;
                }
            }
            if (found >= buf_.size()) {
                // Keep last 3 bytes in case start code spans refill boundary
                if (buf_.size() > buf_pos_ + 3) {
                    buf_pos_ = buf_.size() - 3;
                }
                if (!refill()) {
                    eof_ = true;
                    return false;
                }
                continue;
            }
            buf_pos_ = found;
            if (!ensure_bytes(4)) return false;
            uint8_t code = buf_[buf_pos_ + 3];
            buf_pos_ += 4;

            if (code == 0xB9) { // Program End
                eof_ = true;
                return false;
            }
            if (code == 0xBA) { // Pack Header
                if (!ensure_bytes(1)) return false;
                uint8_t b0 = buf_[buf_pos_];
                if ((b0 & 0xC0) == 0x40) {
                    // MPEG-2 pack header (10 bytes + stuffing)
                    if (!ensure_bytes(10)) return false;
                    uint8_t stuff = buf_[buf_pos_ + 9] & 0x07;
                    buf_pos_ += 10;
                    if (!ensure_bytes(stuff)) return false;
                    buf_pos_ += stuff;
                } else {
                    // MPEG-1 pack header (8 bytes)
                    if (!ensure_bytes(8)) return false;
                    buf_pos_ += 8;
                }
                continue;
            }
            if (code < 0xBB) {
                continue;
            }
            // Packets with 16-bit length field (System 0xBB, Padding 0xBE, Private, Audio 0xC0..0xDF, Video 0xE0..0xEF)
            if (!ensure_bytes(2)) return false;
            uint16_t pkt_len = (static_cast<uint16_t>(buf_[buf_pos_]) << 8) | buf_[buf_pos_ + 1];
            buf_pos_ += 2;
            if (!ensure_bytes(pkt_len)) return false;
            size_t pkt_end = buf_pos_ + pkt_len;

            bool is_video = (code >= 0xE0 && code <= 0xEF);
            bool is_audio = (code >= 0xC0 && code <= 0xDF);
            if (!is_video && !is_audio) {
                buf_pos_ = pkt_end;
                continue;
            }

            // Parse MPEG-1 / MPEG-2 PES header to extract PTS and payload start
            double pts = -1.0;
            size_t p = buf_pos_;
            if (p < pkt_end && (buf_[p] & 0xC0) == 0x80) {
                // MPEG-2 PES
                if (p + 3 <= pkt_end) {
                    uint8_t flags = buf_[p + 1];
                    uint8_t hdr_len = buf_[p + 2];
                    if ((flags & 0x80) && p + 8 <= pkt_end) {
                        pts = decode_pts(&buf_[p + 3]);
                    }
                    p += 3 + hdr_len;
                }
            } else {
                // MPEG-1 PES
                while (p < pkt_end && buf_[p] == 0xFF) ++p; // stuffing bytes
                if (p < pkt_end && (buf_[p] & 0xC0) == 0x40) {
                    p += 2; // STD buffer scale & size
                }
                if (p < pkt_end) {
                    uint8_t b = buf_[p];
                    if ((b & 0xF0) == 0x20 && p + 5 <= pkt_end) {
                        pts = decode_pts(&buf_[p]);
                        p += 5;
                    } else if ((b & 0xF0) == 0x30 && p + 10 <= pkt_end) {
                        pts = decode_pts(&buf_[p]);
                        p += 10;
                    } else if (b == 0x0F) {
                        p += 1;
                    }
                }
            }

            if (p < pkt_end) {
                TimedChunk chunk;
                chunk.pts = pts;
                chunk.data.assign(buf_.begin() + p, buf_.begin() + pkt_end);
                if (is_video) {
                    if (pts >= 0.0) video_pts_ = pts;
                    video_chunks_.push_back(std::move(chunk));
                } else {
                    if (pts >= 0.0) audio_pts_ = pts;
                    audio_chunks_.push_back(std::move(chunk));
                }
                buf_pos_ = pkt_end;
                return true;
            }
            buf_pos_ = pkt_end;
        }
    }

    bool pop_video_chunk(TimedChunk& out) {
        while (video_chunks_.empty()) {
            if (!demux_next_packet()) return false;
        }
        out = std::move(video_chunks_.front());
        video_chunks_.pop_front();
        return true;
    }

    bool pop_audio_chunk(TimedChunk& out) {
        while (audio_chunks_.empty()) {
            if (!demux_next_packet()) return false;
        }
        out = std::move(audio_chunks_.front());
        audio_chunks_.pop_front();
        return true;
    }

private:
    static double decode_pts(const uint8_t* p) {
        uint64_t pts = (static_cast<uint64_t>(p[0] & 0x0E) << 29) |
                       (static_cast<uint64_t>(p[1]) << 22) |
                       (static_cast<uint64_t>(p[2] & 0xFE) << 14) |
                       (static_cast<uint64_t>(p[3]) << 7) |
                       (static_cast<uint64_t>(p[4] >> 1));
        return static_cast<double>(pts) / 90000.0;
    }

    bool refill() {
        if (!fp_ || eof_) return false;
        if (buf_pos_ > 0) {
            if (buf_pos_ < buf_.size()) {
                size_t rem = buf_.size() - buf_pos_;
                std::memmove(buf_.data(), buf_.data() + buf_pos_, rem);
                buf_.resize(rem);
            } else {
                buf_.clear();
            }
            buf_pos_ = 0;
        }
        size_t old_sz = buf_.size();
        buf_.resize(old_sz + 65536);
        size_t got = std::fread(buf_.data() + old_sz, 1, 65536, fp_);
        buf_.resize(old_sz + got);
        if (got == 0) {
            eof_ = true;
            return false;
        }
        return true;
    }

    bool ensure_bytes(size_t n) {
        while (buf_.size() - buf_pos_ < n) {
            if (!refill()) return false;
        }
        return true;
    }

    FILE* fp_ = nullptr;
    size_t file_size_ = 0;
    bool eof_ = true;
    std::vector<uint8_t> buf_;
    size_t buf_pos_ = 0;
    double video_pts_ = -1.0;
    double audio_pts_ = -1.0;
    std::deque<TimedChunk> video_chunks_;
    std::deque<TimedChunk> audio_chunks_;
};

} // namespace urgal::mpeg1
