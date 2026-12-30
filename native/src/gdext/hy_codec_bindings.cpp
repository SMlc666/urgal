#include "godot_bindings.hpp"
#include "hy_codec.hpp"
#include "urgal_rgba.hpp"

#include <algorithm>
#include <cstring>

namespace urgal::gdext {
namespace {

struct UrgalHyCodecInstance { int magic = 0x5552474C; };

GDExtensionObjectPtr hy_codec_create(void*) noexcept {
    return create_refcounted<UrgalHyCodecInstance>("UrgalHyCodec");
}

// Method callbacks
// Uniform seven-bit crossfade between equal-sized immutable RGBA frames.
void call_crossfade_rgba(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 3) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto src = variant_to_bytes(args[0]);
    const auto dst = variant_to_bytes(args[1]);
    const auto weight = variant_to_int64(args[2]);
    if (src.size() != dst.size() || src.size() % 4 || weight < 0 || weight > 128) {
        set_return_bytes(r_ret, {});
        return;
    }
    const int mix = static_cast<int>(weight);
    for (size_t i = 0; i < src.size(); ++i)
        src[i] = (src[i] * (128 - mix) + dst[i] * mix) >> 7;
    set_return_bytes(r_ret, src);
}


// Per-pixel variant of the same Q7 blend. Mask interpretation belongs
// to the caller; the native operation only translates indices to weights.
void call_masked_crossfade_q7_rgba(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 4) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto src = variant_to_bytes(args[0]);
    const auto dst = variant_to_bytes(args[1]);
    const auto mask = variant_to_bytes(args[2]);
    const auto weights = variant_to_bytes(args[3]);
    if (!urgal::rgba::masked_crossfade_q7(src, dst, mask, weights)) {
        set_return_bytes(r_ret, {});
        return;
    }
    set_return_bytes(r_ret, src);
}


void call_rgba8_is_fully_opaque(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args,
                                 GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 1) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    const auto rgba = variant_to_bytes(args[0], urgal::rgba::max_opacity_scan_bytes);
    set_return_bool(r_ret, urgal::rgba::fully_opaque(rgba));
}

void call_partial_alpha_rgba(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 3) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto dst = variant_to_bytes(args[0]);
    const auto src = variant_to_bytes(args[1]);
    if (!urgal::rgba::partial_alpha(dst, src, variant_to_int64(args[2])))
        dst.clear();
    set_return_bytes(r_ret, dst);
}

void call_actor_alpha_q7_rgba(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 4) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto dst = variant_to_bytes(args[0]);
    const auto src = variant_to_bytes(args[1]);
    if (!urgal::rgba::actor_alpha_q7(dst, src, variant_to_int64(args[2]), variant_to_int64(args[3])))
        dst.clear();
    set_return_bytes(r_ret, dst);
}

void call_rain_streaks_rgba(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args,
                            GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 2) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    const auto lines = variant_to_bytes(args[1], urgal::rgba::max_rain_streak_bytes);
    auto frame = variant_to_bytes(args[0], urgal::rgba::rain_frame_bytes);
    if (!urgal::rgba::rain_streaks(frame, lines))
        frame.clear();
    set_return_bytes(r_ret, frame);
}

// Stage Water gather: per-phase biased offsets supplied by the renderer.
void call_water_warp_rgba(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args,
                          GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    constexpr int width = 640;
    constexpr int height = 480;
    constexpr size_t frame_bytes = width * height * 4;
    constexpr size_t radius_bytes = width * height / 4;
    const auto radius = variant_to_bytes(args[1], radius_bytes);
    const auto offsets = variant_to_bytes(args[2], 256);
    if (radius.size() != radius_bytes || offsets.size() != 256) {
        set_return_bytes(r_ret, {});
        return;
    }
    const auto source = variant_to_bytes(args[0], frame_bytes);
    if (source.size() != frame_bytes) {
        set_return_bytes(r_ret, {});
        return;
    }
    std::vector<uint8_t> output(frame_bytes);
    for (int y = 0; y < height; ++y) {
        const auto* quadrant_row = radius.data() + std::min(y, height - 1 - y) * (width / 2);
        for (int x = 0; x < width; ++x) {
            const int delta = static_cast<int>(offsets[quadrant_row[std::min(x, width - 1 - x)]]) - 127;
            const int sy = std::clamp(y + delta, 0, height - 1);
            const int sx = std::clamp(x + delta, 0, width - 1);
            // Copy the complete packed pixel without alignment or endian assumptions.
            std::memcpy(output.data() + 4 * (y * width + x), source.data() + 4 * (sy * width + sx), 4);
        }
    }
    set_return_bytes(r_ret, output);
}

