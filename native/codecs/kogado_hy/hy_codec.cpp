#include "urgal_reader.hpp"
#include "hy_codec.hpp"
#include "../../include/urgal_manifest.hpp"
#include "../../include/urgal_codec_api.h"

#include <algorithm>
#include <array>
#include <cstring>
#include <fstream>

namespace urgal::hy {

namespace {

// Bound single decoded assets and the temporary buffers built from them.
constexpr size_t MAX_DECODE_BYTES = 128u * 1024u * 1024u;

// Exact 257-entry initial frequency table from SR.exe .data @ 0x005c5320 (sum == 4096)
constexpr std::array<uint16_t, 257> COCOTTE_INIT_FREQ = {
    1400, 640, 320, 240, 160, 120, 80, 64, 48, 40, 32, 24, 20, 20, 20, 20,
    16, 16, 16, 16, 12, 12, 12, 12, 12, 12, 8, 8, 8, 8, 8, 8,
    6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6,
    5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5,
    4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4,
    4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4,
    3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,
    3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,
    3, 3, 3, 3, 3, 3, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
    2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
    2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
    2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
    2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
    2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
    2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
    2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
    2
};

constexpr std::array<int32_t, 16> MSM6258_DELTA_MUL = {
    2, 6, 10, 14, 18, 22, 26, 30, -2, -6, -10, -14, -18, -22, -26, -30
};

constexpr std::array<int32_t, 49> MSM6258_STEP_TABLE = {
    16, 17, 19, 21, 23, 25, 28, 31, 34, 37, 41, 45, 50, 55, 60, 66,
    73, 80, 88, 97, 107, 118, 130, 143, 157, 173, 190, 209, 230, 253, 279, 307,
    337, 371, 408, 449, 494, 544, 598, 658, 724, 796, 876, 963, 1060, 1166, 1282, 1411,
    1552
};

constexpr std::array<int32_t, 16> MSM6258_INDEX_DELTA = {
    -1, -1, -1, -1, 2, 4, 6, 8, -1, -1, -1, -1, 2, 4, 6, 8
};

constexpr uint16_t read_u16_le(const uint8_t* p) {
    return static_cast<uint16_t>(p[0]) | (static_cast<uint16_t>(p[1]) << 8);
}

constexpr uint32_t read_u32_le(const uint8_t* p) {
    return static_cast<uint32_t>(p[0]) |
           (static_cast<uint32_t>(p[1]) << 8) |
           (static_cast<uint32_t>(p[2]) << 16) |
           (static_cast<uint32_t>(p[3]) << 24);
}

constexpr uint64_t read_u64_le(const uint8_t* p) {
    return static_cast<uint64_t>(read_u32_le(p)) |
           (static_cast<uint64_t>(read_u32_le(p + 4)) << 32);
}

std::array<uint16_t, 256> make_crc_table() {
    std::array<uint16_t, 256> tbl{};
    for (uint32_t i = 0; i < 256; ++i) {
        uint16_t v = static_cast<uint16_t>(i);
        for (int b = 0; b < 8; ++b) {
            if (v & 1) {
                v = static_cast<uint16_t>((v >> 1) ^ 0x8408u);
            } else {
                v >>= 1;
            }
        }
        tbl[i] = v;
    }
    return tbl;
}

const std::array<uint16_t, 256> CRC_TABLE = make_crc_table();

struct QsModel {
    static constexpr int N = 257;
    static constexpr int LG_TOTF = 12;
    static constexpr uint32_t TOTF = 1u << LG_TOTF;
    static constexpr int TARGET_RESCALE = 2000;
    static constexpr int SEARCH_SHIFT = LG_TOTF - 9;

    std::array<uint16_t, N + 1> cf{};
    std::array<uint16_t, N> newf{};
    std::array<uint16_t, 513> search{};
    int rescale = 0;
    int nextleft = 0;
    int left = 0;
    int incr = 0;

    QsModel() { reset(); }

    void reset() {
        cf.fill(0);
        cf[N] = static_cast<uint16_t>(TOTF);
        newf = COCOTTE_INIT_FREQ;
        search.fill(0);
        search[512] = N - 1;
        rescale = (N >> 4) | 2;
        nextleft = 0;
        left = 0;
        incr = 0;
        do_rescale();
    }

