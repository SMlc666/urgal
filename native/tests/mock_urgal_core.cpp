#include "urgal_core_api.h"

#include <algorithm>
#include <array>
#include <atomic>
#include <cerrno>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <cstdio>
#include <cstring>
#include <limits>
#include <string>
#include <string_view>
#include <thread>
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

    uint32_t render_mode = URGAL_RENDER_MODE_CPU_FRAMEBUFFER;
    std::vector<uint8_t> framebuffer;
    std::string ir_json;
    UrgalTextureViewV1 ir_tex_view{};
    std::vector<uint8_t> provider_ir_rows;
    std::vector<uint8_t> provider_fb_rows;
    bool provider_ir_lease_active = false;
    bool provider_ir_release_fault = false;
    std::array<UrgalTextureViewV1, 3> provider_ir_views{};
    std::string last_error_msg;
    UrgalHostCallbacksV1 host_cb{};
    bool has_host_cb = false;
    bool vfs_boot_seen = false;
    bool vfs_save_seen = false;
    const UrgalVfsV1* read_provider_vfs = nullptr;
    UrgalVfsFileHandle retained_read_provider_handle{};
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

// Generated read provider witness through the real native host C ABI.
bool verify_read_provider_vfs(UrgalCoreInstance& inst, const UrgalVfsV1& vfs) {
#define CHECK_VFS(expr) do { if (!(expr)) { \
    std::fprintf(stderr, "[FAIL] read provider VFS line %d: %s\n", __LINE__, #expr); return false; \
} } while (false)
    auto ctx = vfs.ctx;
    UrgalVfsStat st{};
    int entry_count = 0;
    auto count = [](void* user, const char* name, uint32_t len, uint32_t kind) -> int32_t {
        ++*static_cast<int*>(user);
        return std::string_view(name, len) == "boot.txt" && kind == URGAL_VFS_KIND_FILE;
    };
    CHECK_VFS(vfs.stat(ctx, "game/boot.txt", &st) == 0 && st.kind == URGAL_VFS_KIND_FILE &&
        st.size_bytes == 4 && st.mtime_unix_ms == 1234 &&
        st.flags == (URGAL_VFS_FLAG_READONLY | URGAL_VFS_FLAG_FROM_OVERLAY_PATCH));
    CHECK_VFS(vfs.stat(ctx, "missing", &st) == -ENOENT);
    CHECK_VFS(vfs.read_dir(ctx, "missing", count, &entry_count) == -ENOENT);
    CHECK_VFS(vfs.read_dir(ctx, "game/boot.txt", count, &entry_count) == -ENOTDIR);
    CHECK_VFS(vfs.read_dir(ctx, "blocked", count, &entry_count) == -EACCES);
    CHECK_VFS(vfs.read_dir(ctx, "broken", count, &entry_count) == -EIO);
    CHECK_VFS(vfs.read_dir(ctx, "oversize", count, &entry_count) == -EOVERFLOW);
    CHECK_VFS(vfs.read_dir(ctx, "empty", count, &entry_count) == 0 && entry_count == 0);
    CHECK_VFS(vfs.read_dir(ctx, "game", count, &entry_count) == 0 && entry_count == 1);
    std::vector<std::string> names;
    auto list = [](void* user, const char* name, uint32_t len, uint32_t kind) -> int32_t {
        if (kind == URGAL_VFS_KIND_FILE)
            static_cast<std::vector<std::string>*>(user)->emplace_back(name, len);
        return 0;
    };
    // Exact UTF-8 name carried unchanged without delimiter/URI decoding.
    CHECK_VFS(vfs.read_dir(ctx, "game", list, &names) == 0 && names.size() == 2 &&
        names[0] == "boot.txt" && names[1] == "\xe8\xad\x9c\xe9\x9d\xa2 +%.txt");

    UrgalVfsFileHandle a{}, b{};
    CHECK_VFS(vfs.open_read(ctx, "missing", &a) == -ENOENT && !a.opaque);
    CHECK_VFS(vfs.open_read(ctx, "blocked", &a) == -EACCES && !a.opaque);
    CHECK_VFS(vfs.open_read(ctx, "game", &a) == -EISDIR && !a.opaque);
    CHECK_VFS(vfs.open_read(ctx, "game/boot.txt", &a) == 0 && a.opaque);
    CHECK_VFS(vfs.open_read(ctx, "game/boot.txt", &b) == 0 && b.opaque && a.opaque != b.opaque);
    int foreign_stat = 0;
    int64_t foreign_read = 0, foreign_seek = 0;
    std::thread worker([&] {
        uint8_t by = 0;
        UrgalVfsStat ignored{};
        foreign_stat = vfs.stat(ctx, "game/boot.txt", &ignored);
        foreign_read = vfs.file_read(ctx, a, &by, 1);
        foreign_seek = vfs.file_seek(ctx, a, 2, URGAL_VFS_SEEK_SET);
        vfs.file_close(ctx, a);
    });
    worker.join();
    CHECK_VFS(foreign_stat == -EPERM && foreign_read == -EPERM && foreign_seek == -EPERM);
    uint8_t bytes[4]{};
    CHECK_VFS(vfs.file_read(ctx, a, bytes, 1) == 1 && bytes[0] == 'P');
    CHECK_VFS(vfs.file_seek(ctx, b, -2, URGAL_VFS_SEEK_END) == 2);
    CHECK_VFS(vfs.file_read(ctx, b, bytes, sizeof(bytes)) == 2 && std::memcmp(bytes, "CK", 2) == 0);
    CHECK_VFS(vfs.file_read(ctx, b, bytes, sizeof(bytes)) == 0);
    CHECK_VFS(vfs.file_read(ctx, a, bytes, sizeof(bytes)) == 3 && std::memcmp(bytes, "ACK", 3) == 0);
    vfs.file_close(ctx, b);
    CHECK_VFS(vfs.file_read(ctx, b, bytes, 1) == -EBADF);
    vfs.file_close(ctx, b); // Duplicate close is inert.
    CHECK_VFS(vfs.read_all(ctx, "game/boot.txt", [](void*, size_t, uint8_t**) -> int32_t { return -ENOMEM; },
                          nullptr) == -ENOMEM);
    const auto alloc = [](void* destination, size_t len, uint8_t** out) -> int32_t {
        if (len != 4) return -EINVAL;
        *out = static_cast<uint8_t*>(destination);
        return 0;
    };
    CHECK_VFS(vfs.read_all(ctx, "game/boot.txt", alloc, bytes) == 0 && std::memcmp(bytes, "PACK", 4) == 0);

    // Deliberately keep one open lease until teardown, including failed create.
    inst.read_provider_vfs = &vfs;
    inst.retained_read_provider_handle = a;
    return true;
