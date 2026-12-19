#pragma once

#include <cstddef>
#include <cstdint>
#include <vector>

namespace urgal::mpeg1 {

// Clean-room ISO/IEC 11172-2 MPEG-1 Video Elementary Stream Decoder.
// Supports I, P, B frames, half-pel motion compensation, and display-order reordering.
class Mpeg1VideoDecoder {
public:
    struct PlaneFrame {
        int width = 0;
        int height = 0;
        int mb_width = 0;
        int mb_height = 0;
        int y_stride = 0;
        int uv_stride = 0;
        double pts = 0.0;
        bool valid = false;
        std::vector<uint8_t> y;
        std::vector<uint8_t> u;
        std::vector<uint8_t> v;

        void allocate(int w, int h) {
            width = w;
            height = h;
            mb_width = (w + 15) / 16;
            mb_height = (h + 15) / 16;
            y_stride = mb_width * 16;
            uv_stride = mb_width * 8;
            // Extra padding row/col for safe half-pel MC clamping
            y.assign(static_cast<size_t>((mb_height * 16 + 2) * y_stride), 16);
            u.assign(static_cast<size_t>((mb_height * 8 + 2) * uv_stride), 128);
            v.assign(static_cast<size_t>((mb_height * 8 + 2) * uv_stride), 128);
            valid = false;
        }
    };

    Mpeg1VideoDecoder();

    void reset();
    void feed_data(const uint8_t* data, size_t len, double pts = -1.0);
    void set_eof();

    // Parses sequence header if present in buffered stream.
    bool probe_header();
    bool has_header() const { return has_seq_header_; }
    int width() const { return width_; }
    int height() const { return height_; }
    double fps() const { return fps_; }

    // Decodes next display-order frame into rgba_out (size = width * height * 4).
    // Returns true if a frame was produced, false if more data is needed (or EOF).
    bool decode_frame_rgba(std::vector<uint8_t>& rgba_out, double* out_pts = nullptr);

    // Decodes next display-order frame and returns pointer to internal YUV420p PlaneFrame.
    const PlaneFrame* decode_frame_yuv();

private:
    // Bitstream helper over contiguous es_buf_
    struct BitReader {
        const uint8_t* data = nullptr;
        size_t size = 0;
        size_t bit_pos = 0;

        size_t bits_left() const { return bit_pos < size * 8 ? size * 8 - bit_pos : 0; }
        uint32_t peek_bits(int n) const;
        uint32_t read_bits(int n);
        void skip_bits(int n) { bit_pos += static_cast<size_t>(n); }
        void align_byte() { bit_pos = (bit_pos + 7) & ~static_cast<size_t>(7); }
    };

    struct VlcEntry {
        int16_t value;
        uint8_t bits;
    };

    bool find_next_start_code(size_t& out_pos, uint8_t& out_code, size_t search_from = 0) const;
    bool parse_sequence_header(const uint8_t* data, size_t len);
    bool decode_picture(const uint8_t* data, size_t len, double pts);
    void decode_slice(BitReader& br, int slice_row, int picture_type,
                      int fwd_f_code, int bwd_f_code, bool full_pel_fwd, bool full_pel_bwd,
                      PlaneFrame& dst);
    void decode_intra_block(BitReader& br, int block_idx, int quant_scale,
                            int dc_pred[3], int16_t out_block[64]);
    void decode_inter_block(BitReader& br, int quant_scale, int16_t out_block[64]);
    void apply_mc_macroblock(PlaneFrame& dst, const PlaneFrame& ref,
                             int mb_x, int mb_y, int mv_x, int mv_y, bool avg);
    void copy_macroblock(PlaneFrame& dst, const PlaneFrame& ref, int mb_x, int mb_y);

    int read_vlc_mb_addr_inc(BitReader& br, int max_increment);
    int read_vlc_mb_type(BitReader& br, int pic_type);
    int read_vlc_motion_code(BitReader& br);
    int read_vlc_cbp(BitReader& br);
    int read_vlc_dc_size(BitReader& br, bool is_chroma);
    int read_dc_diff(BitReader& br, bool is_chroma);
    bool read_dct_coeff(BitReader& br, bool is_first, int& run, int& level);

    std::vector<uint8_t> es_buf_;
    size_t es_pos_ = 0;
    bool eof_ = false;
    bool flushed_ = false;

    double last_fed_pts_ = 0.0;
    int64_t frame_index_ = 0;

    bool has_seq_header_ = false;
    int width_ = 0;
    int height_ = 0;
    int mb_width_ = 0;
    int mb_height_ = 0;
    double fps_ = 30.0;

    uint8_t intra_quant_[64];
    uint8_t non_intra_quant_[64];

    PlaneFrame ref_fwd_;
    PlaneFrame ref_bwd_;
    PlaneFrame cur_b_;
    PlaneFrame emit_buf_;
    bool has_pending_bwd_ = false;
};

} // namespace urgal::mpeg1