    void do_rescale() {
        if (nextleft) {
            incr += 1;
            left = nextleft;
            nextleft = 0;
            return;
        }
        if (rescale < TARGET_RESCALE) {
            rescale <<= 1;
            if (rescale > TARGET_RESCALE) {
                rescale = TARGET_RESCALE;
            }
        }
        int f = cf[N];
        int missing = f;
        for (int i = N - 1; i > 0; --i) {
            int v = newf[i];
            f -= v;
            cf[i] = static_cast<uint16_t>(f);
            uint16_t nv = static_cast<uint16_t>((v >> 1) | 1);
            missing -= nv;
            newf[i] = nv;
        }
        uint16_t nv0 = static_cast<uint16_t>((newf[0] >> 1) | 1);
        newf[0] = nv0;
        missing -= nv0;
        incr = missing / rescale;
        nextleft = missing % rescale;
        left = rescale - nextleft;

        for (int i = N - 1; i >= 0; --i) {
            int end = (cf[i + 1] - 1) >> SEARCH_SHIFT;
            int start = cf[i] >> SEARCH_SHIFT;
            for (int j = start; j <= end; ++j) {
                search[j] = static_cast<uint16_t>(i);
            }
        }
    }

    int get_sym(uint32_t lt_f) const {
        uint32_t idx = lt_f >> SEARCH_SHIFT;
        int lo = search[idx];
        int hi = search[idx + 1] + 1;
        while (lo + 1 < hi) {
            int mid = (lo + hi) >> 1;
            if (lt_f < cf[mid]) {
                hi = mid;
            } else {
                lo = mid;
            }
        }
        return lo;
    }

    void get_freq(int sym, uint32_t& sy_f, uint32_t& lt_f) const {
        lt_f = cf[sym];
        sy_f = cf[sym + 1] - lt_f;
    }