// Novel tone: scale channels, quantize to RGB565, then expand back
// to RGBA8. This differs from halving 8-bit bytes. Preserve source alpha.
void call_half_rgb565_rgba(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 3) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto data = variant_to_bytes(args[0]);
    const auto width = variant_to_int64(args[1]);
    const auto height = variant_to_int64(args[2]);
    const auto tone = argc == 4 ? variant_to_int64(args[3]) : 64;
    const size_t pixels = data.size() / 4;
    if (tone < 0 || tone > 128 || width <= 0 || height <= 0 || data.size() % 4 ||
        pixels % static_cast<uint64_t>(width) || pixels / static_cast<uint64_t>(width) != static_cast<uint64_t>(height)) {
        set_return_bytes(r_ret, {});
        return;
    }
    for (size_t i = 0; i < data.size(); i += 4) {
        const int red = (data[i] * tone) >> 10;
        const int green = (data[i + 1] * tone) >> 9;
        const int blue = (data[i + 2] * tone) >> 10;
        data[i] = (red << 3) | (red >> 2);
        data[i + 1] = (green << 2) | (green >> 4);
        data[i + 2] = (blue << 3) | (blue >> 2);
    }
    set_return_bytes(r_ret, data);
}


void call_crc16(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 1) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto data = variant_to_bytes(args[0]);
    uint16_t c = urgal::hy::crc16(data.data(), data.size());
    set_return_int(r_ret, static_cast<int64_t>(c));
}

void call_cocotte_decode(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 2) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto data = variant_to_bytes(args[0]);
    int64_t expected = variant_to_int64(args[1]);
    auto out = urgal::hy::cocotte_decode(data.data(), data.size(), static_cast<size_t>(expected > 0 ? expected : 0));
    set_return_bytes(r_ret, out);
}

void call_mariel_decode(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 2) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto data = variant_to_bytes(args[0]);
    int64_t expected = variant_to_int64(args[1]);
    auto out = urgal::hy::mariel_decode(data.data(), data.size(), static_cast<size_t>(expected > 0 ? expected : 0));
    set_return_bytes(r_ret, out);
}

// RGBA snapshots, one grayscale rule byte per pixel. The brightest part of
// the rule reveals the destination first; never reuse a blended frame as input.
void call_rule_blend_rgba(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 4) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto out = variant_to_bytes(args[0]);
    const auto dst = variant_to_bytes(args[1]);
    const auto rule = variant_to_bytes(args[2]);
    const auto step = variant_to_int64(args[3]);
    if (out.size() != dst.size() || out.size() % 4 || out.size() / 4 != rule.size()
        || step < 0 || step > 255) {
        set_return_bytes(r_ret, {});
        return;
    }
    const int threshold = 240 - static_cast<int>(step);
    for (size_t p = 0; p < rule.size(); ++p) {
        const int level = rule[p] - threshold;
        if (level <= 0 || step == 0) continue;
        if (level >= 15) {
            std::memcpy(&out[p * 4], &dst[p * 4], 4);
            continue;
        }
        // Native scalar 4C5554 uses a seven-bit alpha and arithmetic shift.
        const int weight = (level * 17 + 1) >> 1;
        for (size_t c = p * 4; c < p * 4 + 4; ++c)
            out[c] = (out[c] * (128 - weight) + dst[c] * weight) >> 7;
    }
    set_return_bytes(r_ret, out);
}

void call_mariel_encode(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 1) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto data = variant_to_bytes(args[0]);
    auto out = urgal::hy::mariel_encode(data.data(), data.size());
    set_return_bytes(r_ret, out);
}

void call_not_coding(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 1) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto data = variant_to_bytes(args[0]);
    auto out = urgal::hy::not_coding(data.data(), data.size());
    set_return_bytes(r_ret, out);
}

void call_range_encode(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 1) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto data = variant_to_bytes(args[0]);
    auto out = urgal::hy::range_encode(data.data(), data.size());
    set_return_bytes(r_ret, out);
}

