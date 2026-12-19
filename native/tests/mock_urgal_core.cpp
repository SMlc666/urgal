#include "urgal_core_api.h"

#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <limits>
#include <string>
#include <vector>

struct UrgalCoreInstance {
    uint32_t width = 0;
    uint32_t height = 0;
    uint32_t sample_rate = 48000;
    uint32_t channels = 2;
    uint32_t instance_id = 0;
    uint64_t frame_index = 0;
    uint64_t fb_generation = 0;
    uint64_t audio_phase = 0;

    float last_pointer_x = 0.0f;
    float last_pointer_y = 0.0f;
    uint32_t last_pointer_kind = 0;
    uint32_t last_pointer_button = 0;

    uint32_t last_key_kind = 0;
    uint32_t last_keycode = 0;
    uint32_t last_modifiers = 0;
    uint32_t quit_requested = 0;

    std::vector<uint8_t> framebuffer;
    std::string last_error_msg;
    UrgalHostCallbacksV1 host_cb{};
    bool has_host_cb = false;
    bool vfs_boot_seen = false;
    bool vfs_save_seen = false;
};

namespace {

std::atomic<uint32_t> g_total_creates{0};
std::atomic<uint32_t> g_total_destroys{0};

uint32_t clamp_float_to_u32(float v) noexcept {
    if (!std::isfinite(v) || v <= 0.0f) {
        return 0u;
    }
    constexpr float kMaxSafe = 65535.0f;
    if (v >= kMaxSafe) {
        return 65535u;
    }
    return static_cast<uint32_t>(v);
}

void emit_log(UrgalCoreInstance* inst, UrgalLogLevel level, const char* msg) {
    if (inst && inst->has_host_cb && inst->host_cb.log && msg) {
        inst->host_cb.log(inst->host_cb.user_data, static_cast<uint32_t>(level), msg, std::strlen(msg));
    }
}

void paint_framebuffer(UrgalCoreInstance* inst) {
    if (!inst) return;
    const size_t total_bytes = static_cast<size_t>(inst->width) * static_cast<size_t>(inst->height) * 4u;
    if (inst->framebuffer.size() != total_bytes) {
        inst->framebuffer.assign(total_bytes, 0u);
    }
    const uint8_t r = static_cast<uint8_t>((inst->frame_index * 17u + inst->instance_id * 31u) & 0xFFu);
    const uint8_t g = static_cast<uint8_t>((clamp_float_to_u32(inst->last_pointer_x) + inst->last_pointer_button * 19u) & 0xFFu);
    const uint8_t b = static_cast<uint8_t>((inst->last_keycode + inst->last_modifiers * 7u) & 0xFFu);
    const uint8_t a = inst->vfs_boot_seen ? 0xFFu : 0xFEu;

    for (size_t i = 0; i < total_bytes; i += 4u) {
        inst->framebuffer[i + 0u] = r;
        inst->framebuffer[i + 1u] = g;
        inst->framebuffer[i + 2u] = b;
        inst->framebuffer[i + 3u] = a;
    }
    // Encode instance_id in pixel 1 (if available) so tests can verify the .so stayed resident.
    if (total_bytes >= 8u) {
        inst->framebuffer[4u] = static_cast<uint8_t>(inst->instance_id & 0xFFu);
        inst->framebuffer[5u] = static_cast<uint8_t>(g_total_destroys.load(std::memory_order_relaxed) & 0xFFu);
        inst->framebuffer[6u] = static_cast<uint8_t>(inst->last_key_kind & 0xFFu);
        inst->framebuffer[7u] = 0xFFu;
    }
    if (total_bytes >= 12u)
        inst->framebuffer[8u] = inst->vfs_save_seen ? 0xC3u : r;
    ++inst->fb_generation;
}

int32_t mock_create(const UrgalCreateDescV1* desc, UrgalCoreInstance** out_instance) {
    if (!desc || !out_instance) return URGAL_CORE_ERR_INVALID_ARG;
    if (desc->struct_size < sizeof(UrgalCreateDescV1)) return URGAL_CORE_ERR_ABI_MISMATCH;
    if (desc->viewport_width == 0 || desc->viewport_height == 0) return URGAL_CORE_ERR_INVALID_ARG;
    if (desc->viewport_width > 4096 || desc->viewport_height > 4096) return URGAL_CORE_ERR_INVALID_ARG;

    auto* inst = new UrgalCoreInstance();
    inst->width = desc->viewport_width;
    inst->height = desc->viewport_height;
    inst->sample_rate = desc->audio_sample_rate != 0u ? desc->audio_sample_rate : 48000u;
    inst->channels = desc->audio_channels != 0u ? desc->audio_channels : 2u;
    inst->instance_id = g_total_creates.fetch_add(1u, std::memory_order_relaxed) + 1u;

    if (desc->host_callbacks && desc->host_callbacks->struct_size >= sizeof(UrgalHostCallbacksV1)) {
        inst->host_cb = *desc->host_callbacks;
        inst->has_host_cb = true;
    }

    if (desc->vfs) {
        if (urgal_vfs_validate_v1(desc->vfs) == 0) {
            delete inst;
            return URGAL_CORE_ERR_ABI_MISMATCH;
        }
        UrgalVfsStat st{};
        if (desc->vfs->stat(desc->vfs->ctx, "game/boot.txt", &st) == 0 && st.kind == URGAL_VFS_KIND_FILE) {
            inst->vfs_boot_seen = true;
        }
        // Synthetic fixture: two normal files with the same logical leaf
        // exist in different mount scopes. A save read must select save.
        const auto* vfs = desc->vfs;
        UrgalVfsFileHandle handle{};
        if (vfs->open_read(vfs->ctx, "@save/slot.txt", &handle) == 0) {
            uint8_t marker = 0;
            inst->vfs_save_seen = vfs->file_read(vfs->ctx, handle, &marker, 1) == 1 && marker == 'S';
            vfs->file_close(vfs->ctx, handle);
            if (inst->vfs_save_seen && vfs->write_all) {
                constexpr uint8_t committed[] = {'N', 'e', 'w'};
                inst->vfs_save_seen =
                    vfs->write_all(vfs->ctx, "@save/slot.txt", committed, sizeof(committed)) == 0;
            }
        }
    }

    paint_framebuffer(inst);
    emit_log(inst, URGAL_LOG_INFO, "mock_urgal_core: instance created");
    *out_instance = inst;
    return URGAL_CORE_OK;
}

void mock_destroy(UrgalCoreInstance* instance) {
    if (!instance) return;
    emit_log(instance, URGAL_LOG_INFO, "mock_urgal_core: instance destroyed");
    g_total_destroys.fetch_add(1u, std::memory_order_relaxed);
    delete instance;
}

int32_t mock_step(UrgalCoreInstance* instance, uint64_t dt_us, UrgalStepResultV1* out_result) {
    if (!instance || !out_result) return URGAL_CORE_ERR_INVALID_ARG;
    if (out_result->struct_size < sizeof(UrgalStepResultV1)) return URGAL_CORE_ERR_ABI_MISMATCH;
    (void)dt_us;

    ++instance->frame_index;
    paint_framebuffer(instance);

    out_result->flags = URGAL_STEP_FLAG_FRAME_DIRTY | URGAL_STEP_FLAG_AUDIO_ACTIVE;
    if (instance->quit_requested != 0u) {
        out_result->flags |= URGAL_STEP_FLAG_QUIT_REQUESTED;
    }
    out_result->frame_index = instance->frame_index;
    out_result->next_poll_hint_ms = 16u;
    out_result->exit_code = 0;
    return URGAL_CORE_OK;
}

int32_t mock_acquire_framebuffer(UrgalCoreInstance* instance, UrgalFramebufferViewV1* out_view) {
    if (!instance || !out_view) return URGAL_CORE_ERR_INVALID_ARG;
    if (out_view->struct_size < sizeof(UrgalFramebufferViewV1)) return URGAL_CORE_ERR_ABI_MISMATCH;

    out_view->width = instance->width;
    out_view->height = instance->height;
    out_view->stride_bytes = instance->width * 4u;
    out_view->pixel_format = URGAL_PIXEL_FORMAT_RGBA8888;
    out_view->reserved = 0u;
    out_view->generation = instance->fb_generation;
    out_view->pixels = instance->framebuffer.data();
    out_view->byte_len = instance->framebuffer.size();
    return URGAL_CORE_OK;
}

void mock_release_framebuffer(UrgalCoreInstance* instance, const UrgalFramebufferViewV1* view) {
    (void)instance;
    (void)view;
}

int32_t mock_audio_pull_f32(
    UrgalCoreInstance* instance,
    float* out_interleaved_pcm,
    uint32_t frame_count,
    uint32_t channels
) {
    if (!instance || !out_interleaved_pcm || channels == 0u) return URGAL_CORE_ERR_INVALID_ARG;
    if (frame_count > static_cast<uint32_t>(std::numeric_limits<int32_t>::max())) {
        return URGAL_CORE_ERR_INVALID_ARG;
    }
    if (frame_count == 0u) return 0;

    constexpr float kTwoPi = 6.28318530717958647692f;
    const float freq = 440.0f;
    const float sr = static_cast<float>(instance->sample_rate);
    for (uint32_t f = 0; f < frame_count; ++f) {
        const float t = static_cast<float>(instance->audio_phase++) / sr;
        const float sample = 0.25f * std::sin(kTwoPi * freq * t);
        for (uint32_t c = 0; c < channels; ++c) {
            out_interleaved_pcm[static_cast<size_t>(f) * channels + c] =
                (c == 0u) ? sample : -sample;
        }
    }
    return static_cast<int32_t>(frame_count);
}

int32_t mock_on_pointer(
    UrgalCoreInstance* instance,
    uint32_t kind,
    float x,
    float y,
    uint32_t button,
    float wheel_delta_x,
    float wheel_delta_y,
    uint32_t modifiers
) {
    if (!instance) return URGAL_CORE_ERR_INVALID_ARG;
    (void)wheel_delta_x;
    (void)wheel_delta_y;
    instance->last_pointer_kind = kind;
    instance->last_pointer_x = x;
    instance->last_pointer_y = y;
    instance->last_pointer_button = button;
    instance->last_modifiers = modifiers;
    return URGAL_CORE_OK;
}

int32_t mock_on_key(
    UrgalCoreInstance* instance,
    uint32_t kind,
    uint32_t keycode,
    uint32_t scancode,
    uint32_t unicode_cp,
    uint32_t modifiers
) {
    if (!instance) return URGAL_CORE_ERR_INVALID_ARG;
    (void)scancode;
    (void)unicode_cp;
    instance->last_key_kind = kind;
    instance->last_keycode = keycode;
    instance->last_modifiers = modifiers;
    if (kind == URGAL_KEY_DOWN && keycode == 27u) {
        instance->quit_requested = 1u;
        if (instance->has_host_cb && instance->host_cb.request_quit) {
            instance->host_cb.request_quit(instance->host_cb.user_data, 0);
        }
    }
    return URGAL_CORE_OK;
}

int32_t mock_on_resize(UrgalCoreInstance* instance, uint32_t width, uint32_t height) {
    if (!instance || width == 0u || height == 0u || width > 4096u || height > 4096u) {
        return URGAL_CORE_ERR_INVALID_ARG;
    }
    instance->width = width;
    instance->height = height;
    paint_framebuffer(instance);
    return URGAL_CORE_OK;
}

const char* mock_last_error(UrgalCoreInstance* instance) {
    if (!instance) return "";
    return instance->last_error_msg.c_str();
}

const UrgalCoreApiV1 kValidApi = {
    URGAL_CORE_ABI_VERSION_1,
    static_cast<uint32_t>(sizeof(UrgalCoreApiV1)),
    URGAL_ENGINE_MOCK,
    URGAL_RENDER_MODE_BIT(URGAL_RENDER_MODE_CPU_FRAMEBUFFER),
    "urgal_mock_core",
    "0.1.0",
    mock_create,
    mock_destroy,
    mock_step,
    mock_acquire_framebuffer,
    mock_release_framebuffer,
    nullptr,
    nullptr,
    nullptr,
    mock_audio_pull_f32,
    mock_on_pointer,
    mock_on_key,
    mock_on_resize,
    mock_last_error
};

const UrgalCoreApiV1 kBadVersionApi = {
    999u,
    static_cast<uint32_t>(sizeof(UrgalCoreApiV1)),
    URGAL_ENGINE_MOCK,
    URGAL_RENDER_MODE_BIT(URGAL_RENDER_MODE_CPU_FRAMEBUFFER),
    "urgal_mock_core_bad_ver",
    "0.1.0",
    mock_create,
    mock_destroy,
    mock_step,
    mock_acquire_framebuffer,
    mock_release_framebuffer,
    nullptr,
    nullptr,
    nullptr,
    mock_audio_pull_f32,
    mock_on_pointer,
    mock_on_key,
    mock_on_resize,
    mock_last_error
};

const UrgalCoreApiV1 kBadSizeApi = {
    URGAL_CORE_ABI_VERSION_1,
    16u,
    URGAL_ENGINE_MOCK,
    URGAL_RENDER_MODE_BIT(URGAL_RENDER_MODE_CPU_FRAMEBUFFER),
    "urgal_mock_core_bad_size",
    "0.1.0",
    mock_create,
    mock_destroy,
    mock_step,
    mock_acquire_framebuffer,
    mock_release_framebuffer,
    nullptr,
    nullptr,
    nullptr,
    mock_audio_pull_f32,
    mock_on_pointer,
    mock_on_key,
    mock_on_resize,
    mock_last_error
};

const UrgalCoreApiV1 kMissingCbApi = {
    URGAL_CORE_ABI_VERSION_1,
    static_cast<uint32_t>(sizeof(UrgalCoreApiV1)),
    URGAL_ENGINE_MOCK,
    URGAL_RENDER_MODE_BIT(URGAL_RENDER_MODE_CPU_FRAMEBUFFER),
    "urgal_mock_core_missing_cb",
    "0.1.0",
    mock_create,
    mock_destroy,
    nullptr, /* missing required step */
    mock_acquire_framebuffer,
    mock_release_framebuffer,
    nullptr,
    nullptr,
    nullptr,
    mock_audio_pull_f32,
    mock_on_pointer,
    mock_on_key,
    mock_on_resize,
    mock_last_error
};

const UrgalCoreApiV1 kZeroModesApi = {
    URGAL_CORE_ABI_VERSION_1,
    static_cast<uint32_t>(sizeof(UrgalCoreApiV1)),
    URGAL_ENGINE_MOCK,
    0u,
    "urgal_mock_core_zero_modes",
    "0.1.0",
    mock_create,
    mock_destroy,
    mock_step,
    mock_acquire_framebuffer,
    mock_release_framebuffer,
    nullptr,
    nullptr,
    nullptr,
    mock_audio_pull_f32,
    mock_on_pointer,
    mock_on_key,
    mock_on_resize,
    mock_last_error
};

const UrgalCoreApiV1 kUnknownModeApi = {
    URGAL_CORE_ABI_VERSION_1,
    static_cast<uint32_t>(sizeof(UrgalCoreApiV1)),
    URGAL_ENGINE_MOCK,
    URGAL_RENDER_MODE_BIT(URGAL_RENDER_MODE_CPU_FRAMEBUFFER) | (1u << 12),
    "urgal_mock_core_unknown_mode",
    "0.1.0",
    mock_create,
    mock_destroy,
    mock_step,
    mock_acquire_framebuffer,
    mock_release_framebuffer,
    nullptr,
    nullptr,
    nullptr,
    mock_audio_pull_f32,
    mock_on_pointer,
    mock_on_key,
    mock_on_resize,
    mock_last_error
};

const UrgalCoreApiV1 kHybridMissingIrApi = {
    URGAL_CORE_ABI_VERSION_1,
    static_cast<uint32_t>(sizeof(UrgalCoreApiV1)),
    URGAL_ENGINE_MOCK,
    URGAL_RENDER_MODE_BIT(URGAL_RENDER_MODE_HYBRID),
    "urgal_mock_core_hybrid_missing_ir",
    "0.1.0",
    mock_create,
    mock_destroy,
    mock_step,
    mock_acquire_framebuffer,
    mock_release_framebuffer,
    nullptr,
    nullptr,
    nullptr,
    mock_audio_pull_f32,
    mock_on_pointer,
    mock_on_key,
    mock_on_resize,
    mock_last_error
};

} // namespace

