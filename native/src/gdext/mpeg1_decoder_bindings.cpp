#include "godot_bindings.hpp"
#include "mpeg1_decoder.hpp"

namespace urgal::gdext {
namespace {

// Native clean-room MPEG-1 PS + Video + MP2 Audio Decoder instance (Google Highway SIMD)
struct UrgalMpeg1DecoderInstance {
    urgal::mpeg1::UrgalMpeg1DecoderCore core;
    std::vector<uint8_t> rgba_buf;
    std::vector<int16_t> pcm_buf;
};

GDExtensionObjectPtr mpeg1_decoder_create(void*) noexcept {
    return create_refcounted<UrgalMpeg1DecoderInstance>("UrgalMpeg1Decoder");
}

void call_mpeg1_open_file(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 1) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto* inst = static_cast<UrgalMpeg1DecoderInstance*>(instance);
    auto path = variant_to_std_string(args[0]);
    set_return_int(r_ret, inst->core.open(path) ? 1 : 0);
}

void call_mpeg1_close(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    auto* inst = static_cast<UrgalMpeg1DecoderInstance*>(instance);
    inst->core.close();
    set_return_int(r_ret, 1);
}

void call_mpeg1_seek_start(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    auto* inst = static_cast<UrgalMpeg1DecoderInstance*>(instance);
    set_return_int(r_ret, inst->core.seek_start() ? 1 : 0);
}

void call_mpeg1_get_width(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    set_return_int(r_ret, static_cast<UrgalMpeg1DecoderInstance*>(instance)->core.width());
}

void call_mpeg1_get_height(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    set_return_int(r_ret, static_cast<UrgalMpeg1DecoderInstance*>(instance)->core.height());
}

void call_mpeg1_get_fps(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    set_return_float(r_ret, static_cast<UrgalMpeg1DecoderInstance*>(instance)->core.fps());
}

void call_mpeg1_get_sample_rate(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    set_return_int(r_ret, static_cast<UrgalMpeg1DecoderInstance*>(instance)->core.sample_rate());
}

void call_mpeg1_get_video_pts(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    set_return_float(r_ret, static_cast<UrgalMpeg1DecoderInstance*>(instance)->core.video_pts());
}

void call_mpeg1_get_simd_target(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    set_return_string(r_ret, static_cast<UrgalMpeg1DecoderInstance*>(instance)->core.simd_target());
}

void call_mpeg1_decode_video_frame_rgba(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    auto* inst = static_cast<UrgalMpeg1DecoderInstance*>(instance);
    if (inst->core.decode_video_frame_rgba(inst->rgba_buf)) {
        set_return_bytes(r_ret, inst->rgba_buf);
    } else {
        set_return_raw_bytes(r_ret, nullptr, 0);
    }
}

void call_mpeg1_decode_audio_pcm(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    auto* inst = static_cast<UrgalMpeg1DecoderInstance*>(instance);
    size_t min_samples = 1152;
    if (argc >= 1) {
        int64_t req = variant_to_int64(args[0]);
        if (req > 0) min_samples = static_cast<size_t>(req);
    }
    size_t got = inst->core.decode_audio_pcm(inst->pcm_buf, min_samples);
    if (got > 0 && !inst->pcm_buf.empty()) {
        set_return_raw_bytes(r_ret, reinterpret_cast<const uint8_t*>(inst->pcm_buf.data()), inst->pcm_buf.size() * sizeof(int16_t));
    } else {
        set_return_raw_bytes(r_ret, nullptr, 0);
    }
}

} // namespace

void register_mpeg1_decoder_bindings() {
    register_refcounted_class("UrgalMpeg1Decoder", mpeg1_decoder_create, free_refcounted<UrgalMpeg1DecoderInstance>,
                              [](GDExtensionStringNamePtr cls) {
        register_method(cls, "open_file", call_mpeg1_open_file, GDEXTENSION_VARIANT_TYPE_INT,
            {{"path", GDEXTENSION_VARIANT_TYPE_STRING}});
        register_method(cls, "close", call_mpeg1_close, GDEXTENSION_VARIANT_TYPE_INT, {});
        register_method(cls, "seek_start", call_mpeg1_seek_start, GDEXTENSION_VARIANT_TYPE_INT, {});
        register_method(cls, "get_width", call_mpeg1_get_width, GDEXTENSION_VARIANT_TYPE_INT, {});
        register_method(cls, "get_height", call_mpeg1_get_height, GDEXTENSION_VARIANT_TYPE_INT, {});
        register_method(cls, "get_fps", call_mpeg1_get_fps, GDEXTENSION_VARIANT_TYPE_FLOAT, {});
        register_method(cls, "get_sample_rate", call_mpeg1_get_sample_rate, GDEXTENSION_VARIANT_TYPE_INT, {});
        register_method(cls, "get_video_pts", call_mpeg1_get_video_pts, GDEXTENSION_VARIANT_TYPE_FLOAT, {});
        register_method(cls, "get_simd_target", call_mpeg1_get_simd_target, GDEXTENSION_VARIANT_TYPE_STRING, {});
        register_method(cls, "decode_video_frame_rgba", call_mpeg1_decode_video_frame_rgba, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, {});
        register_method(cls, "decode_audio_pcm", call_mpeg1_decode_audio_pcm, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
            {{"min_samples", GDEXTENSION_VARIANT_TYPE_INT}});
    });
}

} // namespace urgal::gdext