void call_range_decode(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 2) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto data = variant_to_bytes(args[0]);
    int64_t expected = variant_to_int64(args[1]);
    auto out = urgal::hy::range_decode(data.data(), data.size(), static_cast<size_t>(expected > 0 ? expected : 0));
    set_return_bytes(r_ret, out);
}

void call_decode_ms_adpcm(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 3) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    const auto data = variant_to_bytes(args[0], urgal::hy::ms_adpcm_max_input);
    set_return_bytes(r_ret, urgal::hy::decode_ms_adpcm(data.data(), data.size(), variant_to_int64(args[1]), variant_to_int64(args[2])));
}

void call_decode_ms_adpcm_mono(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 2) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    const auto data = variant_to_bytes(args[0]);
    set_return_bytes(r_ret, urgal::hy::decode_ms_adpcm_mono(data.data(), data.size(), variant_to_int64(args[1])));
}

void call_decode_adp1_pcm(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 1) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto data = variant_to_bytes(args[0]);
    auto res = urgal::hy::decode_adp1(data.data(), data.size());
    std::vector<uint8_t> pcm_bytes(res.pcm.size() * 2);
    if (!res.pcm.empty()) {
        std::memcpy(pcm_bytes.data(), res.pcm.data(), pcm_bytes.size());
    }
    set_return_bytes(r_ret, pcm_bytes);
}

void call_hypack_list_tsv(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 1) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto path = variant_to_std_string(args[0]);
    urgal::hy::HyPackArchive pak;
    if (!pak.open(path)) {
        set_return_string(r_ret, "");
        return;
    }
    set_return_string(r_ret, pak.to_tsv_manifest());
}

void call_hypack_has_entry(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 2) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    urgal::hy::HyPackArchive pak;
    set_return_int(r_ret, pak.open(variant_to_std_string(args[0])) && pak.find_entry(variant_to_std_string(args[1])) ? 1 : 0);
}

void call_hypack_read_entry(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 2) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto path = variant_to_std_string(args[0]);
    auto entry = variant_to_std_string(args[1]);
    urgal::hy::HyPackArchive pak;
    if (!pak.open(path)) {
        set_return_bytes(r_ret, {});
        return;
    }
    // Use this open archive's exact lookup result, not a cached TSV
    // manifest: both input allocation and decompression must fit the cap.
    if (argc == 3) {
        const int64_t limit = variant_to_int64(args[2]);
        const auto* item = pak.find_entry(entry);
        if (!item || limit <= 0 || !item->usize || !item->psize ||
            item->usize > limit || item->psize > limit) {
            set_return_bytes(r_ret, {});
            return;
        }
        auto bytes = pak.read_entry(*item, true);
        if (bytes.size() != item->usize) bytes.clear();
        set_return_bytes(r_ret, bytes);
        return;
    }
    auto out = pak.read_file(entry, true);
    set_return_bytes(r_ret, out);
}

void call_hypack_read_first_nonempty(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args,
                                    GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 3) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    const auto path = variant_to_std_string(args[0]);
    const auto first = variant_to_std_string(args[1]);
    const auto second = variant_to_std_string(args[2]);
    set_return_bytes(r_ret, urgal::hy::HyPackArchive::read_first_nonempty(path, first, second));
}

} // namespace