#undef CHECK_VFS
}

int32_t mock_create(const UrgalCreateDescV1* desc, UrgalCoreInstance** out_instance) {
    if (!desc || !out_instance) return URGAL_CORE_ERR_INVALID_ARG;
    if (desc->struct_size < sizeof(UrgalCreateDescV1)) return URGAL_CORE_ERR_ABI_MISMATCH;
    if (desc->viewport_width == 0 || desc->viewport_height == 0) return URGAL_CORE_ERR_INVALID_ARG;
    if (desc->viewport_width > 4096 || desc->viewport_height > 4096) return URGAL_CORE_ERR_INVALID_ARG;

    auto* inst = new UrgalCoreInstance();
    inst->width = desc->viewport_width;
    inst->height = desc->viewport_height;
    inst->render_mode = desc->render_mode;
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
        if (desc->game_root_utf8 && std::string_view(desc->game_root_utf8) == "/urgal_vfs" &&
            !verify_read_provider_vfs(*inst, *vfs)) {
            delete inst;
            return URGAL_CORE_ERR_INVALID_ARG;
        }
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
    if (inst->read_provider_vfs && inst->width == 37) {
        emit_log(inst, URGAL_LOG_ERROR, "mock_urgal_core: generated create failure");
        return URGAL_CORE_ERR_INVALID_ARG;
    }
    return URGAL_CORE_OK;
}

