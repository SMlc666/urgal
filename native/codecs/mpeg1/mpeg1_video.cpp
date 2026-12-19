#include "mpeg1_video.hpp"
#include "mpeg1_kernels.hpp"

#include <algorithm>
#include <cstring>

namespace urgal::mpeg1 {

namespace {

// ISO/IEC 11172-2 Default Intra Quantizer Matrix (in zigzag order? No, in raster order;
// note: sequence header stores custom matrices in zigzag order, so we map via ZIGZAG when loading!)
constexpr uint8_t DEFAULT_INTRA_QUANT[64] = {
     8, 16, 19, 22, 26, 27, 29, 34,
    16, 16, 22, 24, 27, 29, 34, 37,
    19, 22, 26, 27, 29, 34, 34, 38,
    22, 22, 26, 27, 29, 34, 37, 40,
    22, 26, 27, 29, 32, 35, 40, 48,
    26, 27, 29, 32, 35, 40, 48, 58,
    26, 27, 29, 34, 38, 46, 56, 69,
    27, 29, 35, 38, 46, 56, 69, 83
};

constexpr uint8_t ZIGZAG[64] = {
     0,  1,  8, 16,  9,  2,  3, 10,
    17, 24, 32, 25, 18, 11,  4,  5,
    12, 19, 26, 33, 40, 48, 41, 34,
    27, 20, 13,  6,  7, 14, 21, 28,
    35, 42, 49, 56, 57, 50, 43, 36,
    29, 22, 15, 23, 30, 37, 44, 51,
    58, 59, 52, 45, 38, 31, 39, 46,
    53, 60, 61, 54, 47, 55, 62, 63
};

constexpr double FRAME_RATES[16] = {
    30.0, 23.976023976, 24.0, 25.0, 29.97002997, 30.0, 50.0, 59.94005994, 60.0,
    30.0, 30.0, 30.0, 30.0, 30.0, 30.0, 30.0
};

enum MbFlags {
    MB_QUANT      = 1 << 0,
    MB_MOTION_FWD = 1 << 1,
    MB_MOTION_BWD = 1 << 2,
    MB_PATTERN    = 1 << 3,
    MB_INTRA      = 1 << 4
};

struct VlcCode {
    uint16_t code;
    uint8_t bits;
    int16_t val;
};

// Generic small VLC lookup (matches MSB-aligned prefix against peeked bits)
template <size_t N>
int lookup_vlc(uint32_t bits16, const VlcCode (&table)[N], int& out_len) {
    for (size_t i = 0; i < N; ++i) {
        uint8_t b = table[i].bits;
        if ((bits16 >> (16 - b)) == table[i].code) {
            out_len = b;
            return table[i].val;
        }
    }
    out_len = 0;
    return -9999;
}

// ISO/IEC 11172-2 Table B.1: Macroblock Address Increment
// val = 1..33, 34 = stuffing (00000001111), 35 = escape +33 (00000001000)
constexpr VlcCode VLC_MB_ADDR_INC[] = {
    {0x1, 1, 1},
    {0x3, 3, 2}, {0x2, 3, 3},
    {0x3, 4, 4}, {0x2, 4, 5},
    {0x3, 5, 6}, {0x2, 5, 7},
    {0x7, 7, 8}, {0x6, 7, 9},
    {0xB, 8, 10}, {0xA, 8, 11}, {0x9, 8, 12}, {0x8, 8, 13}, {0x7, 8, 14}, {0x6, 8, 15},
    {0x17, 10, 16}, {0x16, 10, 17}, {0x15, 10, 18}, {0x14, 10, 19}, {0x13, 10, 20}, {0x12, 10, 21},
    {0x23, 11, 22}, {0x22, 11, 23}, {0x21, 11, 24}, {0x20, 11, 25}, {0x1F, 11, 26}, {0x1E, 11, 27},
    {0x1D, 11, 28}, {0x1C, 11, 29}, {0x1B, 11, 30}, {0x1A, 11, 31}, {0x19, 11, 32}, {0x18, 11, 33},
    {0x0F, 11, 34}, // macroblock_stuffing
    {0x08, 11, 35}  // macroblock_escape (+33)
};

// Table B.2a: I-picture MB type
constexpr VlcCode VLC_MB_TYPE_I[] = {
    {0x1, 1, MB_INTRA},
    {0x1, 2, MB_INTRA | MB_QUANT}
};

// Table B.2b: P-picture MB type
constexpr VlcCode VLC_MB_TYPE_P[] = {
    {0x1, 1, MB_MOTION_FWD | MB_PATTERN},
    {0x1, 2, MB_PATTERN},
    {0x1, 3, MB_MOTION_FWD},
    {0x3, 5, MB_INTRA},
    {0x2, 5, MB_MOTION_FWD | MB_PATTERN | MB_QUANT},
    {0x1, 5, MB_PATTERN | MB_QUANT},
    {0x1, 6, MB_INTRA | MB_QUANT}
};

// Table B.2c: B-picture MB type
constexpr VlcCode VLC_MB_TYPE_B[] = {
    {0x2, 2, MB_MOTION_FWD | MB_MOTION_BWD},
    {0x3, 2, MB_MOTION_FWD | MB_MOTION_BWD | MB_PATTERN},
    {0x2, 3, MB_MOTION_BWD},
    {0x3, 3, MB_MOTION_BWD | MB_PATTERN},
    {0x2, 4, MB_MOTION_FWD},
    {0x3, 4, MB_MOTION_FWD | MB_PATTERN},
    {0x3, 5, MB_INTRA},
    {0x2, 5, MB_MOTION_FWD | MB_MOTION_BWD | MB_PATTERN | MB_QUANT},
    {0x3, 6, MB_MOTION_FWD | MB_PATTERN | MB_QUANT},
    {0x2, 6, MB_MOTION_BWD | MB_PATTERN | MB_QUANT},
    {0x1, 6, MB_INTRA | MB_QUANT}
};

// Table B.4: Motion Vector Code (-16 .. +16)
constexpr VlcCode VLC_MOTION[] = {
    {0x1, 1, 0},
    {0x2, 3, 1}, {0x3, 3, -1},
    {0x2, 4, 2}, {0x3, 4, -2},
    {0x2, 5, 3}, {0x3, 5, -3},
    {0x6, 7, 4}, {0x7, 7, -4},
    {0xA, 8, 5}, {0xB, 8, -5},
    {0x8, 8, 6}, {0x9, 8, -6},
    {0x6, 8, 7}, {0x7, 8, -7},
    {0x16, 10, 8}, {0x17, 10, -8},
    {0x14, 10, 9}, {0x15, 10, -9},
    {0x12, 10, 10}, {0x13, 10, -10},
    {0x22, 11, 11}, {0x23, 11, -11},
    {0x20, 11, 12}, {0x21, 11, -12},
    {0x1E, 11, 13}, {0x1F, 11, -13},
    {0x1C, 11, 14}, {0x1D, 11, -14},
    {0x1A, 11, 15}, {0x1B, 11, -15},
    {0x18, 11, 16}, {0x19, 11, -16}
};

// Table B.9: Coded Block Pattern (CBP 1..63)
constexpr VlcCode VLC_CBP[] = {
    {0x7, 3, 60},
    {0xD, 4, 4}, {0xC, 4, 8}, {0xB, 4, 16}, {0xA, 4, 32},
    {0x13, 5, 12}, {0x12, 5, 48}, {0x11, 5, 20}, {0x10, 5, 40},
    {0x0F, 5, 28}, {0x0E, 5, 44}, {0x0D, 5, 52}, {0x0C, 5, 56},
    {0x0B, 5, 1}, {0x0A, 5, 61}, {0x09, 5, 2}, {0x08, 5, 62},
    {0x0F, 6, 24}, {0x0E, 6, 36}, {0x0D, 6, 3}, {0x0C, 6, 63},
    {0x17, 7, 5}, {0x16, 7, 9}, {0x15, 7, 17}, {0x14, 7, 33},
    {0x13, 7, 6}, {0x12, 7, 10}, {0x11, 7, 18}, {0x10, 7, 34},
    {0x1F, 8, 7}, {0x1E, 8, 11}, {0x1D, 8, 19}, {0x1C, 8, 35},
    {0x1B, 8, 13}, {0x1A, 8, 49}, {0x19, 8, 21}, {0x18, 8, 41},
    {0x17, 8, 14}, {0x16, 8, 50}, {0x15, 8, 22}, {0x14, 8, 42},
    {0x13, 8, 15}, {0x12, 8, 51}, {0x11, 8, 23}, {0x10, 8, 43},
    {0x0F, 8, 25}, {0x0E, 8, 37}, {0x0D, 8, 26}, {0x0C, 8, 38},
    {0x0B, 8, 29}, {0x0A, 8, 45}, {0x09, 8, 53}, {0x08, 8, 57},
    {0x07, 8, 30}, {0x06, 8, 46}, {0x05, 8, 54}, {0x04, 8, 58},
    {0x07, 9, 31}, {0x06, 9, 47}, {0x05, 9, 55}, {0x04, 9, 59},
    {0x03, 9, 27}, {0x02, 9, 39}
};

// Table B.12: DCT DC Size Luminance (0..8)
constexpr VlcCode VLC_DC_LUM[] = {
    {0x4, 3, 0}, {0x0, 2, 1}, {0x1, 2, 2}, {0x5, 3, 3}, {0x6, 3, 4},
    {0xE, 4, 5}, {0x1E, 5, 6}, {0x3E, 6, 7}, {0x7E, 7, 8}
};

// Table B.13: DCT DC Size Chrominance (0..8)
constexpr VlcCode VLC_DC_CHR[] = {
    {0x0, 2, 0}, {0x1, 2, 1}, {0x2, 2, 2}, {0x6, 3, 3}, {0xE, 4, 4},
    {0x1E, 5, 5}, {0x3E, 6, 6}, {0x7E, 7, 7}, {0xFE, 8, 8}
};

// Table B.14: DCT Coefficients (run, level) without sign bit!
// Special val: -1 = EOB, -2 = ESCAPE; otherwise val = (run << 8) | level.
// Note: For non-intra first coeff, bit '1' (1 bit) -> (0, 1) + sign; for next coeff, '10' (2 bits) -> EOB, '11' (2 bits) -> (0, 1) + sign.
struct DctVlc {
    uint16_t code;
    uint8_t bits;
    uint8_t run;
    uint8_t level;
};

constexpr DctVlc VLC_DCT_B14[] = {
    // 3..6 bits (excluding EOB '10' and '11' handled directly)
    {0x03, 3, 1, 1},
    {0x04, 4, 0, 2}, {0x05, 4, 2, 1},
    {0x05, 5, 0, 3}, {0x06, 5, 4, 1}, {0x07, 5, 3, 1},
    {0x04, 6, 7, 1}, {0x05, 6, 6, 1}, {0x06, 6, 1, 2}, {0x07, 6, 5, 1},
    // 7 bits
    {0x04, 7, 2, 2}, {0x05, 7, 9, 1}, {0x06, 7, 0, 4}, {0x07, 7, 8, 1},
    // 8 bits
    {0x20, 8, 13, 1}, {0x21, 8, 0, 6}, {0x22, 8, 12, 1}, {0x23, 8, 11, 1},
    {0x24, 8, 3, 2},  {0x25, 8, 1, 3}, {0x26, 8, 0, 5},  {0x27, 8, 10, 1},
    // 10 bits
    {0x08, 10, 16, 1}, {0x09, 10, 5, 2}, {0x0A, 10, 0, 7}, {0x0B, 10, 2, 3},
    {0x0C, 10, 1, 4},  {0x0D, 10, 15, 1},{0x0E, 10, 14, 1},{0x0F, 10, 4, 2},
    // 12 bits
    {0x10, 12, 0, 11}, {0x11, 12, 8, 2}, {0x12, 12, 4, 3}, {0x13, 12, 0, 10},
    {0x14, 12, 2, 4},  {0x15, 12, 7, 2}, {0x16, 12, 21, 1},{0x17, 12, 20, 1},
    {0x18, 12, 0, 9},  {0x19, 12, 19, 1},{0x1A, 12, 18, 1},{0x1B, 12, 1, 5},
    {0x1C, 12, 3, 3},  {0x1D, 12, 0, 8}, {0x1E, 12, 6, 2}, {0x1F, 12, 17, 1},
    // 13 bits
    {0x10, 13, 10, 2}, {0x11, 13, 9, 2}, {0x12, 13, 5, 3}, {0x13, 13, 3, 4},
    {0x14, 13, 2, 5},  {0x15, 13, 1, 7}, {0x16, 13, 1, 6}, {0x17, 13, 0, 15},
    {0x18, 13, 0, 14}, {0x19, 13, 0, 13},{0x1A, 13, 0, 12},{0x1B, 13, 26, 1},
    {0x1C, 13, 25, 1}, {0x1D, 13, 24, 1},{0x1E, 13, 23, 1},{0x1F, 13, 22, 1},
    // 14 bits
    {0x10, 14, 0, 31}, {0x11, 14, 0, 30},{0x12, 14, 0, 29},{0x13, 14, 0, 28},
    {0x14, 14, 0, 27}, {0x15, 14, 0, 26},{0x16, 14, 0, 25},{0x17, 14, 0, 24},
    {0x18, 14, 0, 23}, {0x19, 14, 0, 22},{0x1A, 14, 0, 21},{0x1B, 14, 0, 20},
    {0x1C, 14, 0, 19}, {0x1D, 14, 0, 18},{0x1E, 14, 0, 17},{0x1F, 14, 0, 16},
    // 15 bits
    {0x10, 15, 0, 40}, {0x11, 15, 0, 39},{0x12, 15, 0, 38},{0x13, 15, 0, 37},
    {0x14, 15, 0, 36}, {0x15, 15, 0, 35},{0x16, 15, 0, 34},{0x17, 15, 0, 33},
    {0x18, 15, 0, 32}, {0x19, 15, 1, 14},{0x1A, 15, 1, 13},{0x1B, 15, 1, 12},
    {0x1C, 15, 1, 11}, {0x1D, 15, 1, 10},{0x1E, 15, 1, 9}, {0x1F, 15, 1, 8},
    // 16 bits
    {0x10, 16, 1, 18}, {0x11, 16, 1, 17},{0x12, 16, 1, 16},{0x13, 16, 1, 15},
    {0x14, 16, 6, 3},  {0x15, 16, 16, 2},{0x16, 16, 15, 2},{0x17, 16, 14, 2},
    {0x18, 16, 13, 2}, {0x19, 16, 12, 2},{0x1A, 16, 11, 2},{0x1B, 16, 31, 1},
    {0x1C, 16, 30, 1}, {0x1D, 16, 29, 1},{0x1E, 16, 28, 1},{0x1F, 16, 27, 1}
};

static inline int clamp_i(int v, int lo, int hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

static inline int floor_div2(int v) {
    return (v >= 0) ? (v >> 1) : -((-v + 1) >> 1);
}

static inline int16_t oddify_clamp(int val) {
    if (val > 0) {
        if ((val & 1) == 0) val -= 1;
        if (val > 2047) val = 2047;
    } else if (val < 0) {
        if ((val & 1) == 0) val += 1;
        if (val < -2048) val = -2048;
    }
    return static_cast<int16_t>(val);
}

} // namespace

uint32_t Mpeg1VideoDecoder::BitReader::peek_bits(int n) const {
    if (n <= 0) return 0;
    uint32_t res = 0;
    size_t pos = bit_pos;
    for (int i = 0; i < n; ++i) {
        res <<= 1;
        size_t byte_idx = pos >> 3;
        if (byte_idx < size) {
            res |= (data[byte_idx] >> (7 - (pos & 7))) & 1u;
        }
        ++pos;
    }
    return res;
}

uint32_t Mpeg1VideoDecoder::BitReader::read_bits(int n) {
    uint32_t v = peek_bits(n);
    bit_pos += static_cast<size_t>(n);
    return v;
}

Mpeg1VideoDecoder::Mpeg1VideoDecoder() {
    reset();
}

void Mpeg1VideoDecoder::reset() {
    es_buf_.clear();
    es_pos_ = 0;
    eof_ = false;
    flushed_ = false;
    last_fed_pts_ = 0.0;
    frame_index_ = 0;
    has_seq_header_ = false;
    width_ = 0;
    height_ = 0;
    mb_width_ = 0;
    mb_height_ = 0;
    fps_ = 30.0;
    std::memcpy(intra_quant_, DEFAULT_INTRA_QUANT, 64);
    std::memset(non_intra_quant_, 16, 64);
    ref_fwd_.valid = false;
    ref_bwd_.valid = false;
    cur_b_.valid = false;
    emit_buf_.valid = false;
    has_pending_bwd_ = false;
}

void Mpeg1VideoDecoder::feed_data(const uint8_t* data, size_t len, double pts) {
    if (es_pos_ > 0) {
        if (es_pos_ < es_buf_.size()) {
            size_t rem = es_buf_.size() - es_pos_;
            std::memmove(es_buf_.data(), es_buf_.data() + es_pos_, rem);
            es_buf_.resize(rem);
        } else {
            es_buf_.clear();
        }
        es_pos_ = 0;
    }
    if (len > 0) {
        es_buf_.insert(es_buf_.end(), data, data + len);
    }
    if (pts >= 0.0) {
        last_fed_pts_ = pts;
    }
}

void Mpeg1VideoDecoder::set_eof() {
    eof_ = true;
}

bool Mpeg1VideoDecoder::find_next_start_code(size_t& out_pos, uint8_t& out_code, size_t search_from) const {
    for (size_t i = search_from; i + 3 < es_buf_.size(); ++i) {
        if (es_buf_[i] == 0x00 && es_buf_[i + 1] == 0x00 && es_buf_[i + 2] == 0x01) {
            out_pos = i;
            out_code = es_buf_[i + 3];
            return true;
        }
    }
    return false;
}

bool Mpeg1VideoDecoder::parse_sequence_header(const uint8_t* data, size_t len) {
    if (len < 12) return false;
    BitReader br{data, len, 32}; // skip 00 00 01 B3
    int w = static_cast<int>(br.read_bits(12));
    int h = static_cast<int>(br.read_bits(12));
    br.skip_bits(4); // aspect_ratio
    int fr_code = static_cast<int>(br.read_bits(4));
    br.skip_bits(18); // bit_rate
    br.skip_bits(1);  // marker
    br.skip_bits(10); // vbv_buffer_size
    br.skip_bits(1);  // constrained_parameters_flag

    bool load_intra = br.read_bits(1) != 0;
    if (load_intra) {
        if (br.bits_left() < 64 * 8) return false;
        for (int i = 0; i < 64; ++i) {
            intra_quant_[ZIGZAG[i]] = static_cast<uint8_t>(br.read_bits(8));
        }
    } else {
        std::memcpy(intra_quant_, DEFAULT_INTRA_QUANT, 64);
    }

    bool load_non_intra = br.read_bits(1) != 0;
    if (load_non_intra) {
        if (br.bits_left() < 64 * 8) return false;
        for (int i = 0; i < 64; ++i) {
            non_intra_quant_[ZIGZAG[i]] = static_cast<uint8_t>(br.read_bits(8));
        }
    } else {
        std::memset(non_intra_quant_, 16, 64);
    }

    if (w <= 0 || h <= 0 || w > 4096 || h > 4096) return false;
    if (!has_seq_header_ || w != width_ || h != height_) {
        width_ = w;
        height_ = h;
        mb_width_ = (w + 15) / 16;
        mb_height_ = (h + 15) / 16;
        ref_fwd_.allocate(w, h);
        ref_bwd_.allocate(w, h);
        cur_b_.allocate(w, h);
        emit_buf_.allocate(w, h);
    }
    fps_ = FRAME_RATES[fr_code & 15];
    has_seq_header_ = true;
    return true;
}

int Mpeg1VideoDecoder::read_vlc_mb_addr_inc(BitReader& br, int max_increment) {
    int total = 0;
    if (max_increment <= 0) return -1;
    while (br.bits_left() > 0) {
        int len = 0;
        const int val = lookup_vlc(br.peek_bits(16), VLC_MB_ADDR_INC, len);
        if (len <= 0 || static_cast<size_t>(len) > br.bits_left()) return -1;
        br.skip_bits(len);
        if (val == 34) continue; // Stuffing.
        if (val == 35) { // Escape; at least one final macroblock remains.
            if (max_increment - total <= 33) return -1;
            total += 33;
            continue;
        }
        if (val <= 0 || val > max_increment - total) return -1;
        return total + val;
    }
    return -1;
}

int Mpeg1VideoDecoder::read_vlc_mb_type(BitReader& br, int pic_type) {
    uint32_t p = br.peek_bits(16);
    int len = 0;
    int val = -1;
    if (pic_type == 1) val = lookup_vlc(p, VLC_MB_TYPE_I, len);
    else if (pic_type == 2) val = lookup_vlc(p, VLC_MB_TYPE_P, len);
    else if (pic_type == 3) val = lookup_vlc(p, VLC_MB_TYPE_B, len);
    if (len == 0) return -1;
    br.skip_bits(len);
    return val;
}

int Mpeg1VideoDecoder::read_vlc_motion_code(BitReader& br) {
    uint32_t p = br.peek_bits(16);
    int len = 0;
    int val = lookup_vlc(p, VLC_MOTION, len);
    if (len == 0) return 0;
    br.skip_bits(len);
    return val;
}

int Mpeg1VideoDecoder::read_vlc_cbp(BitReader& br) {
    uint32_t p = br.peek_bits(16);
    int len = 0;
    int val = lookup_vlc(p, VLC_CBP, len);
    if (len == 0) return 0;
    br.skip_bits(len);
    return val;
}

int Mpeg1VideoDecoder::read_vlc_dc_size(BitReader& br, bool is_chroma) {
    uint32_t p = br.peek_bits(16);
    int len = 0;
    int val = is_chroma ? lookup_vlc(p, VLC_DC_CHR, len) : lookup_vlc(p, VLC_DC_LUM, len);
    if (len == 0) return 0;
    br.skip_bits(len);
    return val;
}

int Mpeg1VideoDecoder::read_dc_diff(BitReader& br, bool is_chroma) {
    int sz = read_vlc_dc_size(br, is_chroma);
    if (sz == 0) return 0;
    int diff = static_cast<int>(br.read_bits(sz));
    if ((diff & (1 << (sz - 1))) == 0) {
        diff -= (1 << sz) - 1;
    }
    return diff;
}

bool Mpeg1VideoDecoder::read_dct_coeff(BitReader& br, bool is_first, int& run, int& level) {
    uint32_t p = br.peek_bits(16);
    // Fast-path: top 2 bits
    if (is_first) {
        if (p & 0x8000u) {
            br.skip_bits(1);
            int sign = static_cast<int>(br.read_bits(1));
            run = 0;
            level = sign ? -1 : 1;
            return true;
        }
    } else {
        uint32_t top2 = p >> 14;
        if (top2 == 2) { // '10' = EOB
            br.skip_bits(2);
            return false;
        }
        if (top2 == 3) { // '11' = (0, 1)
            br.skip_bits(2);
            int sign = static_cast<int>(br.read_bits(1));
            run = 0;
            level = sign ? -1 : 1;
            return true;
        }
    }

    // Escape code: '000001' (6 bits)
    if ((p >> 10) == 1) {
        br.skip_bits(6);
        run = static_cast<int>(br.read_bits(6));
        int lv = static_cast<int>(br.read_bits(8));
        if (lv == 0) {
            level = static_cast<int>(br.read_bits(8));
        } else if (lv == 128) {
            level = static_cast<int>(br.read_bits(8)) - 256;
        } else if (lv > 128) {
            level = lv - 256;
        } else {
            level = lv;
        }
        return true;
    }

    // Standard Table B.14 lookup
    for (const auto& e : VLC_DCT_B14) {
        if ((p >> (16 - e.bits)) == e.code) {
            br.skip_bits(e.bits);
            int sign = static_cast<int>(br.read_bits(1));
            run = e.run;
            level = sign ? -static_cast<int>(e.level) : static_cast<int>(e.level);
            return true;
        }
    }
    return false;
}

void Mpeg1VideoDecoder::decode_intra_block(BitReader& br, int block_idx, int quant_scale,
                                           int dc_pred[3], int16_t out_block[64]) {
    std::memset(out_block, 0, 64 * sizeof(int16_t));
    int cc = (block_idx < 4) ? 0 : (block_idx == 4 ? 1 : 2);
    int diff = read_dc_diff(br, cc != 0);
    dc_pred[cc] += diff;
    out_block[0] = static_cast<int16_t>(clamp_i(dc_pred[cc] * 8, -2048, 2047));

    int idx = 0;
    int run = 0, level = 0;
    while (br.bits_left() > 0 && read_dct_coeff(br, false, run, level)) {
        idx += run + 1;
        if (idx >= 64) break;
        int pos = ZIGZAG[idx];
        int val = (2 * level * quant_scale * static_cast<int>(intra_quant_[pos])) / 16;
        out_block[pos] = oddify_clamp(val);
    }
}

void Mpeg1VideoDecoder::decode_inter_block(BitReader& br, int quant_scale, int16_t out_block[64]) {
    std::memset(out_block, 0, 64 * sizeof(int16_t));
    int idx = -1;
    int run = 0, level = 0;
    bool first = true;
    while (br.bits_left() > 0 && read_dct_coeff(br, first, run, level)) {
        first = false;
        idx += run + 1;
        if (idx >= 64) break;
        int pos = ZIGZAG[idx];
        int sign = (level > 0) ? 1 : -1;
        int val = ((2 * level + sign) * quant_scale * static_cast<int>(non_intra_quant_[pos])) / 16;
        out_block[pos] = oddify_clamp(val);
    }
}

void Mpeg1VideoDecoder::apply_mc_macroblock(PlaneFrame& dst, const PlaneFrame& ref,
                                            int mb_x, int mb_y, int mv_x, int mv_y, bool avg) {
    if (!ref.valid) return;
    // Luma 16x16
    int max_x = dst.mb_width * 16 - 16;
    int max_y = dst.mb_height * 16 - 16;
    int lx = mb_x * 16 + floor_div2(mv_x);
    int ly = mb_y * 16 + floor_div2(mv_y);
    int hx = mv_x & 1;
    int hy = mv_y & 1;
    if (lx < 0) { lx = 0; hx = 0; }
    else if (lx > max_x) { lx = max_x; hx = 0; }
    else if (lx == max_x) { hx = 0; }
    if (ly < 0) { ly = 0; hy = 0; }
    else if (ly > max_y) { ly = max_y; hy = 0; }
    else if (ly == max_y) { hy = 0; }

    mc_block(dst.y.data() + mb_y * 16 * dst.y_stride + mb_x * 16, dst.y_stride,
             ref.y.data() + ly * ref.y_stride + lx, ref.y_stride,
             16, 16, hx, hy, avg);

    // Chroma 8x8 (MPEG-1: mv_chroma = mv_luma / 2 truncated toward zero)
    int cmv_x = mv_x / 2;
    int cmv_y = mv_y / 2;
    int cmax_x = dst.mb_width * 8 - 8;
    int cmax_y = dst.mb_height * 8 - 8;
    int cx = mb_x * 8 + floor_div2(cmv_x);
    int cy = mb_y * 8 + floor_div2(cmv_y);
    int chx = cmv_x & 1;
    int chy = cmv_y & 1;
    if (cx < 0) { cx = 0; chx = 0; }
    else if (cx > cmax_x) { cx = cmax_x; chx = 0; }
    else if (cx == cmax_x) { chx = 0; }
    if (cy < 0) { cy = 0; chy = 0; }
    else if (cy > cmax_y) { cy = cmax_y; chy = 0; }
    else if (cy == cmax_y) { chy = 0; }

    mc_block(dst.u.data() + mb_y * 8 * dst.uv_stride + mb_x * 8, dst.uv_stride,
             ref.u.data() + cy * ref.uv_stride + cx, ref.uv_stride,
             8, 8, chx, chy, avg);
    mc_block(dst.v.data() + mb_y * 8 * dst.uv_stride + mb_x * 8, dst.uv_stride,
             ref.v.data() + cy * ref.uv_stride + cx, ref.uv_stride,
             8, 8, chx, chy, avg);
}

void Mpeg1VideoDecoder::copy_macroblock(PlaneFrame& dst, const PlaneFrame& ref, int mb_x, int mb_y) {
    apply_mc_macroblock(dst, ref, mb_x, mb_y, 0, 0, false);
}

void Mpeg1VideoDecoder::decode_slice(BitReader& br, int slice_row, int picture_type,
                                     int fwd_f_code, int bwd_f_code, bool full_pel_fwd, bool full_pel_bwd,
                                     PlaneFrame& dst) {
    int quant_scale = static_cast<int>(br.read_bits(5));
    while (br.bits_left() > 0 && br.read_bits(1) == 1) {
        br.skip_bits(8); // extra_information_slice
    }

    int dc_pred[3] = {128, 128, 128};
    int recon_fwd_x = 0, recon_fwd_y = 0;
    int recon_bwd_x = 0, recon_bwd_y = 0;
    int prev_b_flags = 0;

    int mb_addr = (slice_row - 1) * mb_width_ - 1;
    const int total_mbs = mb_width_ * mb_height_;

    auto read_mv = [&](int f_code, int& recon_x, int& recon_y) {
        int r_size = f_code - 1;
        int f = 1 << r_size;
        int high = 16 * f - 1;
        int low = -16 * f;
        int range = 32 * f;

        auto update_comp = [&](int& recon) {
            int code = read_vlc_motion_code(br);
            int delta = code;
            if (f != 1 && code != 0) {
                int res = static_cast<int>(br.read_bits(r_size));
                if (code > 0) delta = (code - 1) * f + res + 1;
                else delta = -((-code - 1) * f + res + 1);
            }
            int v = recon + delta;
            if (v > high) v -= range;
            else if (v < low) v += range;
            recon = v;
        };
        update_comp(recon_x);
        update_comp(recon_y);
    };

    while (br.bits_left() >= 23 && br.peek_bits(23) != 0) {
        const int inc = read_vlc_mb_addr_inc(br, total_mbs - mb_addr - 1);
        if (inc <= 0) break;

        // Handle skipped macroblocks
        if (inc > 1) {
            dc_pred[0] = dc_pred[1] = dc_pred[2] = 128;
            if (picture_type == 2) {
                recon_fwd_x = recon_fwd_y = 0;
            }
            for (int s = 1; s < inc; ++s) {
                int skip_addr = mb_addr + s;
                if (skip_addr < 0 || skip_addr >= total_mbs) continue;
                int sx = skip_addr % mb_width_;
                int sy = skip_addr / mb_width_;
                if (picture_type == 2) {
                    copy_macroblock(dst, ref_fwd_, sx, sy);
                } else if (picture_type == 3) {
                    bool do_fwd = (prev_b_flags & MB_MOTION_FWD) != 0;
                    bool do_bwd = (prev_b_flags & MB_MOTION_BWD) != 0;
                    int fx = full_pel_fwd ? recon_fwd_x * 2 : recon_fwd_x;
                    int fy = full_pel_fwd ? recon_fwd_y * 2 : recon_fwd_y;
                    int bx = full_pel_bwd ? recon_bwd_x * 2 : recon_bwd_x;
                    int by = full_pel_bwd ? recon_bwd_y * 2 : recon_bwd_y;
                    if (do_fwd) apply_mc_macroblock(dst, ref_fwd_, sx, sy, fx, fy, false);
                    if (do_bwd) apply_mc_macroblock(dst, ref_bwd_, sx, sy, bx, by, do_fwd);
                }
            }
        }

        mb_addr += inc;
        if (mb_addr < 0 || mb_addr >= total_mbs) break;
        int mb_x = mb_addr % mb_width_;
        int mb_y = mb_addr / mb_width_;

        int mb_type = read_vlc_mb_type(br, picture_type);
        if (mb_type < 0) break;

        if (mb_type & MB_QUANT) {
            quant_scale = static_cast<int>(br.read_bits(5));
        }

        bool is_intra = (mb_type & MB_INTRA) != 0;
        bool has_fwd = (mb_type & MB_MOTION_FWD) != 0;
        bool has_bwd = (mb_type & MB_MOTION_BWD) != 0;

        if (is_intra) {
            recon_fwd_x = recon_fwd_y = 0;
            recon_bwd_x = recon_bwd_y = 0;
            prev_b_flags = 0;
        } else {
            dc_pred[0] = dc_pred[1] = dc_pred[2] = 128;
            if (picture_type == 2) {
                if (has_fwd) {
                    read_mv(fwd_f_code, recon_fwd_x, recon_fwd_y);
                } else {
                    recon_fwd_x = recon_fwd_y = 0;
                }
                int fx = full_pel_fwd ? recon_fwd_x * 2 : recon_fwd_x;
                int fy = full_pel_fwd ? recon_fwd_y * 2 : recon_fwd_y;
                apply_mc_macroblock(dst, ref_fwd_, mb_x, mb_y, fx, fy, false);
            } else if (picture_type == 3) {
                if (has_fwd) read_mv(fwd_f_code, recon_fwd_x, recon_fwd_y);
                if (has_bwd) read_mv(bwd_f_code, recon_bwd_x, recon_bwd_y);
                prev_b_flags = mb_type & (MB_MOTION_FWD | MB_MOTION_BWD);
                int fx = full_pel_fwd ? recon_fwd_x * 2 : recon_fwd_x;
                int fy = full_pel_fwd ? recon_fwd_y * 2 : recon_fwd_y;
                int bx = full_pel_bwd ? recon_bwd_x * 2 : recon_bwd_x;
                int by = full_pel_bwd ? recon_bwd_y * 2 : recon_bwd_y;
                if (has_fwd) apply_mc_macroblock(dst, ref_fwd_, mb_x, mb_y, fx, fy, false);
                if (has_bwd) apply_mc_macroblock(dst, ref_bwd_, mb_x, mb_y, bx, by, has_fwd);
            }
        }

        int cbp = is_intra ? 0x3F : 0;
        if (mb_type & MB_PATTERN) {
            cbp = read_vlc_cbp(br);
        }

        alignas(32) int16_t block[64];
        for (int b = 0; b < 6; ++b) {
            if ((cbp & (1 << (5 - b))) == 0) continue;
            if (is_intra) {
                decode_intra_block(br, b, quant_scale, dc_pred, block);
            } else {
                decode_inter_block(br, quant_scale, block);
            }
            uint8_t* plane_dst = nullptr;
            int stride = 0;
            if (b < 4) {
                int bx = mb_x * 16 + (b & 1) * 8;
                int by = mb_y * 16 + (b >> 1) * 8;
                plane_dst = dst.y.data() + by * dst.y_stride + bx;
                stride = dst.y_stride;
            } else if (b == 4) {
                plane_dst = dst.u.data() + mb_y * 8 * dst.uv_stride + mb_x * 8;
                stride = dst.uv_stride;
            } else {
                plane_dst = dst.v.data() + mb_y * 8 * dst.uv_stride + mb_x * 8;
                stride = dst.uv_stride;
            }
            idct_8x8(block, plane_dst, stride, is_intra);
        }
    }
}

bool Mpeg1VideoDecoder::decode_picture(const uint8_t* data, size_t len, double pts) {
    if (!has_seq_header_ || len < 8) return false;
    BitReader br{data, len, 32}; // skip 00 00 01 00
    int temp_ref = static_cast<int>(br.read_bits(10));
    (void)temp_ref;
    int pic_type = static_cast<int>(br.read_bits(3));
    br.skip_bits(16); // vbv_delay

    bool full_pel_fwd = false, full_pel_bwd = false;
    int fwd_f_code = 1, bwd_f_code = 1;
    if (pic_type == 2 || pic_type == 3) {
        full_pel_fwd = br.read_bits(1) != 0;
        fwd_f_code = static_cast<int>(br.read_bits(3));
        if (fwd_f_code == 0) fwd_f_code = 1;
    }
    if (pic_type == 3) {
        full_pel_bwd = br.read_bits(1) != 0;
        bwd_f_code = static_cast<int>(br.read_bits(3));
        if (bwd_f_code == 0) bwd_f_code = 1;
    }
    while (br.bits_left() > 0 && br.read_bits(1) == 1) {
        br.skip_bits(8); // extra_information_picture
    }

    if (pic_type < 1 || pic_type > 3) return false;

    // Frame reordering (display order):
    // - If I or P: previously buffered ref_bwd_ is ready to emit; shift ref_bwd_ -> ref_fwd_, decode into ref_bwd_.
    // - If B: decode into cur_b_ using ref_fwd_ and ref_bwd_, emit cur_b_ immediately.
    bool emitted = false;
    PlaneFrame* target = nullptr;
    if (pic_type == 1 || pic_type == 2) {
        if (has_pending_bwd_ && ref_bwd_.valid) {
            emit_buf_ = ref_bwd_;
            emitted = true;
            std::swap(ref_fwd_, ref_bwd_);
        }
        target = &ref_bwd_;
        has_pending_bwd_ = true;
    } else {
        target = &cur_b_;
    }

    target->valid = true;
    target->pts = (pts >= 0.0) ? pts : (static_cast<double>(frame_index_) / fps_);

    // Scan slices (start codes 0x01..0xAF) inside [data, data + len)
    size_t pos = 4;
    while (pos + 4 < len) {
        size_t sc = len;
        for (size_t i = pos; i + 3 < len; ++i) {
            if (data[i] == 0x00 && data[i + 1] == 0x00 && data[i + 2] == 0x01) {
                sc = i;
                break;
            }
        }
        if (sc >= len) break;
        uint8_t code = data[sc + 3];
        if (code >= 0x01 && code <= 0xAF) {
            // Find next start code for slice boundary
            size_t next_sc = len;
            for (size_t i = sc + 4; i + 3 < len; ++i) {
                if (data[i] == 0x00 && data[i + 1] == 0x00 && data[i + 2] == 0x01) {
                    next_sc = i;
                    break;
                }
            }
            BitReader sbr{data + sc + 4, next_sc - (sc + 4), 0};
            decode_slice(sbr, static_cast<int>(code), pic_type,
                         fwd_f_code, bwd_f_code, full_pel_fwd, full_pel_bwd, *target);
            pos = next_sc;
        } else {
            pos = sc + 4;
        }
    }

    if (pic_type == 3) {
        emit_buf_ = cur_b_;
        emitted = true;
    }
    if (emitted) {
        emit_buf_.pts = static_cast<double>(frame_index_) / fps_;
        ++frame_index_;
    }
    return emitted;
}

bool Mpeg1VideoDecoder::probe_header() {
    if (has_seq_header_) return true;
    size_t scan = es_pos_;
    while (true) {
        size_t sc_pos = 0;
        uint8_t code = 0;
        if (!find_next_start_code(sc_pos, code, scan)) return false;
        if (code == 0xB3) {
            size_t next_pos = 0;
            uint8_t next_code = 0;
            if (!find_next_start_code(next_pos, next_code, sc_pos + 4)) return false;
            return parse_sequence_header(es_buf_.data() + sc_pos, next_pos - sc_pos);
        }
        scan = sc_pos + 4;
    }
}

const Mpeg1VideoDecoder::PlaneFrame* Mpeg1VideoDecoder::decode_frame_yuv() {
    while (true) {
        size_t sc_pos = 0;
        uint8_t code = 0;
        if (!find_next_start_code(sc_pos, code, es_pos_)) {
            if (eof_ && !flushed_ && has_pending_bwd_ && ref_bwd_.valid) {
                flushed_ = true;
                emit_buf_ = ref_bwd_;
                emit_buf_.pts = static_cast<double>(frame_index_) / fps_;
                ++frame_index_;
                return &emit_buf_;
            }
            return nullptr;
        }

        if (code == 0xB3) { // Sequence Header
            size_t next_pos = 0;
            uint8_t next_code = 0;
            if (!find_next_start_code(next_pos, next_code, sc_pos + 4)) {
                if (!eof_) return nullptr;
                next_pos = es_buf_.size();
            }
            parse_sequence_header(es_buf_.data() + sc_pos, next_pos - sc_pos);
            es_pos_ = next_pos;
            continue;
        }

        if (code == 0x00) { // Picture Start
            // Locate the end of this picture: next start code that is NOT a slice (0x01..0xAF)
            size_t scan = sc_pos + 4;
            size_t pic_end = es_buf_.size();
            bool found_end = false;
            while (true) {
                size_t npos = 0;
                uint8_t ncode = 0;
                if (!find_next_start_code(npos, ncode, scan)) {
                    break;
                }
                if (ncode >= 0x01 && ncode <= 0xAF) {
                    scan = npos + 4;
                    continue;
                }
                pic_end = npos;
                found_end = true;
                break;
            }
            if (!found_end && !eof_) {
                return nullptr; // Wait for rest of picture data
            }
            bool got_frame = decode_picture(es_buf_.data() + sc_pos, pic_end - sc_pos, last_fed_pts_);
            es_pos_ = pic_end;
            if (got_frame) {
                return &emit_buf_;
            }
            continue;
        }

        if (code == 0xB7) { // Sequence End
            es_pos_ = sc_pos + 4;
            if (!flushed_ && has_pending_bwd_ && ref_bwd_.valid) {
                flushed_ = true;
                emit_buf_ = ref_bwd_;
                emit_buf_.pts = static_cast<double>(frame_index_) / fps_;
                ++frame_index_;
                return &emit_buf_;
            }
            continue;
        }

        // Skip GOP (0xB8), User Data (0xB2), Extension (0xB5), or stray slices before first picture
        es_pos_ = sc_pos + 4;
    }
}

bool Mpeg1VideoDecoder::decode_frame_rgba(std::vector<uint8_t>& rgba_out, double* out_pts) {
    const PlaneFrame* f = decode_frame_yuv();
    if (!f) return false;
    rgba_out.resize(static_cast<size_t>(f->width * f->height * 4));
    yuv420_to_rgba(f->y.data(), f->y_stride,
                   f->u.data(), f->uv_stride,
                   f->v.data(), f->uv_stride,
                   rgba_out.data(), f->width, f->height);
    if (out_pts) *out_pts = f->pts;
    return true;
}

} // namespace urgal::mpeg1