void register_hy_codec_bindings() {
    register_refcounted_class("UrgalHyCodec", hy_codec_create, free_refcounted<UrgalHyCodecInstance>,
                              [](GDExtensionStringNamePtr cls) {
        register_method(cls, "crossfade_rgba", call_crossfade_rgba, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
            {{"src", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}, {"dst", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY},
             {"weight", GDEXTENSION_VARIANT_TYPE_INT}});
        register_method(cls, "masked_crossfade_q7_rgba", call_masked_crossfade_q7_rgba,
            GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
            {{"src", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}, {"dst", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY},
             {"mask", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}, {"weights", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}});
        register_method(cls, "rgba8_is_fully_opaque", call_rgba8_is_fully_opaque, GDEXTENSION_VARIANT_TYPE_BOOL,
            {{"rgba", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}});
        register_method(cls, "partial_alpha_rgba", call_partial_alpha_rgba, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
            {{"dst", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}, {"src", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY},
             {"opacity", GDEXTENSION_VARIANT_TYPE_INT}});
        register_method(cls, "actor_alpha_q7_rgba", call_actor_alpha_q7_rgba, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
            {{"dst", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}, {"src", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY},
             {"opacity", GDEXTENSION_VARIANT_TYPE_INT}, {"opaque", GDEXTENSION_VARIANT_TYPE_INT}});
        register_method(cls, "rain_streaks_rgba", call_rain_streaks_rgba, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
            {{"dst", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}, {"lines", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}});
        register_method(cls, "water_warp_rgba", call_water_warp_rgba, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
            {{"src", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}, {"radius", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY},
             {"offsets", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}});
        register_method(cls, "half_rgb565_rgba", call_half_rgb565_rgba, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
            {{"rgba", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}, {"width", GDEXTENSION_VARIANT_TYPE_INT}, {"height", GDEXTENSION_VARIANT_TYPE_INT}});
        register_method(cls, "tone_rgb565_rgba", call_half_rgb565_rgba, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
            {{"rgba", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}, {"width", GDEXTENSION_VARIANT_TYPE_INT},
             {"height", GDEXTENSION_VARIANT_TYPE_INT}, {"tone", GDEXTENSION_VARIANT_TYPE_INT}});
        register_method(cls, "crc16", call_crc16, GDEXTENSION_VARIANT_TYPE_INT,
            {{"data", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}});
        register_method(cls, "cocotte_decode", call_cocotte_decode, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
            {{"data", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}, {"expected_size", GDEXTENSION_VARIANT_TYPE_INT}});
        register_method(cls, "mariel_decode", call_mariel_decode, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
            {{"data", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}, {"expected_size", GDEXTENSION_VARIANT_TYPE_INT}});
        register_method(cls, "rule_blend_rgba", call_rule_blend_rgba, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
            {{"src", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}, {"dst", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY},
             {"rule", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}, {"step", GDEXTENSION_VARIANT_TYPE_INT}});
        register_method(cls, "mariel_encode", call_mariel_encode, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
            {{"data", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}});
        register_method(cls, "not_coding", call_not_coding, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
            {{"data", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}});
        register_method(cls, "range_encode", call_range_encode, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
            {{"data", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}});
        register_method(cls, "range_decode", call_range_decode, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
            {{"data", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}, {"expected_size", GDEXTENSION_VARIANT_TYPE_INT}});
        register_method(cls, "decode_ms_adpcm", call_decode_ms_adpcm, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
            {{"data", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}, {"block_align", GDEXTENSION_VARIANT_TYPE_INT},
             {"channels", GDEXTENSION_VARIANT_TYPE_INT}});
        register_method(cls, "decode_ms_adpcm_mono", call_decode_ms_adpcm_mono, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
            {{"data", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}, {"block_align", GDEXTENSION_VARIANT_TYPE_INT}});
        register_method(cls, "decode_adp1_pcm", call_decode_adp1_pcm, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
            {{"data", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}});
        register_method(cls, "hypack_list_tsv", call_hypack_list_tsv, GDEXTENSION_VARIANT_TYPE_STRING,
            {{"pak_path", GDEXTENSION_VARIANT_TYPE_STRING}});
        register_method(cls, "hypack_has_entry", call_hypack_has_entry, GDEXTENSION_VARIANT_TYPE_INT,
            {{"pak_path", GDEXTENSION_VARIANT_TYPE_STRING}, {"entry_name", GDEXTENSION_VARIANT_TYPE_STRING}});
        register_method(cls, "hypack_read_entry", call_hypack_read_entry, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
            {{"pak_path", GDEXTENSION_VARIANT_TYPE_STRING}, {"entry_name", GDEXTENSION_VARIANT_TYPE_STRING}});

        register_method(cls, "hypack_read_entry_bounded", call_hypack_read_entry, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
            {{"pak_path", GDEXTENSION_VARIANT_TYPE_STRING}, {"entry_name", GDEXTENSION_VARIANT_TYPE_STRING},
             {"limit", GDEXTENSION_VARIANT_TYPE_INT}});
        register_method(cls, "hypack_read_first_nonempty", call_hypack_read_first_nonempty,
            GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
            {{"pak_path", GDEXTENSION_VARIANT_TYPE_STRING}, {"first", GDEXTENSION_VARIANT_TYPE_STRING},
             {"second", GDEXTENSION_VARIANT_TYPE_STRING}});
    });
}

} // namespace urgal::gdext