void mock_destroy(UrgalCoreInstance* instance) {
    if (!instance) return;
    if (const auto* vfs = instance->read_provider_vfs) {
        uint8_t byte = 0;
        // Provider and descriptor still live during core destruction. The
        // native owner then reclaims the unclosed descriptor.
        if (vfs->file_seek(vfs->ctx, instance->retained_read_provider_handle, 0, URGAL_VFS_SEEK_SET) != 0 ||
            vfs->file_read(vfs->ctx, instance->retained_read_provider_handle, &byte, 1) != 1 ||
            byte != 'P') {
            std::fprintf(stderr, "[FAIL] delegated descriptor released before core destruction\n");
            std::abort();
        }
    }
    emit_log(instance, URGAL_LOG_INFO, "mock_urgal_core: instance destroyed");
    g_total_destroys.fetch_add(1u, std::memory_order_relaxed);
    delete instance;
}

int32_t mock_step(UrgalCoreInstance* instance, uint64_t dt_us, UrgalStepResultV1* out_result) {
    if (!instance || !out_result) return URGAL_CORE_ERR_INVALID_ARG;
    if (out_result->struct_size < sizeof(UrgalStepResultV1)) return URGAL_CORE_ERR_ABI_MISMATCH;
    (void)dt_us;

    if (const auto* vfs = instance->read_provider_vfs) {
        UrgalVfsStat check{};
        if (vfs->stat(vfs->ctx, "during_step", &check) != 0) return URGAL_CORE_ERR_INVALID_ARG;
    }
    ++instance->frame_index;
    if (instance->read_provider_vfs && instance->frame_index == 4u && instance->framebuffer.size() >= 4u) {
        // Same content except the final pixel: prefix sampling cannot prove equality.
        instance->framebuffer[instance->framebuffer.size() - 4u] ^= 1u;
        ++instance->fb_generation;
    } else {
        paint_framebuffer(instance);
    }

    out_result->flags = (instance->render_mode == URGAL_RENDER_MODE_RENDER_IR ? URGAL_STEP_FLAG_IR_DIRTY : URGAL_STEP_FLAG_FRAME_DIRTY) | URGAL_STEP_FLAG_AUDIO_ACTIVE;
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

std::string mock_fnv1a_rgba_hex(uint32_t w, uint32_t h, const std::vector<uint8_t>& rgba) {
    uint64_t hash = 0xcbf29ce484222325ULL;
    auto mix = [&hash](uint8_t b) {
        hash ^= static_cast<uint64_t>(b);
        hash *= 0x00000100000001b3ULL;
    };
    for (int i = 0; i < 4; ++i) mix(static_cast<uint8_t>((w >> (i * 8)) & 0xFFu));
    for (int i = 0; i < 4; ++i) mix(static_cast<uint8_t>((h >> (i * 8)) & 0xFFu));
    for (uint8_t b : rgba) mix(b);
    char buf[17];
    std::snprintf(buf, sizeof(buf), "%016llx", static_cast<unsigned long long>(hash));
    return std::string(buf, 16);
}

int32_t mock_acquire_render_ir(UrgalCoreInstance* instance, UrgalRenderIrViewV1* out_view) {
    if (!instance || !out_view) return URGAL_CORE_ERR_INVALID_ARG;
    if (out_view->struct_size < sizeof(UrgalRenderIrViewV1)) return URGAL_CORE_ERR_ABI_MISMATCH;

    const std::string h = mock_fnv1a_rgba_hex(instance->width, instance->height, instance->framebuffer);
    const std::string key = "img_" + h;
    char buf[2048];
    std::snprintf(
        buf, sizeof(buf),
        "{\"logical_size\":[%u,%u],\"passes\":[{\"clear_color\":[0.0,0.0,0.0,1.0],"
        "\"commands\":[{\"blend_state\":{\"alpha_blend\":true,\"alpha_test\":false,"
        "\"blend\":\"Normal\",\"blend_code\":0,\"culling\":false},"
        "\"depth_state\":{\"depth_test\":false,\"depth_write\":false},"
        "\"kind\":\"sprite_2d\",\"pass_name\":\"main\",\"render_target\":\"swapchain\","
        "\"scissor_rect\":null,\"texture_keys\":{\"image_hash\":\"%s\","
        "\"image_height\":%u,\"image_width\":%u,\"mask\":null,\"tex0\":\"%s\"},"
        "\"transform\":{\"explicit_height\":%u,\"explicit_width\":%u,\"fit\":\"FullScreen\","
        "\"rotate\":0.0,\"scale_x\":1.0,\"scale_y\":1.0,\"size_mode\":\"Explicit\","
        "\"src_clip\":null,\"x\":0,\"y\":0,\"z\":0.0},"
        "\"uniforms\":{\"alpha\":255,\"bright\":0,\"color_add_b\":0,\"color_add_g\":0,"
        "\"color_add_r\":0,\"color_b\":0,\"color_g\":0,\"color_r\":0,\"color_rate\":0,"
        "\"dark\":0,\"frame_index\":%llu,\"mask_center_x\":0,\"mask_center_y\":0,"
        "\"mask_mode\":0,\"mask_offset_x\":0,\"mask_offset_y\":0,\"mesh_kind\":\"sprite_quad\","
        "\"mono\":0,\"reverse\":0,\"sorter_layer\":0,\"sorter_order\":0,\"tr\":255,"
        "\"wipe_fx_mode\":0}}],\"name\":\"main\",\"render_target\":\"swapchain\"}],\"schema_version\":1}",
        instance->width, instance->height, h.c_str(), instance->height, instance->width, key.c_str(),
        instance->height, instance->width, static_cast<unsigned long long>(instance->frame_index));
    instance->ir_json = buf;

    instance->ir_tex_view = {};
    instance->ir_tex_view.struct_size = static_cast<uint32_t>(sizeof(UrgalTextureViewV1));
    instance->ir_tex_view.texture_id = 1u;
    instance->ir_tex_view.width = instance->width;
    instance->ir_tex_view.height = instance->height;
    instance->ir_tex_view.stride_bytes = instance->width * 4u;
    instance->ir_tex_view.pixel_format = URGAL_PIXEL_FORMAT_RGBA8888;
    instance->ir_tex_view.generation = instance->fb_generation;
    instance->ir_tex_view.pixels = instance->framebuffer.data();
    instance->ir_tex_view.byte_len = instance->framebuffer.size();

    out_view->ir_version = 1u;
    out_view->command_count = 1u;
    out_view->texture_count = 1u;
    out_view->generation = instance->fb_generation;
    out_view->command_bytes = reinterpret_cast<const uint8_t*>(instance->ir_json.data());
    out_view->command_byte_len = instance->ir_json.size();
    out_view->textures = &instance->ir_tex_view;
    return URGAL_CORE_OK;
}

void mock_release_render_ir(UrgalCoreInstance* instance, const UrgalRenderIrViewV1* view) {
    (void)instance;
    (void)view;
}

int32_t mock_acquire_texture(UrgalCoreInstance* instance, uint32_t texture_id, UrgalTextureViewV1* out_view) {
    if (!instance || !out_view) return URGAL_CORE_ERR_INVALID_ARG;
    if (out_view->struct_size < sizeof(UrgalTextureViewV1)) return URGAL_CORE_ERR_ABI_MISMATCH;
    if (texture_id != 1u || instance->ir_tex_view.pixels == nullptr) return URGAL_CORE_ERR_NOT_FOUND;
    *out_view = instance->ir_tex_view;
    return URGAL_CORE_OK;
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

const UrgalCoreApiV1 kRenderIrApi = {
    URGAL_CORE_ABI_VERSION_1,
    static_cast<uint32_t>(sizeof(UrgalCoreApiV1)),
    URGAL_ENGINE_MOCK,
    URGAL_RENDER_MODE_BIT(URGAL_RENDER_MODE_CPU_FRAMEBUFFER) | URGAL_RENDER_MODE_BIT(URGAL_RENDER_MODE_RENDER_IR),
    "urgal_mock_core_render_ir",
    "0.1.0",
    mock_create,
    mock_destroy,
    mock_step,
    mock_acquire_framebuffer,
    mock_release_framebuffer,
    mock_acquire_render_ir,
    mock_release_render_ir,
    mock_acquire_texture,
    mock_audio_pull_f32,
    mock_on_pointer,
    mock_on_key,
    mock_on_resize,
    mock_last_error
};

// A positive, frame-specific observation lets the provider test distinguish
// host-side refusal from a mock that never had the optional capability.
const auto kProviderObserverApi = [] {
    UrgalCoreInputObservationApiV1 api{};
    api.base = kRenderIrApi;
    api.base.struct_size = sizeof(api);
    api.base.acquire_framebuffer = [](UrgalCoreInstance* instance, UrgalFramebufferViewV1* out) -> int32_t {
        const auto rc = mock_acquire_framebuffer(instance, out);
        if (rc != URGAL_CORE_OK) return rc;
        if (instance->frame_index == 1u || instance->frame_index == 12u || instance->frame_index == 13u) {
            out->stride_bytes = 0u; // Legacy tightly packed framebuffer ABI.
            return rc;
        }
        if (instance->frame_index < 2u) return rc;
        const size_t row = size_t(out->width) * 4u;
        const size_t stride = row + 16u;
        out->pixel_format = instance->frame_index % 2u == 0u ? URGAL_PIXEL_FORMAT_RGBA8888 : URGAL_PIXEL_FORMAT_BGRA8888;
        // A valid view ends at the last actual pixel, not the last padding byte.
        instance->provider_fb_rows.assign(stride * (out->height - 1u) + row, 0xC7u);
        for (uint32_t y = 0; y < out->height; ++y) {
            auto* dst = instance->provider_fb_rows.data() + stride * y;
            const auto* src = instance->framebuffer.data() + row * y;
            std::memcpy(dst, src, row);
            if (out->pixel_format == URGAL_PIXEL_FORMAT_BGRA8888)
                for (size_t x = 0; x < row; x += 4u) std::swap(dst[x], dst[x + 2u]);
        }
        out->stride_bytes = static_cast<uint32_t>(stride);
        out->pixels = instance->provider_fb_rows.data();
        out->byte_len = instance->provider_fb_rows.size();
        if (instance->frame_index == 10u) --out->byte_len;
        if (instance->frame_index == 11u) out->stride_bytes = static_cast<uint32_t>(row - 1u);
        return rc;
    };
    api.base.acquire_render_ir = [](UrgalCoreInstance* instance, UrgalRenderIrViewV1* out) -> int32_t {
        if (instance && (instance->provider_ir_lease_active || instance->provider_ir_release_fault))
            return URGAL_CORE_ERR_INVALID_ARG;
        if (instance && instance->frame_index == 8u) return URGAL_CORE_ERR_NOT_FOUND;
        const auto rc = mock_acquire_render_ir(instance, out);
        if (rc != URGAL_CORE_OK) return rc;
        instance->provider_ir_lease_active = true;
        if (instance->frame_index < 2u) return rc;
        if (instance->frame_index == 16u) {
            // A valid clear-only IR plan owns no native textures.
            instance->ir_json = R"({"logical_size":[64,48],"passes":[{"name":"main","render_target":"swapchain","clear_color":[0,0,0,1],"commands":[]}],"schema_version":1})";
            out->command_bytes = reinterpret_cast<const uint8_t*>(instance->ir_json.data());
            out->command_byte_len = instance->ir_json.size();
            out->command_count = 0;
            out->texture_count = 0;
            out->textures = nullptr;
            return rc;
        }
        // Exercise both padded RGBA rows and normalized BGRA on the same ID.
        // Padding itself must never contribute to the content hash.
        auto& tex = instance->ir_tex_view;
        const size_t row = static_cast<size_t>(tex.width) * 4u;
        const size_t stride = row + 12;
        tex.pixel_format = instance->frame_index % 2u == 0u ? URGAL_PIXEL_FORMAT_RGBA8888 : URGAL_PIXEL_FORMAT_BGRA8888;
        instance->provider_ir_rows.assign(stride * tex.height, 0xA5u);
        for (uint32_t y = 0; y < tex.height; ++y) {
            auto* dst = instance->provider_ir_rows.data() + stride * y;
            const auto* src = instance->framebuffer.data() + row * y;
            std::memcpy(dst, src, row);
            if (tex.pixel_format == URGAL_PIXEL_FORMAT_BGRA8888) {
                for (size_t x = 0; x < row; x += 4u) std::swap(dst[x], dst[x + 2u]);
            }
        }
        tex.stride_bytes = static_cast<uint32_t>(stride);
        tex.pixels = instance->provider_ir_rows.data();
        tex.byte_len = stride * (tex.height - 1u) + row;
        if (instance->frame_index == 10u) --tex.byte_len;
        if (instance->frame_index == 11u) tex.stride_bytes = static_cast<uint32_t>(row - 1u);
        if (instance->frame_index == 12u) tex.stride_bytes = 0u; // IR requires explicit stride.
        if (instance->frame_index >= 5u) {
            static constexpr uint8_t a[] = {1, 2, 3, 255, 10, 20, 30, 64};
            static constexpr uint8_t b[] = {4, 3, 2, 128, 11, 20, 30, 64};
            auto tile = [&](uint32_t id, uint32_t width, const uint8_t* pixels) {
                return UrgalTextureViewV1{sizeof(UrgalTextureViewV1), id, width, 2u / width, width * 4u,
                                          URGAL_PIXEL_FORMAT_RGBA8888, out->generation, pixels, sizeof(a)};
            };
            auto& views = instance->provider_ir_views;
            views[0] = tex;
            if (instance->frame_index == 6u) {
                // Reorder and rename the first ID into an intentional duplicate.
                views[1] = tile(22u, 2u, b);
                views[2] = tile(22u, 2u, a);
            } else {
                // Equal canonical bytes, different geometry changes the key.
                const bool tall = instance->frame_index >= 7u;
                views[1] = tile(tall ? 31u : 21u, tall ? 1u : 2u, a);
                views[2] = tile(22u, 2u, b);
            }
            out->texture_count = static_cast<uint32_t>(views.size());
            out->textures = views.data();
            if (instance->frame_index == 14u) out->texture_count = 513u;
            if (instance->frame_index == 15u) out->textures = nullptr;
            if (instance->frame_index == 17u) views[1].struct_size = 0u;
            if (instance->frame_index == 20u) out->struct_size = 0u;
            if (instance->frame_index == 18u) {
                // This descriptor must be refused before touching its pixels.
                views[1].width = views[1].height = 8192u;
                views[1].stride_bytes = 8192u * 4u;
                views[1].byte_len = size_t(8192u) * 8192u * 4u;
            }
        }
        return rc;
    };
    api.base.release_render_ir = [](UrgalCoreInstance* instance, const UrgalRenderIrViewV1* view) {
        if (!instance) return;
        if (!instance->provider_ir_lease_active || !view)
            instance->provider_ir_release_fault = true;
        instance->provider_ir_lease_active = false;
        mock_release_render_ir(instance, view);
    };
    api.observation_version = URGAL_CORE_INPUT_OBSERVATION_VERSION_1;
    api.observe_input = [](UrgalCoreInstance* instance, UrgalInputObservationV1* out) -> int32_t {
        if (!instance || !out || out->struct_size != sizeof(*out)) return URGAL_CORE_ERR_INVALID_ARG;
        if (!instance->frame_index) return URGAL_CORE_ERR_NOT_FOUND;
        *out = {};
        out->struct_size = sizeof(*out);
        out->frame_index = instance->frame_index;
        return URGAL_CORE_OK; // No admitted action scope in this fixture.
    };
    return api;
}();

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
        if (std::strcmp(mode, "render_ir") == 0) return &kRenderIrApi;
        if (std::strcmp(mode, "provider_observer") == 0) return &kProviderObserverApi.base;
    }
    if (requested_abi_version != URGAL_CORE_ABI_VERSION_1) {
        return nullptr;
    }
    return &kValidApi;
}

} // extern "C"