extern "C" {

/*
 * Deliberately exported symbol used by test_core_loader to verify RTLD_LOCAL
 * isolation: after UrgalCoreLoader loads this library, dlsym(RTLD_DEFAULT,
 * "urgal_mock_isolated_symbol") MUST return NULL.
 */
URGAL_CORE_API int32_t urgal_mock_isolated_symbol(void) {
    return 4242;
}

URGAL_CORE_API const UrgalCoreApiV1* urgal_core_get_api(uint32_t requested_abi_version) {
    const char* mode = std::getenv("URGAL_MOCK_CORE_MODE");
    if (mode != nullptr) {
        if (std::strcmp(mode, "bad_version") == 0) return &kBadVersionApi;
        if (std::strcmp(mode, "bad_size") == 0) return &kBadSizeApi;
        if (std::strcmp(mode, "null_api") == 0) return nullptr;
        if (std::strcmp(mode, "missing_cb") == 0) return &kMissingCbApi;
        if (std::strcmp(mode, "zero_modes") == 0) return &kZeroModesApi;
        if (std::strcmp(mode, "unknown_mode") == 0) return &kUnknownModeApi;
        if (std::strcmp(mode, "hybrid_missing_ir") == 0) return &kHybridMissingIrApi;
    }
    if (requested_abi_version != URGAL_CORE_ABI_VERSION_1) {
        return nullptr;
    }
    return &kValidApi;
}

} // extern "C"
