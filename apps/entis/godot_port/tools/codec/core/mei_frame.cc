// SPDX-License-Identifier: GPL-3.0-or-later
#include "mei_frame.h"
#include "codec_limits.h"
#include "../defined_integer.h"
#include "../entis_gamma.h"
#include "../mei_idct.h"
#include "../mei_prediction.h"
#include "../mei_legacy_math.h"
#if defined(YZK_CODEC_EXPERIMENTAL_MEI_FILTER)
#include "../mei_filter.h"
#endif

#if defined(YZK_CODEC_LOT_REFERENCE) || defined(YZK_CODEC_LOT_CORE_API)
#include "research/lot_i_reference.h"
#include "research/lot_playback.h"
#if defined(YZK_CODEC_LOT_NATIVE_PREVIEW)
#include "lot_movie.h"
#endif
#endif

#include "dec/entis/common/huffman_tree.h"

#include <algorithm>
#include <array>
#include <cstring>
#include <limits>
#include <new>
#include <string>
#include <utility>

namespace yzk::codec {
namespace {

// Values from Entis ERISADecoder::DecodeFlag in erisaimage.h.
constexpr uint32_t kMeiPlayNoLoopFilter = 0x0400;
constexpr uint32_t kMeiPlayUseLoopFilter = 0x0800;

#if defined(YZK_CODEC_LOT_REFERENCE) || defined(YZK_CODEC_LOT_CORE_API)
constexpr int16_t kLegacyIdctBasis[8][8] = {
    {16385,16069,15137,13623,11585,9103,6271,3197},
    {16385,13623,6271,-3196,-11585,-16069,-15137,-9102},
    {16385,9103,-6270,-16069,-11585,3197,15137,13623},
    {16385,3197,-15137,-9102,11585,13623,-6270,-16069},
    {16385,-3196,-15137,9103,11585,-13623,-6270,16069},
    {16385,-9102,-6270,16069,-11585,-3196,15137,-13623},
    {16385,-13623,6271,3197,-11585,16069,-15137,9103},
    {16385,-16069,15137,-13623,11585,-9102,6271,-3196}
};
#endif

class MeiBitReader {
public:
    MeiBitReader(const uint8_t *bytes, size_t size) : bytes_(bytes), size_(size) {}
    bool read(unsigned count, uint32_t &value) {
        if (count > 32 || count > remaining()) return false;
        value = 0;
        for (unsigned i = 0; i < count; ++i) {
            value = (value << 1) | ((bytes_[bit_ >> 3] >> (7 - (bit_ & 7))) & 1);
            ++bit_;
        }
        return true;
    }
    size_t remaining() const { return size_ * 8 - bit_; }
private:
    const uint8_t *bytes_;
    size_t size_;
    size_t bit_ = 0;
};

bool mei_gamma(MeiBitReader &bits, uint32_t limit, uint32_t &value) {
    return yzk::read_entis_gamma([&](uint32_t &bit) { return bits.read(1, bit); }, limit, value);
}

bool mei_huffman(MeiBitReader &bits, au::dec::entis::common::HuffmanTree &tree,
    uint32_t gamma_limit, int &value) {
    using namespace au::dec::entis::common;
    if (tree.escape != HuffmanNodes::Null) {
        int entry = HuffmanNodes::Root;
        uint32_t child = tree.nodes[entry].code;
        while (!(child & HuffmanFlags::Code)) {
            uint32_t branch = 0;
            if (!bits.read(1, branch)) return false;
            entry = static_cast<int>(child) + static_cast<int>(branch);
            child = tree.nodes[entry].code;
        }
        if (tree.nodes[HuffmanNodes::Root].weight < 0x3fff)
            tree.increase_occurrences(entry);
        const uint32_t code = child & ~HuffmanFlags::Code;
        if (code != HuffmanFlags::Escape) { value = static_cast<int>(code); return true; }
    }
    uint32_t raw = 0;
    if (gamma_limit) {
        if (!mei_gamma(bits, gamma_limit, raw)) return false;
    } else if (!bits.read(8, raw)) return false;
    value = static_cast<int>(raw);
    tree.add_new_entry(value);
    return true;
}

bool mei_gamma_bytes(MeiBitReader &bits, size_t count, std::vector<int8_t> &decoded,
    std::string &error) {
    decoded.assign(count, 0);
    uint32_t zero_flag = 0;
    if (!bits.read(1, zero_flag)) {
        error = "First MEI frame gamma-coded table is truncated.";
        return false;
    }
    bool zero_run = zero_flag == 0;
    size_t cursor = 0;
    while (cursor < decoded.size()) {
        uint32_t run = 0;
        if (!mei_gamma(bits, static_cast<uint32_t>(decoded.size() - cursor), run)) {
            error = "First MEI frame gamma-coded run is invalid.";
            return false;
        }
        if (zero_run) {
            cursor += run;
        } else {
            for (size_t i = 0; i < run; ++i) {
                uint32_t sign = 0, magnitude = 0;
                if (!bits.read(1, sign) || !mei_gamma(bits, sign ? 128U : 127U, magnitude)) {
                    error = "First MEI frame gamma-coded value is invalid.";
                    return false;
                }
                decoded[cursor++] = yzk::wrap_s8(sign
                    ? -static_cast<int>(magnitude) : static_cast<int>(magnitude));
            }
        }
        zero_run = !zero_run;
    }
    return true;
}

bool decode_mei_i_frame_coefficients(const uint8_t *frame, size_t frame_size,
    size_t width, size_t height, size_t blocks_per_macroblock, std::vector<int8_t> &coefficients,
    std::array<uint8_t, 128> &quantization, std::vector<int8_t> &operations,
    std::vector<int8_t> &motion_flags, std::vector<int8_t> &motion_vectors,
    std::string &error, uint8_t required_encoding = 1) {
    using namespace au::dec::entis::common;
    if (!frame || frame_size < 4 || frame[0] != 0x28
        || frame[2] != required_encoding || frame[3] != 8 || width == 0 || height == 0) {
        error = "First MEI image frame has unsupported ERI parameters.";
        return false;
    }
    MeiBitReader bits(frame + 4, frame_size - 4);
    uint32_t reserved = 0;
    if (!bits.read(1, reserved) || reserved != 0) {
        error = "First MEI image frame has invalid reserved bits.";
        return false;
    }
    const size_t block_width = (width + 15) / 16;
    const size_t block_height = (height + 15) / 16;
    const size_t coefficients_per_macroblock = blocks_per_macroblock * 64;
    if (block_width > SIZE_MAX / block_height / coefficients_per_macroblock) {
        error = "First MEI frame coefficient count exceeds bounds.";
        return false;
    }
    const size_t total = block_width * block_height * coefficients_per_macroblock;
    HuffmanTree initial_tree;
    for (uint8_t &item : quantization) {
        int symbol = 0;
        if (!mei_huffman(bits, initial_tree, 0, symbol) || symbol < 0 || symbol > 255) {
            error = "First MEI frame quantization table is truncated.";
            return false;
        }
        item = static_cast<uint8_t>(symbol);
    }
    const size_t op_count = block_width * block_height * 2;
    if (!mei_gamma_bytes(bits, op_count, operations, error)) return false;
    if ((frame[1] & 0x01) != 0) {
        const size_t macroblocks = block_width * block_height;
        if (!mei_gamma_bytes(bits, macroblocks, motion_flags, error)
            || !mei_gamma_bytes(bits, macroblocks * 4, motion_vectors, error))
            return false;
    } else {
        motion_flags.clear();
        motion_vectors.clear();
    }
    // ERINA's image stream has independent adaptive trees from the initial table.
    HuffmanTree data_tree, length_tree;
    coefficients.clear();
    coefficients.reserve(total);
    while (coefficients.size() < total) {
        int symbol = 0;
        if (!mei_huffman(bits, data_tree, 0, symbol) || symbol < 0 || symbol > 255) {
            error = "First MEI frame ERINA coefficient stream is truncated.";
            return false;
        }
        if (symbol == 0) {
            int run = 0;
            const size_t remaining = total - coefficients.size();
            if (!mei_huffman(bits, length_tree, static_cast<uint32_t>(remaining), run)
                || run <= 0 || static_cast<size_t>(run) > remaining) {
                error = "First MEI frame ERINA zero run is invalid.";
                return false;
            }
            coefficients.insert(coefficients.end(), static_cast<size_t>(run), 0);
        } else {
            coefficients.push_back(yzk::wrap_s8(symbol));
        }
    }
    if (required_encoding == 0) {
        // A LOT anchor has a fixed number of coefficients. The SDK's
        // ERINA writer flushes only zero padding to a 32-bit boundary.
        // Refuse trailing encoded words or nonzero flush padding.
        const auto tail = bits.remaining();
        uint32_t padding = 0;
        if (frame_size % 4 != 0 || tail >= 32
            || !bits.read(static_cast<unsigned>(tail), padding) || padding != 0) {
            error = "LOT anchor does not end at the complete lapped coefficient grid.";
            return false;
        }
    }
    return true;
}

uint8_t mei_clamp_byte(int value) {
    return static_cast<uint8_t>(std::clamp(value, 0, 255));
}

#if !defined(YZK_CODEC_EXPERIMENTAL_MEI_FILTER)
void mei_filter_421_region(std::vector<uint8_t> &rgba, size_t image_width,
    size_t x_begin, size_t y_begin, size_t region_width, size_t region_height) {
    if (region_width < 2 || region_height < 2) return;
    std::vector<uint8_t> horizontal(region_width * region_height * 4);
    const auto source_offset = [=](size_t x, size_t y, size_t channel) {
        return ((y_begin + y) * image_width + x_begin + x) * 4 + channel;
    };
    // The vendor dispatches the 486 byte-average path for odd canvas
    // widths, even when the CPU has SSE. This applies to local regions
    // as well: it selects the filter before splitting the canvas.
    const bool round_up = (image_width & 1U) == 0;
    const auto average = [round_up](int a, int b) {
        return (a + b + (round_up ? 1 : 0)) / 2;
    };
    // The 486 horizontal tail stores the retained penultimate sample.
    const size_t last_source_x = region_width - (round_up ? 1 : 2);
    for (size_t y = 0; y < region_height; ++y) {
        for (size_t channel = 0; channel < 4; ++channel) {
            horizontal[(y * region_width) * 4 + channel] = rgba[source_offset(0, y, channel)];
            horizontal[(y * region_width + region_width - 1) * 4 + channel]
                = rgba[source_offset(last_source_x, y, channel)];
            for (size_t x = 1; x + 1 < region_width; ++x) {
                const int neighbors = average(
                    rgba[source_offset(x - 1, y, channel)],
                    rgba[source_offset(x + 1, y, channel)]);
                horizontal[(y * region_width + x) * 4 + channel]
                    = static_cast<uint8_t>(average(
                        rgba[source_offset(x, y, channel)], neighbors));
            }
        }
    }
    for (size_t y = 1; y + 1 < region_height; ++y) {
        for (size_t x = 0; x < region_width; ++x) {
            for (size_t channel = 0; channel < 4; ++channel) {
                const size_t dst = source_offset(x, y, channel);
                const int neighbors = average(
                    horizontal[((y - 1) * region_width + x) * 4 + channel],
                    horizontal[((y + 1) * region_width + x) * 4 + channel]);
                rgba[dst] = static_cast<uint8_t>(average(
                    horizontal[(y * region_width + x) * 4 + channel], neighbors));
            }
        }
    }
    for (size_t x = 0; x < region_width; ++x) {
        for (size_t channel = 0; channel < 4; ++channel) {
            rgba[source_offset(x, 0, channel)] = horizontal[x * 4 + channel];
            rgba[source_offset(x, region_height - 1, channel)]
                = horizontal[((region_height - 1) * region_width + x) * 4 + channel];
        }
    }
}

#endif

struct MeiLoopFilterScratch {
    void apply(std::vector<uint8_t> &rgba, size_t image_width,
        size_t x_begin, size_t y_begin, size_t region_width, size_t region_height) {
#if defined(YZK_CODEC_EXPERIMENTAL_MEI_FILTER)
        if (region_width < 2 || region_height < 2) return;
        yzk::mei_filter::filter_region(rgba.data() + (y_begin * image_width + x_begin) * 4,
            image_width, region_width, region_height, scratch_, (image_width & 1U) == 0);
#else
        mei_filter_421_region(rgba, image_width, x_begin, y_begin, region_width, region_height);
#endif
    }
private:
#if defined(YZK_CODEC_EXPERIMENTAL_MEI_FILTER)
    std::vector<uint8_t> scratch_;
#endif
};

void mei_apply_local_loop_filter_421(std::vector<uint8_t> &rgba,
    size_t width, size_t height, const std::vector<int8_t> *motion_flags,
    MeiLoopFilterScratch &scratch) {
    const size_t blocks_wide = (width + 15) / 16;
    const size_t blocks_high = (height + 15) / 16;
    if (!motion_flags || motion_flags->empty()) {
        scratch.apply(rgba, width, 0, 0, width, height);
        return;
    }
    for (size_t by = 0; by < blocks_high; ++by) {
        size_t bx = 0;
        while (bx < blocks_wide) {
            const size_t block_index = by * blocks_wide + bx;
            if (block_index >= motion_flags->size() || (*motion_flags)[block_index] != 0) {
                ++bx;
                continue;
            }
            const size_t begin = bx;
            do {
                ++bx;
            } while (bx < blocks_wide
                && by * blocks_wide + bx < motion_flags->size()
                && (*motion_flags)[by * blocks_wide + bx] == 0);
            const size_t x_begin = begin * 16;
            const size_t x_end = std::min(width, bx * 16);
            const size_t y_begin = by * 16;
            const size_t y_end = std::min(height, y_begin + 16);
            scratch.apply(rgba, width, x_begin, y_begin,
                x_end - x_begin, y_end - y_begin);
        }
    }
}

#if defined(YZK_CODEC_LOT_REFERENCE) || defined(YZK_CODEC_LOT_CORE_API)
void mei_finish_filter(std::vector<uint8_t> &rgba, size_t width, size_t height,
    const std::vector<int8_t> *motion_flags, int operation_flags,
    uint32_t play_mode_flags, std::vector<uint8_t> *reference_rgba) {
    if ((play_mode_flags & kMeiPlayNoLoopFilter) == 0) {
        MeiLoopFilterScratch scratch;
        if ((operation_flags & 0x04) != 0 || (play_mode_flags & kMeiPlayUseLoopFilter) != 0) {
            if (reference_rgba)
                *reference_rgba = rgba;
            scratch.apply(rgba, width, 0, 0, width, height);
        } else if ((operation_flags & 0x08) != 0) {
            // Authored local filtering updates the prediction surface in
            // place. With no separate reference buffer, callers reuse the
            // filtered display for subsequent P/B prediction.
            mei_apply_local_loop_filter_421(rgba, width, height, motion_flags, scratch);
        }
    }
}
#endif

bool reconstruct_mei_frame_pixels(size_t width, size_t height, MeiChromaSampling chroma, bool alpha,
    const std::vector<int8_t> &coefficients,
    const std::array<uint8_t, 128> &quantization,
    const std::vector<int8_t> &operations, std::vector<uint8_t> &rgba,
    int &minimum_luma, int &maximum_luma,
    std::string &error, bool differential = false,
    ByteView reference = {},
    const std::vector<int8_t> *motion_flags = nullptr,
    const std::vector<int8_t> *motion_vectors = nullptr,
    ByteView next_reference = {},
    bool allow_bidirectional = false, int operation_flags = 0,
    uint32_t play_mode_flags = 0,
    std::vector<uint8_t> *reference_rgba = nullptr, MeiTileExecutor executor = {}) {
    const size_t block_width = (width + 15) / 16;
    const size_t block_height = (height + 15) / 16;
    const size_t blocks_per_macroblock = mei_blocks_per_macroblock(chroma, alpha);
    const bool full_chroma = chroma == MeiChromaSampling::yuv444;
    const size_t alpha_block_offset = full_chroma ? 12 : 6;
    if (coefficients.size() != block_width * block_height * blocks_per_macroblock * 64
        || operations.size() != block_width * block_height * 2) {
        error = "MEI frame reconstruction buffers have invalid dimensions.";
        return false;
    }
    const size_t macroblock_count = block_width * block_height;
    if (differential && ((!reference.data || reference.size != width * height * 4)
        && (!next_reference.data || next_reference.size != width * height * 4))) {
        error = "Differential MEI frame is missing its reference image.";
        return false;
    }
    if (differential && (!motion_flags || motion_flags->size() != macroblock_count
        || !motion_vectors || motion_vectors->size() != macroblock_count * 4)) {
        error = "Differential MEI frame is missing its reference image or motion tables.";
        return false;
    }
    constexpr size_t kBlockArea = 64;
    rgba.assign(width * height * 4, differential ? 0 : 255);
    minimum_luma = 255;
    maximum_luma = 0;
    std::vector<int8_t> cumulative_vectors;
    if (differential) {
        // Wrap each component at both motion-delta accumulation passes.
        cumulative_vectors.resize(motion_vectors->size());
        for (size_t i = 0; i < motion_vectors->size(); ++i)
            cumulative_vectors[i] = (*motion_vectors)[i];
        for (size_t y = 1; y < block_height; ++y) {
            for (size_t x = 0; x < block_width; ++x) {
                const size_t current = (y * block_width + x) * 4;
                const size_t above = current - block_width * 4;
                for (size_t component = 0; component < 4; ++component)
                    cumulative_vectors[current + component] = yzk::wrap_s8(
                        cumulative_vectors[current + component] + cumulative_vectors[above + component]);
            }
        }
        for (size_t y = 0; y < block_height; ++y) {
            for (size_t x = 1; x < block_width; ++x) {
                const size_t current = (y * block_width + x) * 4;
                const size_t previous = current - 4;
                for (size_t component = 0; component < 4; ++component)
                    cumulative_vectors[current + component] = yzk::wrap_s8(
                        cumulative_vectors[current + component] + cumulative_vectors[previous + component]);
            }
        }
    }
    if (differential) {
        for (int reference_mode : *motion_flags) {
            if ((reference_mode == 2 || reference_mode == -1) && !allow_bidirectional) {
                error = "Bidirectional MEI frame requires both previous and next references.";
                return false;
            }
            if ((reference_mode != 0 && reference_mode != 1
                && reference_mode != 2 && reference_mode != -1)
                || (reference_mode == 1 && !reference.data)
                || ((reference_mode == -1 || reference_mode == 2) && !next_reference.data)) {
                error = "MEI motion flag requests a missing or unsupported reference.";
                return false;
            }
        }
    }

    // Win32 SDK SetupMovingVector bounds both axes by the picture width.
    // Keep the real height bound as well: reference surfaces own only visible rows.
    const int motion_height_limit = static_cast<int>(std::min(width, height));
    struct LumaRange {
        int minimum = 255;
        int maximum = 0;
    };
    using SpatialBlocks = std::array<std::array<int8_t, kBlockArea>, 16>;
    const auto reconstruct_rows = [&](size_t first_row, size_t end_row,
        LumaRange *row_luma) noexcept {
        SpatialBlocks spatial;
        for (size_t by = first_row; by < end_row; ++by) {
            int &row_minimum = row_luma ? row_luma[by].minimum : minimum_luma;
            int &row_maximum = row_luma ? row_luma[by].maximum : maximum_luma;
            for (size_t bx = 0; bx < block_width; ++bx) {
                const size_t macroblock = by * block_width + bx;
                const size_t coefficient_base = macroblock * blocks_per_macroblock * kBlockArea;
                if (differential) {
                    const int reference_mode = (*motion_flags)[macroblock];
                    const size_t dst_x = bx * 16;
                    const size_t dst_y = by * 16;
                    const size_t vector_index = macroblock * 4;
                    auto reference_origin = [&](size_t component) {
                        int sx = static_cast<int>(dst_x) + static_cast<int>(yzk::floor_shift(cumulative_vectors[vector_index + component], 1));
                        int sy = static_cast<int>(dst_y) + static_cast<int>(yzk::floor_shift(cumulative_vectors[vector_index + component + 1], 1));
                        if (sx < 0 || sy < 0 || sx + 16 > static_cast<int>(width)
                            || sy + 16 > motion_height_limit) {
                            sx = static_cast<int>(dst_x);
                            sy = static_cast<int>(dst_y);
                        }
                        return std::pair<int, int>(sx, sy);
                    };
                    const auto previous_origin = reference_mode == 1 || reference_mode == 2
                        ? reference_origin(0) : std::pair<int, int>(0, 0);
                    const auto next_origin = reference_mode == -1 || reference_mode == 2
                        ? reference_origin(2) : std::pair<int, int>(0, 0);
#if defined(YZK_CODEC_EXPERIMENTAL_MEI_PREDICTION)
                    constexpr bool vectorize_prediction = true;
#else
                    constexpr bool vectorize_prediction = false;
#endif
                    namespace prediction = yzk::mei_prediction;
                    const auto make_reference = [&](ByteView image,
                        const std::pair<int, int> &origin, size_t component) {
                        return prediction::Reference{image.data,
                            static_cast<size_t>(origin.first),
                            static_cast<size_t>(origin.second),
                            (static_cast<uint8_t>(cumulative_vectors[vector_index + component]) & 1U) != 0,
                            (static_cast<uint8_t>(cumulative_vectors[vector_index + component + 1]) & 1U) != 0};
                    };
                    const auto prev = make_reference(reference, previous_origin, 0);
                    const auto next = make_reference(next_reference, next_origin, 2);
                    const bool has_prev = reference.data && (reference_mode == 1 || reference_mode == 2);
                    const bool has_next = next_reference.data && (reference_mode == -1 || reference_mode == 2);
                    const size_t dst_cols = std::min<size_t>(16, width - dst_x);
                    const size_t dst_rows = std::min<size_t>(16, height - dst_y);
                    for (size_t y = 0; y < dst_rows; ++y) {
                        // A valid bidirectional frame with only the next reference
                        // retains the baseline zero contribution from the previous.
                        // Real B-frame API requires both, but preserve this local
                        // contract if reused with just one reference.
                        if (reference_mode == 2 && !has_prev) {
                            auto *row = rgba.data() + ((dst_y + y) * width + dst_x) * 4;
                            prediction::predict_row<vectorize_prediction>(row, dst_cols, width, height, y, nullptr, &next);
                            for (size_t i = 0; i < dst_cols * 4; ++i)
                                row[i] = yzk::mei_legacy::average_pixels(row[i], uint8_t{0});
                        } else {
                            auto *row = rgba.data() + ((dst_y + y) * width + dst_x) * 4;
                            prediction::predict_row<vectorize_prediction>(row,
                                dst_cols, width, height, y, has_prev ? &prev : nullptr, has_next ? &next : nullptr);
                            if (alpha && !has_prev && !has_next)
                                for (size_t x = 0; x < dst_cols; ++x)
                                    row[x * 4 + 3] = 0;
                        }
                    }

                }
                for (size_t block = 0; block < blocks_per_macroblock; ++block) {
                    const bool alpha_block = alpha && block >= alpha_block_offset;
                    const bool chroma_block = block >= 4 && !alpha_block;
                    const size_t operation_index = macroblock * 2 + (chroma_block ? 1 : 0);
                    const int8_t operation = operations[operation_index];
                    const size_t quant_base = chroma_block ? 64 : 0;
                    yzk::mei_idct::Block spectrum;
#if defined(YZK_CODEC_EXPERIMENTAL_MEI_IDCT)
                    bool has_ac = false;
#endif
                    static constexpr int zigzag[64] = {
                        0,1,8,16,9,2,3,10,17,24,32,25,18,11,4,5,
                        12,19,26,33,40,48,41,34,27,20,13,6,7,14,21,28,
                        35,42,49,56,57,50,43,36,29,22,15,23,30,37,44,51,
                        58,59,52,45,38,31,39,46,53,60,61,54,47,55,62,63
                    };
                    for (size_t index = 0; index < kBlockArea; ++index) {
                        // Each zigzag coefficient is interleaved across subblocks.
                        // The first DC predicts the other three DCs in each four-block plane.
                        int8_t coefficient = coefficients[coefficient_base + index * blocks_per_macroblock + block];
                        if (index == 0) {
                            const size_t anchor = alpha_block ? alpha_block_offset : (block & ~size_t{3});
                            if (block != anchor && (full_chroma || block < 4 || alpha_block))
                                coefficient = yzk::wrap_s8(coefficient + coefficients[coefficient_base + anchor]);
                        }
                        spectrum[zigzag[index]] = (full_chroma || alpha)
                            ? yzk::mei_legacy::dequantize_general(coefficient, quantization[quant_base + index], operation)
                            : yzk::mei_legacy::dequantize(coefficient, quantization[quant_base + index], operation);
#if defined(YZK_CODEC_EXPERIMENTAL_MEI_IDCT)
                        has_ac |= index != 0 && spectrum[zigzag[index]] != 0;
#endif
                    }
                    const bool unsigned_intra = (block < 4 || alpha_block) && !differential;
                    const auto convert = [unsigned_intra](int value) -> int8_t {
                        return unsigned_intra ? yzk::wrap_s8(mei_clamp_byte(value))
                            : static_cast<int8_t>(std::clamp(value, -128, 127));
                    };
#if defined(YZK_CODEC_EXPERIMENTAL_MEI_IDCT)
                    if (!has_ac) {
                        spatial[block].fill(convert(yzk::mei_idct::dc_transform(spectrum[0])));
                        continue;
                    }
#endif
                    yzk::mei_idct::Block samples;
#if defined(YZK_CODEC_EXPERIMENTAL_MEI_IDCT)
                    yzk::mei_idct::native_transform(spectrum, samples);
#else
                    yzk::mei_idct::scalar_transform(spectrum, samples);
#endif
                    std::transform(samples.begin(), samples.end(), spatial[block].begin(), convert);
                }
                // Only 4:1:1 upsamples signed chroma, vertical before horizontal.
                for (size_t local_y = 0; local_y < 16; ++local_y) {
                    const size_t y_block = local_y / 8;
                    const size_t y_in_block = local_y % 8;
                    for (size_t local_x = 0; local_x < 16; ++local_x) {
                        const size_t x_block = local_x / 8;
                        const size_t x_in_block = local_x % 8;
                        const size_t y_index = y_block * 2 + x_block;
                        const int y_value = differential
                            ? static_cast<int>(spatial[y_index][y_in_block * 8 + x_in_block])
                            : static_cast<int>(static_cast<uint8_t>(spatial[y_index][y_in_block * 8 + x_in_block]));
                        const size_t pos = y_in_block * 8 + x_in_block;
                        const int u = full_chroma ? spatial[4 + y_index][pos]
                            : yzk::mei_legacy::upsample_chroma(spatial[4], local_x, local_y);
                        const int v = full_chroma ? spatial[8 + y_index][pos]
                            : yzk::mei_legacy::upsample_chroma(spatial[5], local_x, local_y);
                        row_minimum = std::min(row_minimum, y_value);
                        row_maximum = std::max(row_maximum, y_value);
                        const size_t x = bx * 16 + local_x;
                        const size_t y = by * 16 + local_y;
                        if (x >= width || y >= height) continue;
                        const size_t pixel = (y * width + x) * 4;
                        // For a final scalar 1–3 pixel differential tail, the native
                        // decoder converts unsigned luma, saturates to bytes, then
                        // reinterprets those bytes as signed residuals before adding.
                        const bool delta_tail = differential && x >= (width & ~size_t{3});
                        auto rgb = yzk::mei_legacy::convert_rgb(
                            delta_tail ? static_cast<uint8_t>(y_value) : y_value, u, v);
                        if (delta_tail) {
                            rgb.red = yzk::wrap_s8(mei_clamp_byte(rgb.red));
                            rgb.green = yzk::wrap_s8(mei_clamp_byte(rgb.green));
                            rgb.blue = yzk::wrap_s8(mei_clamp_byte(rgb.blue));
                        }
                        if (differential) {
                            // Multiply the already rounded RGB residual; scaling the
                            // three input channels first changes signed floor rounding.
                            rgba[pixel] = mei_clamp_byte(static_cast<int>(rgba[pixel]) + 2 * rgb.red);
                            rgba[pixel + 1] = mei_clamp_byte(static_cast<int>(rgba[pixel + 1]) + 2 * rgb.green);
                            rgba[pixel + 2] = mei_clamp_byte(static_cast<int>(rgba[pixel + 2]) + 2 * rgb.blue);
                            rgba[pixel + 3] = alpha ? mei_clamp_byte(
                                static_cast<int>(rgba[pixel + 3]) + 2 * spatial[alpha_block_offset + y_index][pos]) : 255;
                        } else {
                            rgba[pixel] = mei_clamp_byte(rgb.red);
                            rgba[pixel + 1] = mei_clamp_byte(rgb.green);
                            rgba[pixel + 2] = mei_clamp_byte(rgb.blue);
                            if (alpha)
                                rgba[pixel + 3] = static_cast<uint8_t>(spatial[alpha_block_offset + y_index][pos]);
                        }
                    }
                }
            }
        }
    };

    if (!executor.run || block_height < 2) {
        reconstruct_rows(0, block_height, nullptr);
    } else {
        std::vector<LumaRange> row_luma(block_height);
        auto dispatch = [&](size_t first_row, size_t end_row) noexcept {
            reconstruct_rows(first_row, end_row, row_luma.data());
        };
        const auto task = [](void *state, size_t first_row, size_t end_row) noexcept {
            (*static_cast<decltype(dispatch) *>(state))(first_row, end_row);
        };
        executor.run(executor.scheduler, block_height, task, &dispatch);
        for (const auto &row : row_luma) {
            minimum_luma = std::min(minimum_luma, row.minimum);
            maximum_luma = std::max(maximum_luma, row.maximum);
        }
    }
    if ((play_mode_flags & kMeiPlayNoLoopFilter) == 0) {
        MeiLoopFilterScratch scratch;
        if ((operation_flags & 0x04) != 0 || (play_mode_flags & kMeiPlayUseLoopFilter) != 0) {
            if (reference_rgba)
                *reference_rgba = rgba;
            scratch.apply(rgba, width, 0, 0, width, height);
        } else if ((operation_flags & 0x08) != 0) {
            // The authored local path updates the predictor itself.
            // The rolling implementation changes only scratch storage;
            // leave the reference empty to reuse the filtered display.
            mei_apply_local_loop_filter_421(rgba, width, height, motion_flags, scratch);
        }
    }
    return true;
}

Result<DecodedMeiFrame> decode_frame(ByteView payload, std::size_t width, std::size_t height,
    const MeiFrameRecord &record, ByteView previous, ByteView next, std::uint32_t flags,
    bool initial_preview, MeiTileExecutor executor) noexcept try {
    if (!payload.data || payload.size < 4 || payload.size != record.payload_size
        || payload.size > kMaxCodecInputBytes || width == 0 || height == 0
        || width > 16384 || height > 16384 || width > kMaxCodecOutputBytes / 4 / height)
        return {{}, {ErrorCode::invalid_input, "MEI frame dimensions or payload are outside supported bounds."}};
    const bool differential = !initial_preview && record.picture_type != 'I';
    const bool allow_bidir = differential && record.picture_type == 'B';
    if (!initial_preview &&
        (!differential ? record.record_type != "ImageFrm"
            : (record.record_type != "DiffeFrm" || (record.picture_type != 'P' && !allow_bidir))))
        return {{}, {ErrorCode::invalid_input, "MEI frame type and container record do not agree."}};
    const size_t blocks_per_macroblock = mei_blocks_per_macroblock(record.chroma, record.video_has_alpha);
    if (blocks_per_macroblock == 0)
        return {{}, {ErrorCode::unsupported, "Unsupported MEI DCT chroma layout."}};
    const auto pixel_bytes = width * height * 4;
    if (differential && (!previous.data || previous.size != pixel_bytes))
        return {{}, {ErrorCode::invalid_input, "Previous MEI reference frame has invalid dimensions."}};
    if (allow_bidir && (!next.data || next.size != pixel_bytes))
        return {{}, {ErrorCode::invalid_input, "MEI B-frame reference images have invalid dimensions."}};

    // Standalone callers also get an allocation bound. The outer extension
    // retained the tighter whole-session calculation (includes compressed
    // movie and metadata) in its owning adapter.
    const std::uint64_t coefficient_bytes = static_cast<std::uint64_t>((width + 15) / 16)
        * ((height + 15) / 16) * blocks_per_macroblock * 64;
    const std::uint64_t frame_live = payload.size
        + static_cast<std::uint64_t>(pixel_bytes) * (initial_preview ? 6 : 12)
        + coefficient_bytes * 4 + (initial_preview ? 0 : 2ULL * 1024ULL * 1024ULL)
        + (differential ? previous.size : 0) + (allow_bidir ? next.size : 0);
    if (frame_live > kMaxMeiWorkingSetBytes)
        return {{}, {ErrorCode::exhausted, "MEI frame estimated live working set would exceed the 256 MiB session budget."}};

    DecodedMeiFrame output;
    std::vector<std::int8_t> operations, motion_flags, motion_vectors;
    std::array<std::uint8_t, 128> quantization{};
    std::string error;
    output.entropy_decoded = decode_mei_i_frame_coefficients(payload.data, payload.size, width, height,
        blocks_per_macroblock, output.coefficients, quantization, operations, motion_flags, motion_vectors, error);
    if (!output.entropy_decoded)
        return {std::move(output), {ErrorCode::invalid_input, error.c_str()}};

    ByteView previous_pixels = differential ? previous : ByteView{};
    ByteView next_pixels = allow_bidir ? next : ByteView{};
#if !defined(YZK_CODEC_EXPERIMENTAL_MEI_PREDICTION)
    // Preserve the baseline ownership and allocation envelope on the
    // portable path. Native prediction only borrows for this call.
    std::vector<std::uint8_t> previous_copy, next_copy;
    if (differential) {
        previous_copy.assign(previous.data, previous.data + previous.size);
        previous_pixels = {previous_copy.data(), previous_copy.size()};
    }
    if (allow_bidir) {
        next_copy.assign(next.data, next.data + next.size);
        next_pixels = {next_copy.data(), next_copy.size()};
    }
#endif
    const bool reconstructed = reconstruct_mei_frame_pixels(width, height, record.chroma, record.video_has_alpha,
        output.coefficients,
        quantization, operations, output.rgba, output.minimum_luma, output.maximum_luma, error,
        differential, previous_pixels, differential ? &motion_flags : nullptr,
        differential ? &motion_vectors : nullptr, next_pixels, allow_bidir,
        record.operation_flags, flags, &output.reference_rgba, executor);
    if (!reconstructed)
        return {std::move(output), {ErrorCode::invalid_input, error.c_str()}};
    return {std::move(output), {}};
} catch (const std::bad_alloc &) {
    return {{}, {ErrorCode::allocation_failure, "Cannot allocate MEI frame buffers."}};
} catch (const std::exception &error) {
    return {{}, {ErrorCode::internal_error, error.what()}};
} catch (...) {
    return {{}, {ErrorCode::internal_error, "Unknown native codec error."}};
}

} // namespace

#if defined(YZK_CODEC_LOT_REFERENCE) || defined(YZK_CODEC_LOT_CORE_API)
#include "research/lot_i_reference.inc"
#endif

Result<DecodedMeiFrame> decode_mei_frame(ByteView encoded_frame, std::size_t width,
    std::size_t height, const MeiFrameRecord &record, ByteView previous_rgba,
    ByteView next_rgba, std::uint32_t flags, MeiTileExecutor executor) noexcept {
#if defined(YZK_CODEC_LOT_NATIVE_PREVIEW)
    if (record.profile == MeiVideoProfile::lapped_intra
        && !lot::LotMovie::admits_canvas(width, height))
        return {{}, {ErrorCode::unsupported, "LOT preview requires a guarded canvas."}};
    if (record.profile == MeiVideoProfile::lapped_intra && record.picture_type == 'I') {
        const auto mode = (flags & kMeiPlayNoLoopFilter) ? kMeiPlayNoLoopFilter
            : (flags & kMeiPlayUseLoopFilter) ? kMeiPlayUseLoopFilter : 0;
        auto picture = research::decode_lot_mixed_picture(
            encoded_frame, width, height, record, {}, {}, mode);
        if (!picture)
            return {{}, picture.status};
        DecodedMeiFrame frame;
        frame.rgba = std::move(picture.value.rgba);
        frame.reference_rgba = std::move(picture.value.reference_rgba);
        frame.entropy_decoded = true;
        return {std::move(frame), {}};
    }
#endif
    return decode_frame(encoded_frame, width, height, record, previous_rgba, next_rgba, flags, false, executor);
}

Result<DecodedMeiFrame> decode_mei_first_frame(ByteView encoded_frame,
    std::size_t width, std::size_t height, const MeiFrameRecord &record) noexcept {
#if defined(YZK_CODEC_LOT_NATIVE_PREVIEW)
    if (record.profile == MeiVideoProfile::lapped_intra)
        return decode_mei_frame(encoded_frame, width, height, record, {}, {}, 0, {});
#endif
    return decode_frame(encoded_frame, width, height, record, {}, {}, 0, true, {});
}

#if defined(YZK_CODEC_LOT_REFERENCE) || defined(YZK_CODEC_LOT_CORE_API)
namespace research {

Result<LotMixedPicture> decode_lot_mixed_picture(ByteView payload,
    std::size_t width, std::size_t height, const MeiFrameRecord &record,
    ByteView previous, ByteView next, std::uint32_t flags) noexcept try {
    if (!payload.data || payload.size < 4 || payload.size != record.payload_size
        || payload.size > 2U * 1024U * 1024U || width == 0 || height == 0
        || width > 1024 || height > 1024
        || mei_blocks_per_macroblock(record.chroma, record.video_has_alpha) == 0
        || payload.data[0] != 0x28 || payload.data[3] != 8
        || payload.data[1] != record.operation_flags || payload.data[2] != record.encode_type
        || (flags != 0 && flags != kMeiPlayNoLoopFilter && flags != kMeiPlayUseLoopFilter))
        return {{}, {ErrorCode::invalid_input, "Unsupported LOT mixed picture."}};

    if (record.picture_type != 'I') {
        if (record.encode_type != 1 || record.record_type != "DiffeFrm"
            || !((record.picture_type == 'P' && record.operation_flags == 5)
                || (record.picture_type == 'B' && record.operation_flags == 7)))
            return {{}, {ErrorCode::unsupported, "LOT research admits only DCT delta pictures."}};
        auto frame = decode_mei_frame(payload, width, height, record, previous, next, flags);
        if (!frame) return {{}, frame.status};
        return {{std::move(frame.value.rgba), std::move(frame.value.reference_rgba)}, {}};
    }
    if (record.encode_type != 0 || record.record_type != "ImageFrm" || record.operation_flags != 4)
        return {{}, {ErrorCode::unsupported, "LOT research admits only LOT anchors."}};

    auto image = decode_lot_i(payload, width, height, record.chroma, false, record.video_has_alpha);
    if (!image) return {{}, image.status};
    LotMixedPicture output;
    if (record.video_has_alpha) {
        output.rgba = std::move(image.value.rgba);
    } else {
        output.rgba.resize(width * height * 4, 255);
        for (std::size_t pixel = 0; pixel < width * height; ++pixel)
            std::copy_n(image.value.rgb.data() + 3 * pixel, 3, output.rgba.data() + 4 * pixel);
    }
    // Predictions use the raw anchor. Filtering only its displayed copy
    // also matches the ordinary DCT full-picture filter contract.
    mei_finish_filter(output.rgba, width, height, nullptr, record.operation_flags,
        flags, &output.reference_rgba);
    return {std::move(output), {}};
} catch (const std::bad_alloc &) {
    return {{}, {ErrorCode::allocation_failure, "Cannot allocate LOT mixed picture buffers."}};
} catch (...) {
    return {{}, {ErrorCode::internal_error, "Unknown LOT mixed picture error."}};
}

} // namespace research
#endif

} // namespace yzk::codec