    void update(int sym) {
        if (left <= 0) {
            do_rescale();
        }
        --left;
        newf[sym] = static_cast<uint16_t>(newf[sym] + incr);
    }
};

static std::string to_lower_ascii(const std::string& s) {
    std::string r = s;
    for (char& c : r) {
        if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
    }
    return r;
}

} // namespace

uint16_t crc16(const uint8_t* data, size_t len, uint16_t init) {
    if (!data) return init;
    uint16_t crc = init;
    for (size_t i = 0; i < len; ++i) {
        crc = static_cast<uint16_t>(CRC_TABLE[(crc ^ data[i]) & 0xFFu] ^ (crc >> 8));
    }
    return crc;
}

std::vector<uint8_t> not_coding(const uint8_t* src, size_t len) {
    if (!src || len > MAX_DECODE_BYTES) return {};
    std::vector<uint8_t> out(len);
    for (size_t i = 0; i < len; ++i) {
        out[i] = static_cast<uint8_t>(src[i] ^ 0xFFu);
    }
    return out;
}

std::vector<uint8_t> cocotte_decode(const uint8_t* data, size_t total_in, size_t expected_size) {
    std::vector<uint8_t> out;
    if (!data || total_in == 0 || expected_size == 0 || expected_size > MAX_DECODE_BYTES) {
        return out;
    }
    out.reserve(expected_size);

    std::array<uint8_t, 256> mtf_table{};
    for (int i = 0; i < 256; ++i) mtf_table[i] = static_cast<uint8_t>(i);
    QsModel model;

    std::vector<uint8_t> buf;
    std::vector<uint32_t> T;
    size_t pos = 0;

    while (total_in - pos >= 4 && out.size() < expected_size) {
        uint16_t blk_len = read_u16_le(data + pos);
        uint16_t orig_len = read_u16_le(data + pos + 2);
        if (blk_len < 4 || blk_len > total_in - pos || orig_len == 0 ||
            orig_len > expected_size - out.size()) {
            return {};
        }
        const uint8_t* blk = data + pos;
        pos += blk_len;

        const size_t stage1_len = static_cast<size_t>(orig_len) + 2;
        buf.clear();
        buf.reserve(stage1_len);

        if (blk_len == orig_len + 6) {
            buf.assign(blk + 4, blk + 4 + stage1_len);
            model.reset();
        } else {
            const uint8_t* src = blk + 4;
            const size_t src_len = blk_len - 4;
            if (src_len < 2) return {};

            size_t spos = 2;
            uint8_t buf_byte = src[1];
            uint32_t low = buf_byte >> 1;
            uint32_t rng = 0x80u;
            bool eof_hit = false;

            while (buf.size() < stage1_len && !eof_hit) {
                while (rng <= 0x800000u) {
                    low = (low << 8) | ((static_cast<uint32_t>(buf_byte) & 1u) << 7);
                    if (spos < src_len) {
                        buf_byte = src[spos++];
                    } else {
                        buf_byte = 0;
                        eof_hit = true;
                    }
                    low |= (buf_byte >> 1);
                    rng <<= 8;
                }
                uint32_t help_v = rng >> 12;
                if (help_v == 0) break;
                uint32_t lt = low / help_v;
                if (lt >= 0x1000u) lt = 0xFFFu;
                int sym = model.get_sym(lt);
                uint32_t sy_f = 0, lt_f = 0;
                model.get_freq(sym, sy_f, lt_f);
                uint32_t tmp = help_v * lt_f;
                low -= tmp;
                if (lt_f + sy_f < 0x1000u) {
                    rng = help_v * sy_f;
                } else {
                    rng -= tmp;
                }
                if (sym == 0x100) {
                    break;
                }
                buf.push_back(static_cast<uint8_t>(sym));
                model.update(sym);
            }
        }

        if (buf.size() != stage1_len) return {};

        // Stage 2: Persistent Inverse MTF
        for (size_t i = 0; i < buf.size(); ++i) {
            uint8_t idx = buf[i];
            uint8_t val = mtf_table[idx];
            if (idx != 0) {
                std::memmove(mtf_table.data() + 1, mtf_table.data(), idx);
                mtf_table[0] = val;
            }
            buf[i] = val;
        }

        // Stage 3: Inverse BWT
        uint16_t primary = read_u16_le(buf.data());
        const uint8_t* L = buf.data() + 2;
        const size_t n = buf.size() - 2;
        if (primary >= n) return {};

        std::array<uint32_t, 256> counts{};
        for (size_t i = 0; i < n; ++i) counts[L[i]]++;

        std::array<uint32_t, 256> cum{};
        uint32_t sum = 0;
        for (int i = 0; i < 256; ++i) {
            sum += counts[i];
            cum[i] = sum;
        }

        T.resize(n);
        for (size_t i = n; i-- > 0;) {
            uint8_t b = L[i];
            T[--cum[b]] = static_cast<uint32_t>(i);
        }

        uint32_t idx = T[primary];
        for (size_t i = 0; i < orig_len; ++i) {
            out.push_back(L[idx]);
            idx = T[idx];
        }
    }

    if (out.size() != expected_size) return {};
    return out;
}

std::vector<uint8_t> mariel_decode(const uint8_t* src, size_t n, size_t expected_size) {
    std::vector<uint8_t> out;
    if (!src || expected_size == 0 || expected_size > MAX_DECODE_BYTES) return out;
    out.reserve(expected_size);

    size_t pos = 0;
    int bit_idx = 0;
    uint32_t flags = 0;
    uint32_t mask = 0x80000000u;

    while (out.size() < expected_size && pos < n) {
        if (bit_idx == 0) {
            if (n - pos < 4) break;
            flags = read_u32_le(src + pos);
            pos += 4;
            mask = 0x80000000u;
        }
        if ((flags & mask) == 0) {
            if (pos >= n) break;
            out.push_back(src[pos++]);
        } else {
            if (pos >= n) break;
            uint8_t ctrl = src[pos++];
            uint8_t len_nib = ctrl >> 4;
            uint8_t dist_nib = ctrl & 0x0Fu;

            uint32_t length = 0;
            if (len_nib == 0x0Fu) {
                if (n - pos < 2) break;
                length = read_u16_le(src + pos);
                pos += 2;
            } else if (len_nib == 0x0Eu) {
                if (pos >= n) break;
                length = src[pos++];
            } else {
                length = static_cast<uint32_t>(len_nib) + 1;
            }

            uint32_t dist = 0;
            if (dist_nib < 10) {
                dist = static_cast<uint32_t>(dist_nib) + 1;
            } else {
                if (pos >= n) break;
                dist = (static_cast<uint32_t>(dist_nib - 10) << 8) | src[pos++];
            }

            if (dist == 0 || dist > out.size()) break;
            size_t src_idx = out.size() - dist;
            for (uint32_t i = 0; i < length && out.size() < expected_size; ++i) {
                out.push_back(out[src_idx++]);
            }
        }

        if (bit_idx < 31) {
            ++bit_idx;
            mask >>= 1;
        } else {
            bit_idx = 0;
        }
    }
    return out;
}

std::vector<uint8_t> mariel_encode(const uint8_t* raw, size_t n) {
    std::vector<uint8_t> out;
    if (!raw || n == 0) return out;
    out.reserve(n + (n / 8) + 16);

    constexpr size_t MAX_DIST = 1535;
    constexpr size_t MAX_LEN = 255;
    size_t pos = 0;

    while (pos < n) {
        size_t flag_pos = out.size();
        out.insert(out.end(), 4, 0);
        uint32_t flags = 0;
        uint32_t mask = 0x80000000u;

        for (int tokens = 0; tokens < 32 && pos < n; ++tokens) {
            size_t best_len = 0;
            size_t best_dist = 0;
            size_t win_start = (pos > MAX_DIST) ? (pos - MAX_DIST) : 0;
            size_t max_possible = std::min(MAX_LEN, n - pos);

            if (max_possible >= 3) {
                for (size_t cand = pos; cand > win_start;) {
                    --cand;
                    if (raw[cand] == raw[pos] && raw[cand + 1] == raw[pos + 1] && raw[cand + 2] == raw[pos + 2]) {
                        size_t mlen = 3;
                        while (mlen < max_possible && raw[cand + mlen] == raw[pos + mlen]) {
                            ++mlen;
                        }
                        if (mlen > best_len) {
                            best_len = mlen;
                            best_dist = pos - cand;
                            if (best_len == max_possible) break;
                        }
                    }
                }
            }

            size_t cost = 999;
            if (best_len >= 3) {
                cost = 1 + (best_dist > 10 ? 1 : 0) + (best_len > 14 ? 1 : 0);
            }

            if (best_len > cost) {
                flags |= mask;
                uint8_t len_nib = (best_len > 14) ? 0x0Eu : static_cast<uint8_t>(best_len - 1);
                if (best_dist <= 10) {
                    uint8_t dist_nib = static_cast<uint8_t>(best_dist - 1);
                    out.push_back(static_cast<uint8_t>((len_nib << 4) | dist_nib));
                    if (len_nib == 0x0Eu) out.push_back(static_cast<uint8_t>(best_len));
                } else {
                    uint8_t dist_nib = static_cast<uint8_t>(10 + (best_dist >> 8));
                    out.push_back(static_cast<uint8_t>((len_nib << 4) | dist_nib));
                    if (len_nib == 0x0Eu) out.push_back(static_cast<uint8_t>(best_len));
                    out.push_back(static_cast<uint8_t>(best_dist & 0xFFu));
                }
                pos += best_len;
            } else {
                out.push_back(raw[pos++]);
            }
            mask >>= 1;
        }

        out[flag_pos + 0] = static_cast<uint8_t>(flags & 0xFFu);
        out[flag_pos + 1] = static_cast<uint8_t>((flags >> 8) & 0xFFu);
        out[flag_pos + 2] = static_cast<uint8_t>((flags >> 16) & 0xFFu);
        out[flag_pos + 3] = static_cast<uint8_t>((flags >> 24) & 0xFFu);
    }
    return out;
}

std::vector<uint8_t> range_encode(const uint8_t* data, size_t len) {
    // Bit-exact match with SR.exe TRangeEncode (0x004bf878..0x004bfb70):
    // Always emits the leading init byte (buf=0x00) on first flush and
    // finishes with a 3-byte big-endian total bytecount footer.
    constexpr uint32_t TOP_VALUE = 1u << 31;
    constexpr uint32_t SHIFT_BITS = 23;
    constexpr uint32_t BOTTOM_VALUE = TOP_VALUE >> 8;

    QsModel qsm;
    uint32_t low = 0;
    uint32_t rng = TOP_VALUE;
    uint8_t buf = 0;
    uint32_t help_bytes = 0;
    std::vector<uint8_t> out;
    out.reserve(len + 16);

    auto enc_normalize = [&]() {
        while (rng <= BOTTOM_VALUE) {
            if (low < (0xFFu << SHIFT_BITS)) {
                out.push_back(buf);
                while (help_bytes > 0) {
                    out.push_back(0xFFu);
                    --help_bytes;
                }
                buf = static_cast<uint8_t>((low >> SHIFT_BITS) & 0xFFu);
            } else if (low & TOP_VALUE) {
                out.push_back(static_cast<uint8_t>(buf + 1));
                while (help_bytes > 0) {
                    out.push_back(0x00u);
                    --help_bytes;
                }
                buf = static_cast<uint8_t>((low >> SHIFT_BITS) & 0xFFu);
            } else {
                ++help_bytes;
            }
            rng <<= 8;
            low = (low << 8) & (TOP_VALUE - 1u);
        }
    };

    auto encode_sym = [&](int sym) {
        enc_normalize();
        uint32_t sy_f = 0, lt_f = 0;
        qsm.get_freq(sym, sy_f, lt_f);
        uint32_t r = rng >> 12;
        uint32_t tmp = r * lt_f;
        low += tmp;
        if (lt_f + sy_f < 0x1000u) {
            rng = r * sy_f;
        } else {
            rng -= tmp;
        }
        qsm.update(sym);
    };

    for (size_t i = 0; i < len; ++i) encode_sym(data[i]);
    encode_sym(0x100);

    enc_normalize();
    uint32_t tmp = (low >> SHIFT_BITS) + 1u;
    if (tmp > 0xFFu) {
        out.push_back(static_cast<uint8_t>(buf + 1));
        while (help_bytes > 0) { out.push_back(0x00u); --help_bytes; }
    } else {
        out.push_back(buf);
        while (help_bytes > 0) { out.push_back(0xFFu); --help_bytes; }
    }
    out.push_back(static_cast<uint8_t>(tmp & 0xFFu));
    const uint32_t bytecount = static_cast<uint32_t>(out.size() + 3);
    out.push_back(static_cast<uint8_t>((bytecount >> 16) & 0xFFu));
    out.push_back(static_cast<uint8_t>((bytecount >> 8) & 0xFFu));
    out.push_back(static_cast<uint8_t>(bytecount & 0xFFu));
    return out;
}

std::vector<uint8_t> range_decode(const uint8_t* src, size_t n, size_t expected_size) {
    constexpr uint32_t BOTTOM_VALUE = 0x00800000u;
    constexpr size_t MAX_FRAMED_INPUT = 0xffffffu; // 24-bit byte-count footer.
    if (!src || n < 5 || n > MAX_FRAMED_INPUT || expected_size == 0 || expected_size > MAX_DECODE_BYTES)
        return {};
    const size_t framed_size = (size_t(src[n - 3]) << 16) | (size_t(src[n - 2]) << 8) | src[n - 1];
    if (framed_size != n) return {};

    std::vector<uint8_t> out;
    out.reserve(expected_size);
    QsModel qsm;
    // Skip the leading byte emitted by start_encoding. Actual input bytes,
    // including the bounded format footer, are available during renormalization.
    size_t pos = 2;
    uint8_t buf = src[1];
    uint32_t low = buf >> 1;
    uint32_t rng = 0x80u;

    while (true) {
        while (rng <= BOTTOM_VALUE) {
            if (pos == n) return {}; // Truncated range stream. Never synthesize bytes.
            low = (low << 8) | ((static_cast<uint32_t>(buf) << 7) & 0xFFu);
            buf = src[pos++];
            low |= (buf >> 1);
            rng <<= 8;
        }
        const uint32_t r = rng >> 12;
        if (r == 0) return {};
        const uint32_t cf = std::min(low / r, 0xFFFu);
        const int sym = qsm.get_sym(cf);
        if (sym == 0x100) {
            if (out.size() != expected_size) return {};
            return out;
        }
        if (out.size() == expected_size) return {};
        out.push_back(static_cast<uint8_t>(sym));
        uint32_t sy_f = 0, lt_f = 0;
        qsm.get_freq(sym, sy_f, lt_f);
        low -= r * lt_f;
        if (lt_f + sy_f < 0x1000u) {
            rng = r * sy_f;
        } else {
            rng -= r * lt_f;
        }
        qsm.update(sym);
    }
}

// Both WAVE_FORMAT_ADPCM layouts share the same predictor recurrence. Only
// the standard seven coefficient pairs are accepted by the host fast path.
namespace {
struct MsAdpcmPredictor {
    const int* coef;
    int64_t delta;
    int last;
    int prior;
};

template<size_t Channels>
std::vector<uint8_t> decode_ms_adpcm_channels(const uint8_t* data, size_t len, int64_t block_align) {
    constexpr size_t header = Channels * 7;
    if (!data || len < header || block_align < static_cast<int64_t>(header) ||
        block_align > 65535 || len > SIZE_MAX / 4) return {};
    constexpr int coefficients[][2] = {
        {256, 0}, {512, -256}, {0, 0}, {192, 64}, {240, 0}, {460, -208}, {392, -232}
    };
    constexpr int adapt[] = {
        230, 230, 230, 230, 307, 409, 512, 614, 768, 614, 512, 409, 307, 230, 230, 230
    };
    std::vector<uint8_t> pcm;
    pcm.reserve(len * 4);
    const auto emit = [&pcm](int sample) {
        pcm.push_back(static_cast<uint8_t>(sample));
        pcm.push_back(static_cast<uint8_t>(static_cast<uint16_t>(sample) >> 8));
    };
    const auto decode_nibble = [&](MsAdpcmPredictor& state, int nibble) {
        // An invalid growing delta must not overflow signed arithmetic.
        if (state.delta > INT64_MAX / 768) return false;
        const int prediction = (state.last * state.coef[0] + state.prior * state.coef[1]) >> 8;
        const int64_t sample = prediction + (nibble < 8 ? nibble : nibble - 16) * state.delta;
        state.prior = state.last;
        state.last = static_cast<int>(std::clamp<int64_t>(sample, -32768, 32767));
        emit(state.last);
        state.delta = std::max<int64_t>(16, (adapt[nibble] * state.delta) >> 8);
        return true;
    };
    for (size_t pos = 0; len - pos >= header;) {
        const size_t end = pos + std::min(len - pos, static_cast<size_t>(block_align));
        MsAdpcmPredictor state[Channels];
        for (size_t c = 0; c < Channels; ++c) {
            state[c] = {
                coefficients[std::min<int>(data[pos + c], 6)],
                static_cast<int16_t>(read_u16_le(data + pos + Channels + c * 2)),
                static_cast<int16_t>(read_u16_le(data + pos + Channels * 3 + c * 2)),
                static_cast<int16_t>(read_u16_le(data + pos + Channels * 5 + c * 2))
            };
        }
        // The block's older seed frame precedes its newer seed frame.
        for (const auto& channel : state) emit(channel.prior);
        for (const auto& channel : state) emit(channel.last);
        for (pos += header; pos < end; ++pos) {
            const uint8_t byte = data[pos];
            // Mono uses both nibbles on one predictor; stereo interleaves L/R.
            if (!decode_nibble(state[0], byte >> 4) ||
                !decode_nibble(state[Channels - 1], byte & 15)) return {};
        }
    }
    return pcm;
}
} // namespace

std::vector<uint8_t> decode_ms_adpcm_mono(const uint8_t* data, size_t len, int64_t block_align) {
    // Retain the legacy native entry point and its input domain.
    return decode_ms_adpcm_channels<1>(data, len, block_align);
}

std::vector<uint8_t> decode_ms_adpcm(const uint8_t* data, size_t len, int64_t block_align, int64_t channels) {
    if (len > ms_adpcm_max_input) return {}; // Same compressed-size budget as HyAudioManager.
    if (channels == 1) return decode_ms_adpcm_channels<1>(data, len, block_align);
    if (channels == 2) return decode_ms_adpcm_channels<2>(data, len, block_align);
    return {};
}

Adp1Result decode_adp1(const uint8_t* data, size_t len) {
    Adp1Result res;
    if (!data || len < 16 || std::memcmp(data, "ADP1", 4) != 0) {
        return res;
    }
    res.num_samples = read_u32_le(data + 4);
    res.sample_rate = read_u32_le(data + 8);
    res.channels = read_u32_le(data + 12);
    const uint8_t* payload = data + 16;
    if (res.channels != 1 && res.channels != 2) return res;
    // The ADP1 count is frames per channel. Keep legal prefix reads while
    // ignoring storage padding and the unused high nibble of odd mono data.
    const uint64_t input_needed = res.channels == 1 ? (uint64_t(res.num_samples) + 1) / 2 : res.num_samples;
    const size_t payload_len = static_cast<size_t>(std::min<uint64_t>(len - 16, input_needed));
    if (payload_len > MAX_DECODE_BYTES / 2 / sizeof(int16_t)) return res;
    const size_t sample_count = static_cast<size_t>(std::min<uint64_t>(
        uint64_t(res.num_samples) * res.channels, payload_len * 2));
    res.pcm.reserve(sample_count);

    if (res.channels == 1) {
        int32_t pred = 0;
        int32_t idx = 0;
        for (size_t i = 0; i < payload_len; ++i) {
            uint8_t b = payload[i];
            int nibs[2] = { b & 0x0F, (b >> 4) & 0x0F };
            for (int nib : nibs) {
                if (res.pcm.size() == sample_count) break;
                pred += MSM6258_STEP_TABLE[idx] * MSM6258_DELTA_MUL[nib];
                pred = std::clamp(pred, -32768, 32767);
                idx = std::clamp(idx + MSM6258_INDEX_DELTA[nib], 0, 48);
                res.pcm.push_back(static_cast<int16_t>(pred));
            }
        }
    } else {
        int32_t p0 = 0, p1 = 0;
        int32_t i0 = 0, i1 = 0;
        for (size_t i = 0; i < payload_len; ++i) {
            uint8_t b = payload[i];
            int n0 = b & 0x0F;
            p0 = std::clamp(p0 + MSM6258_STEP_TABLE[i0] * MSM6258_DELTA_MUL[n0], -32768, 32767);
            i0 = std::clamp(i0 + MSM6258_INDEX_DELTA[n0], 0, 48);

            int n1 = (b >> 4) & 0x0F;
            p1 = std::clamp(p1 + MSM6258_STEP_TABLE[i1] * MSM6258_DELTA_MUL[n1], -32768, 32767);
            i1 = std::clamp(i1 + MSM6258_INDEX_DELTA[n1], 0, 48);

            res.pcm.push_back(static_cast<int16_t>(p0));
            res.pcm.push_back(static_cast<int16_t>(p1));
        }
    }
    return res;
}

bool HyPackArchive::open(const std::string& path, std::string* err_out) {
    entries_.clear();
    path_.clear();
    auto f = Reader::open(path);
    if (!f) {
        if (err_out) *err_out = "Failed to open archive: " + path;
        return false;
    }
    if (!read_directory(*f, err_out)) return false;
    path_ = path;
    return true;
}

bool HyPackArchive::read_directory(Reader& reader, std::string* err_out) {
    uint8_t hdr[16];
    if (reader.read(hdr, 16) != 16 || std::memcmp(hdr, "HyPack", 6) != 0) {
        if (err_out) *err_out = "Invalid HyPack magic";
        return false;
    }
    version_ = read_u16_le(hdr + 6);
    data_size_ = read_u32_le(hdr + 8);
    uint32_t file_count = read_u32_le(hdr + 12);

    const uint64_t table_offset = 16ull + data_size_;
    if (table_offset > reader.length || file_count > (reader.length - table_offset) / 48 ||
        file_count > 1000000 || !reader.seek(table_offset)) {
        if (err_out) *err_out = "Invalid HyPack table range";
        return false;
    }
    std::vector<uint8_t> tbl(static_cast<size_t>(file_count) * 48);
    if (reader.read(tbl.data(), tbl.size()) != tbl.size()) {
        if (err_out) *err_out = "Truncated HyPack entry table";
        return false;
    }
    uint8_t crc_buf[2] = {0, 0};
    archive_crc_ = 0;
    if (reader.read(crc_buf, 2) == 2) {
        archive_crc_ = read_u16_le(crc_buf);
    }

    entries_.reserve(file_count);
    for (uint32_t i = 0; i < file_count; ++i) {
        const uint8_t* ent = tbl.data() + static_cast<size_t>(i) * 48;
        size_t nlen = 0;
        while (nlen < 24 && ent[nlen] != 0) ++nlen;
        HyPackEntry e;
        e.name.assign(reinterpret_cast<const char*>(ent), nlen);
        // THyPack.GetFileName (004B9184): 21-byte stem plus 3-byte
        // extension, each independently NUL-bounded. Do not read offsets.
        if (version_ == 0x0300 && nlen && ent[21]) {
            size_t ext_len = 0;
            while (ext_len < 3 && ent[21 + ext_len]) ++ext_len;
            e.filename.assign(e.name, 0, 21);
            e.filename.push_back('.');
            e.filename.append(reinterpret_cast<const char*>(ent + 21), ext_len);
        }
        const auto relative = read_u32_le(ent + 24);
        if (relative > UINT32_MAX - 16 || relative > data_size_ || read_u32_le(ent + 32) > data_size_ - relative) {
            entries_.clear();
            if (err_out) *err_out = "Invalid HyPack payload range";
            return false;
        }
        e.offset = relative + 16;
        e.usize = read_u32_le(ent + 28);
        e.psize = read_u32_le(ent + 32);
        e.comp_type = ent[36];
        e.crc_flag = ent[37];
        e.crc16 = read_u16_le(ent + 38);
        e.filetime = read_u64_le(ent + 40);
        entries_.push_back(std::move(e));
    }

    return true;
}

const HyPackEntry* HyPackArchive::find_entry(const std::string& name) const {
    for (const auto& e : entries_) {
        if (e.name == name) return &e;
    }
    const std::string lower = to_lower_ascii(name);
    for (const auto& e : entries_) {
        if (to_lower_ascii(e.name) == lower) return &e;
    }
    // Preserve both original lookup passes (including bare Song vs song).
    // Only a qualified request not already matched can use the new aliases.
    if (name.find('.') != std::string::npos) {
        for (const auto& e : entries_) {
            if (e.filename == name) return &e;
        }
        for (const auto& e : entries_) {
            if (to_lower_ascii(e.filename) == lower) return &e;
        }
    }
    return nullptr;
}

std::vector<uint8_t> HyPackArchive::read_entry(const HyPackEntry& entry, bool verify_crc, std::string* err_out) const {
    auto f = Reader::open(path_);
    if (!f) {
        if (err_out) *err_out = "Failed to reopen archive";
        return {};
    }
    return read_payload(*f, entry, verify_crc, err_out);
}

std::vector<uint8_t> HyPackArchive::read_payload(Reader& reader, const HyPackEntry& entry, bool verify_crc,
                                                  std::string* err_out) {
    if (entry.psize > MAX_DECODE_BYTES || entry.usize > MAX_DECODE_BYTES ||
        entry.offset > reader.length || entry.psize > reader.length - entry.offset ||
        !reader.seek(entry.offset)) {
        if (err_out) *err_out = "HyPack entry exceeds archive or decode bounds";
        return {};
    }
    std::vector<uint8_t> raw(entry.psize);
    if (reader.read(raw.data(), raw.size()) != raw.size()) {
        if (err_out) *err_out = "Truncated entry payload";
        return {};
    }
    if (verify_crc && entry.crc_flag) {
        uint16_t calc = crc16(raw.data(), raw.size());
        if (calc != entry.crc16) {
            if (err_out) *err_out = "CRC-16 mismatch";
            return {};
        }
    }
    switch (entry.comp_type) {
        case 0: return raw;
        case 1: return mariel_decode(raw.data(), raw.size(), entry.usize);
        case 2: return cocotte_decode(raw.data(), raw.size(), entry.usize);
        case 3: return not_coding(raw.data(), raw.size());
        default:
            if (err_out) *err_out = "Unsupported comp_type";
            return {};
    }
}

std::vector<uint8_t> HyPackArchive::read_file(const std::string& name, bool verify_crc, std::string* err_out) const {
    const HyPackEntry* e = find_entry(name);
    if (!e) {
        if (err_out) *err_out = "Entry not found: " + name;
        return {};
    }
    return read_entry(*e, verify_crc, err_out);
}

std::vector<uint8_t> HyPackArchive::read_first_nonempty(const std::string& path, const std::string& first,
                                                        const std::string& second) {
    auto reader = Reader::open(path);
    HyPackArchive archive;
    if (!reader || !archive.read_directory(*reader, nullptr)) return {};
    for (const auto* name : {&first, &second}) {
        if (const auto* entry = archive.find_entry(*name)) {
            auto data = read_payload(*reader, *entry, true, nullptr);
            if (!data.empty()) return data;
        }
    }
    return {};
}

std::string HyPackArchive::to_tsv_manifest() const {
    std::string output;
    for (const auto& e : entries_) {
        output.append(e.name);
        append_tsv_uint(output, e.offset);
        append_tsv_uint(output, e.usize);
        append_tsv_uint(output, e.psize);
        append_tsv_uint(output, e.comp_type);
        append_tsv_uint(output, e.crc_flag);
        append_tsv_uint(output, e.crc16);
        output.push_back('\n');
    }
    return output;
}

} // namespace urgal::hy

// C ABI exports
extern "C" {

uint16_t urgal_hy_crc16(const uint8_t* data, size_t len, uint16_t init) {
    return urgal::hy::crc16(data, len, init);
}

size_t urgal_hy_cocotte_decode(const uint8_t* src, size_t src_len, uint8_t* dst, size_t expected_size) {
    auto out = urgal::hy::cocotte_decode(src, src_len, expected_size);
    size_t n = std::min(out.size(), expected_size);
    if (dst && n > 0) std::memcpy(dst, out.data(), n);
    return n;
}

size_t urgal_hy_mariel_decode(const uint8_t* src, size_t src_len, uint8_t* dst, size_t expected_size) {
    auto out = urgal::hy::mariel_decode(src, src_len, expected_size);
    size_t n = std::min(out.size(), expected_size);
    if (dst && n > 0) std::memcpy(dst, out.data(), n);
    return n;
}

void urgal_hy_not_coding(const uint8_t* src, size_t len, uint8_t* dst) {
    if (!src || !dst) return;
    for (size_t i = 0; i < len; ++i) dst[i] = static_cast<uint8_t>(src[i] ^ 0xFFu);
}

} // extern "C"
