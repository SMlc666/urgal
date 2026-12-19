#include "urgal_core_api.h"
#include "urgal_core_loader.hpp"

#include <cerrno>
#include <charconv>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <limits>
#include <map>
#include <set>
#include <string>
#include <string_view>
#include <system_error>
#include <utility>
#include <vector>

#define URGAL_CHECK(expr)                                                      \
    do {                                                                       \
        if (!(expr)) {                                                         \
            std::fprintf(stderr, "[FAIL] %s:%d: check failed: %s\n",           \
                         __FILE__, __LINE__, #expr);                           \
            std::abort();                                                      \
        }                                                                      \
    } while (0)

namespace {

struct MemoryVfsState {
    std::map<std::string, std::vector<uint8_t>> files;
    std::set<std::string> dirs;
    std::map<std::pair<std::string, std::string>, std::vector<uint8_t>> archives;
    size_t open_handles = 0;
    size_t stat_calls = 0;
};

std::string normalize_mem_vfs_path(const char* path_utf8) {
    std::string p = path_utf8 ? std::string(path_utf8) : std::string();
    for (char& ch : p) {
        if (ch == '\\') {
            ch = '/';
        }
    }
    while (!p.empty() && p.front() == '/') {
        p.erase(p.begin());
    }
    while (!p.empty() && p.back() == '/') {
        p.pop_back();
    }
    if (p == ".") {
        p.clear();
    }
    return p;
}

struct MemoryFileHandle {
    std::vector<uint8_t> bytes;
    size_t pos = 0;
};

int32_t mem_vfs_stat(void* ctx, const char* path_utf8, UrgalVfsStat* out_stat) {
    if (!ctx || !path_utf8 || !out_stat) {
        return -EINVAL;
    }
    auto* st = static_cast<MemoryVfsState*>(ctx);
    ++st->stat_calls;
    const std::string norm = normalize_mem_vfs_path(path_utf8);
    if (norm.empty() || st->dirs.find(norm) != st->dirs.end()) {
        out_stat->kind = URGAL_VFS_KIND_DIR;
        out_stat->flags = URGAL_VFS_FLAG_READONLY;
        out_stat->size_bytes = 0u;
        out_stat->mtime_unix_ms = 0;
        return 0;
    }
    auto it = st->files.find(norm);
    if (it == st->files.end()) {
        return -ENOENT;
    }
    out_stat->kind = URGAL_VFS_KIND_FILE;
    out_stat->flags = URGAL_VFS_FLAG_READONLY;
    out_stat->size_bytes = static_cast<uint64_t>(it->second.size());
    out_stat->mtime_unix_ms = 0;
    return 0;
}

int32_t mem_vfs_read_dir(
    void* ctx,
    const char* path_utf8,
    UrgalVfsDirEntryCb cb,
    void* cb_user_data
) {
    if (!ctx || !path_utf8 || !cb) {
        return -EINVAL;
    }
    auto* st = static_cast<MemoryVfsState*>(ctx);
    const std::string norm = normalize_mem_vfs_path(path_utf8);
    if (!norm.empty() && st->dirs.find(norm) == st->dirs.end()) {
        return -ENOENT;
    }
    const std::string prefix = norm.empty() ? std::string() : (norm + "/");
    for (const auto& dir_path : st->dirs) {
        if (dir_path.size() <= prefix.size() || dir_path.compare(0, prefix.size(), prefix) != 0) {
            continue;
        }
        const std::string child = dir_path.substr(prefix.size());
        if (child.empty() || child.find('/') != std::string::npos) {
            continue;
        }
        const uint32_t name_len = static_cast<uint32_t>(child.size());
        if (cb(cb_user_data, child.c_str(), name_len, URGAL_VFS_KIND_DIR) != 0) {
            return 0;
        }
    }
    for (const auto& kv : st->files) {
        if (kv.first.size() <= prefix.size() || kv.first.compare(0, prefix.size(), prefix) != 0) {
            continue;
        }
        const std::string child = kv.first.substr(prefix.size());
        if (child.empty() || child.find('/') != std::string::npos) {
            continue;
        }
        const uint32_t name_len = static_cast<uint32_t>(child.size());
        if (cb(cb_user_data, child.c_str(), name_len, URGAL_VFS_KIND_FILE) != 0) {
            return 0;
        }
    }
    return 0;
}

int32_t mem_vfs_open_read(void* ctx, const char* path_utf8, UrgalVfsFileHandle* out_handle) {
    if (!ctx || !path_utf8 || !out_handle) {
        return -EINVAL;
    }
    auto* st = static_cast<MemoryVfsState*>(ctx);
    auto it = st->files.find(path_utf8);
    if (it == st->files.end()) {
        return -ENOENT;
    }
    auto* fh = new MemoryFileHandle{it->second, 0u};
    ++st->open_handles;
    out_handle->opaque = fh;
    return 0;
}

int64_t mem_vfs_file_read(void* ctx, UrgalVfsFileHandle handle, uint8_t* dst, size_t len) {
    (void)ctx;
    if (!handle.opaque || (!dst && len > 0u)) {
        return -EBADF;
    }
    auto* fh = static_cast<MemoryFileHandle*>(handle.opaque);
    const size_t remain = (fh->pos < fh->bytes.size()) ? (fh->bytes.size() - fh->pos) : 0u;
    const size_t to_copy = (remain < len) ? remain : len;
    if (to_copy > 0u) {
        std::memcpy(dst, fh->bytes.data() + fh->pos, to_copy);
        fh->pos += to_copy;
    }
    return static_cast<int64_t>(to_copy);
}

int64_t mem_vfs_file_seek(void* ctx, UrgalVfsFileHandle handle, int64_t offset, uint32_t origin) {
    (void)ctx;
    if (!handle.opaque) {
        return -EBADF;
    }
    auto* fh = static_cast<MemoryFileHandle*>(handle.opaque);
    int64_t base = 0;
    if (origin == URGAL_VFS_SEEK_SET) {
        base = 0;
    } else if (origin == URGAL_VFS_SEEK_CUR) {
        base = static_cast<int64_t>(fh->pos);
    } else if (origin == URGAL_VFS_SEEK_END) {
        base = static_cast<int64_t>(fh->bytes.size());
    } else {
        return -EINVAL;
    }
    const int64_t target = base + offset;
    if (target < 0) {
        return -EINVAL;
    }
    const size_t clamped = static_cast<size_t>(target) > fh->bytes.size()
        ? fh->bytes.size()
        : static_cast<size_t>(target);
    fh->pos = clamped;
    return static_cast<int64_t>(fh->pos);
}

void mem_vfs_file_close(void* ctx, UrgalVfsFileHandle handle) {
    auto* st = static_cast<MemoryVfsState*>(ctx);
    if (handle.opaque) {
        delete static_cast<MemoryFileHandle*>(handle.opaque);
        if (st && st->open_handles > 0u) {
            --st->open_handles;
        }
    }
}

int32_t mem_vfs_read_all(
    void* ctx,
    const char* path_utf8,
    UrgalVfsAllocCb alloc_cb,
    void* cb_user_data
) {
    if (!ctx || !path_utf8 || !alloc_cb) {
        return -EINVAL;
    }
    auto* st = static_cast<MemoryVfsState*>(ctx);
    auto it = st->files.find(path_utf8);
    if (it == st->files.end()) {
        return -ENOENT;
    }
    uint8_t* dst = nullptr;
    const int32_t rc = alloc_cb(cb_user_data, it->second.size(), &dst);
    if (rc != 0) {
        return rc;
    }
    if (!it->second.empty() && dst != nullptr) {
        std::memcpy(dst, it->second.data(), it->second.size());
    }
    return 0;
}

int32_t mem_vfs_read_archive_entry(
    void* ctx,
    const char* archive_id_utf8,
    const char* inner_path_utf8,
    UrgalVfsAllocCb alloc_cb,
    void* cb_user_data
) {
    if (!ctx || !archive_id_utf8 || !inner_path_utf8 || !alloc_cb) {
        return -EINVAL;
    }
    auto* st = static_cast<MemoryVfsState*>(ctx);
    auto it = st->archives.find({archive_id_utf8, inner_path_utf8});
    if (it == st->archives.end()) {
        return -ENOENT;
    }
    uint8_t* dst = nullptr;
    const int32_t rc = alloc_cb(cb_user_data, it->second.size(), &dst);
    if (rc != 0) {
        return rc;
    }
    if (!it->second.empty() && dst != nullptr) {
        std::memcpy(dst, it->second.data(), it->second.size());
    }
    return 0;
}

UrgalVfsV1 make_memory_vfs(MemoryVfsState* state) {
    UrgalVfsV1 vfs{};
    vfs.abi_version = URGAL_VFS_ABI_VERSION_1;
    vfs.struct_size = static_cast<uint32_t>(sizeof(UrgalVfsV1));
    vfs.ctx = state;
    vfs.stat = mem_vfs_stat;
    vfs.read_dir = mem_vfs_read_dir;
    vfs.open_read = mem_vfs_open_read;
    vfs.file_read = mem_vfs_file_read;
    vfs.file_seek = mem_vfs_file_seek;
    vfs.file_close = mem_vfs_file_close;
    vfs.read_all = mem_vfs_read_all;
    vfs.read_archive_entry = mem_vfs_read_archive_entry;
    return vfs;
}

struct HostState {
    std::vector<std::string> logs;
    std::string window_title;
    bool quit_requested = false;
    int32_t quit_code = -1;
};

void host_log_cb(void* user_data, uint32_t level, const char* msg_utf8, size_t msg_len) {
    (void)level;
    auto* st = static_cast<HostState*>(user_data);
    if (st && msg_utf8) {
        st->logs.emplace_back(msg_utf8, msg_len);
    }
}

void host_title_cb(void* user_data, const char* title_utf8, size_t title_len) {
    auto* st = static_cast<HostState*>(user_data);
    if (st && title_utf8) {
        st->window_title.assign(title_utf8, title_len);
    }
}

void host_quit_cb(void* user_data, int32_t exit_code) {
    auto* st = static_cast<HostState*>(user_data);
    if (st) {
        st->quit_requested = true;
        st->quit_code = exit_code;
    }
}

void write_bytes_file(const std::filesystem::path& p, const void* data, size_t byte_len) {
    if (p.has_parent_path()) {
        const std::filesystem::path dir = p.parent_path();
        std::error_code ec;
        std::filesystem::create_directories(dir, ec);
        URGAL_CHECK(!ec && std::filesystem::is_directory(dir, ec));
    }
    std::ofstream ofs(p, std::ios::binary | std::ios::trunc);
    URGAL_CHECK(ofs.is_open());
    if (byte_len > 0u) {
        ofs.write(static_cast<const char*>(data), static_cast<std::streamsize>(byte_len));
    }
    ofs.flush();
    ofs.close();
    URGAL_CHECK(!ofs.fail());
}

void write_text_file(const std::string& path, const std::string& content) {
    write_bytes_file(std::filesystem::path(path), content.data(), content.size());
}

std::string run_deterministic_session(
    const UrgalCoreApiV1* api,
    const UrgalVfsV1* vfs,
    const std::string& game_dir,
    HostState* host_state
) {
    UrgalHostCallbacksV1 host_cb{};
    host_cb.struct_size = static_cast<uint32_t>(sizeof(UrgalHostCallbacksV1));
    host_cb.user_data = host_state;
    host_cb.log = host_log_cb;
    host_cb.set_window_title = host_title_cb;
    host_cb.request_quit = host_quit_cb;

    // Verify fail-closed rejection when game_root_utf8 is null.
    UrgalCreateDescV1 bad_desc{};
    bad_desc.struct_size = static_cast<uint32_t>(sizeof(UrgalCreateDescV1));
    bad_desc.engine_kind = URGAL_ENGINE_SIGLUS;
    bad_desc.nls = URGAL_NLS_SHIFT_JIS;
    bad_desc.render_mode = URGAL_RENDER_MODE_HYBRID;
    bad_desc.viewport_width = 320u;
    bad_desc.viewport_height = 240u;
    bad_desc.audio_sample_rate = 48000u;
    bad_desc.audio_channels = 2u;
    bad_desc.game_root_utf8 = nullptr;
    bad_desc.vfs = vfs;
    bad_desc.host_callbacks = &host_cb;
    UrgalCoreInstance* bad_inst = nullptr;
    URGAL_CHECK(api->create(&bad_desc, &bad_inst) == URGAL_CORE_ERR_INVALID_ARG);
    URGAL_CHECK(bad_inst == nullptr);

    UrgalCreateDescV1 desc{};
    desc.struct_size = static_cast<uint32_t>(sizeof(UrgalCreateDescV1));
    desc.engine_kind = URGAL_ENGINE_SIGLUS;
    desc.nls = URGAL_NLS_SHIFT_JIS;
    desc.render_mode = URGAL_RENDER_MODE_HYBRID;
    desc.viewport_width = 320u;
    desc.viewport_height = 240u;
    desc.audio_sample_rate = 48000u;
    desc.audio_channels = 2u;
    desc.game_root_utf8 = game_dir.c_str();
    desc.vfs = vfs;
    desc.host_callbacks = &host_cb;

    UrgalCoreInstance* inst = nullptr;
    URGAL_CHECK(api->create(&desc, &inst) == URGAL_CORE_OK);
    URGAL_CHECK(inst != nullptr);
    URGAL_CHECK(!host_state->window_title.empty());

    // Send logical-coordinate pointer & key events before stepping virtual-clock.
    URGAL_CHECK(api->on_pointer(
        inst,
        URGAL_POINTER_MOVE,
        120.0f,
        80.0f,
        URGAL_MOUSE_BUTTON_LEFT,
        0.0f,
        0.0f,
        URGAL_INPUT_MOD_SHIFT
    ) == URGAL_CORE_OK);
    URGAL_CHECK(api->on_key(inst, URGAL_KEY_DOWN, 65u, 30u, 65u, 0u) == URGAL_CORE_OK);

    // Step deterministic virtual clock (3 frames @ 16000 us = 16 ms).
    for (uint64_t expected_frame = 1u; expected_frame <= 3u; ++expected_frame) {
        UrgalStepResultV1 step_res{};
        step_res.struct_size = static_cast<uint32_t>(sizeof(UrgalStepResultV1));
        URGAL_CHECK(api->step(inst, 16000u, &step_res) == URGAL_CORE_OK);
        URGAL_CHECK(step_res.frame_index == expected_frame);
        URGAL_CHECK((step_res.flags & URGAL_STEP_FLAG_FRAME_DIRTY) != 0u);
        URGAL_CHECK((step_res.flags & URGAL_STEP_FLAG_IR_DIRTY) != 0u);
    }

    // Pull interleaved stereo f32 PCM audio and verify finite bounds.
    constexpr uint32_t kFrames = 256u;
    constexpr uint32_t kChannels = 2u;
    std::vector<float> pcm(static_cast<size_t>(kFrames) * kChannels, 0.0f);
    const int32_t written = api->audio_pull_f32(inst, pcm.data(), kFrames, kChannels);
    URGAL_CHECK(written == static_cast<int32_t>(kFrames));
    double energy = 0.0;
    float peak = 0.0f;
    for (float s : pcm) {
        URGAL_CHECK(std::isfinite(s));
        URGAL_CHECK(s >= -1.0f && s <= 1.0f);
        energy += static_cast<double>(s) * static_cast<double>(s);
        if (std::fabs(s) > peak) {
            peak = std::fabs(s);
        }
    }
    const double rms = std::sqrt(energy / static_cast<double>(pcm.size()));
    URGAL_CHECK(peak > 0.05f);
    URGAL_CHECK(rms > 0.01);
    // Trigger pointer down (SE + Voice WAV mix) and pull another block cleanly.
    URGAL_CHECK(api->on_pointer(
        inst,
        URGAL_POINTER_DOWN,
        120.0f,
        80.0f,
        URGAL_MOUSE_BUTTON_LEFT,
        0.0f,
        0.0f,
        0u
    ) == URGAL_CORE_OK);
    const int32_t written2 = api->audio_pull_f32(inst, pcm.data(), kFrames, kChannels);
    URGAL_CHECK(written2 == static_cast<int32_t>(kFrames));
    float peak2 = 0.0f;
    for (float s : pcm) {
        URGAL_CHECK(std::isfinite(s));
        URGAL_CHECK(s >= -1.0f && s <= 1.0f);
        if (std::fabs(s) > peak2) {
            peak2 = std::fabs(s);
        }
    }
    URGAL_CHECK(peak2 > 0.05f);

    // Reject frame_count > INT32_MAX safely.
    const uint32_t bad_count =
        static_cast<uint32_t>(std::numeric_limits<int32_t>::max()) + 1u;
    URGAL_CHECK(api->audio_pull_f32(inst, pcm.data(), bad_count, kChannels)
                == URGAL_CORE_ERR_INVALID_ARG);

    // Acquire RGBA8 framebuffer and verify dimensions & pixel buffer.
    UrgalFramebufferViewV1 fb{};
    fb.struct_size = static_cast<uint32_t>(sizeof(UrgalFramebufferViewV1));
    URGAL_CHECK(api->acquire_framebuffer(inst, &fb) == URGAL_CORE_OK);
    URGAL_CHECK(fb.width > 0u && fb.height > 0u);
    URGAL_CHECK(fb.stride_bytes == fb.width * 4u);
    URGAL_CHECK(fb.pixel_format == URGAL_PIXEL_FORMAT_RGBA8888);
    URGAL_CHECK(fb.pixels != nullptr);
    URGAL_CHECK(fb.byte_len == static_cast<size_t>(fb.width) * fb.height * 4u);
    URGAL_CHECK(fb.generation > 0u);
    api->release_framebuffer(inst, &fb);

    // Acquire Render IR JSON and verify Stage-1 Schema v1 fields.
    UrgalRenderIrViewV1 ir{};
    ir.struct_size = static_cast<uint32_t>(sizeof(UrgalRenderIrViewV1));
    URGAL_CHECK(api->acquire_render_ir(inst, &ir) == URGAL_CORE_OK);
    URGAL_CHECK(ir.ir_version == 1u);
    URGAL_CHECK(ir.command_bytes != nullptr);
    URGAL_CHECK(ir.command_byte_len > 0u);
    std::string ir_json(
        reinterpret_cast<const char*>(ir.command_bytes),
        ir.command_byte_len
    );
    URGAL_CHECK(ir_json.find("\"schema_version\":1") != std::string::npos);
    URGAL_CHECK(ir_json.find("\"logical_size\":[") != std::string::npos);
    URGAL_CHECK(ir_json.find("\"passes\":[") != std::string::npos);

    if (ir.texture_count > 0u && ir.textures != nullptr) {
        UrgalTextureViewV1 tex{};
        tex.struct_size = static_cast<uint32_t>(sizeof(UrgalTextureViewV1));
        const uint32_t first_tex_id = ir.textures[0].texture_id;
        URGAL_CHECK(api->acquire_texture(inst, first_tex_id, &tex) == URGAL_CORE_OK);
        URGAL_CHECK(tex.texture_id == first_tex_id);
        URGAL_CHECK(tex.pixels != nullptr && tex.byte_len > 0u);
    }
    api->release_render_ir(inst, &ir);

    api->destroy(inst);
    return ir_json;
}

void dump_deterministic_sequence(
    const UrgalCoreApiV1* api,
    const UrgalVfsV1* vfs,
    const std::string& game_dir,
    const std::filesystem::path& out_dir,
    uint32_t frame_count
) {
    URGAL_CHECK(frame_count >= 1u && frame_count <= 1024u);
    std::error_code ec;
    std::filesystem::create_directories(out_dir, ec);
    URGAL_CHECK(!ec && std::filesystem::is_directory(out_dir, ec));

    HostState host_state{};
    UrgalHostCallbacksV1 host_cb{};
    host_cb.struct_size = static_cast<uint32_t>(sizeof(UrgalHostCallbacksV1));
    host_cb.user_data = &host_state;
    host_cb.log = host_log_cb;
    host_cb.set_window_title = host_title_cb;
    host_cb.request_quit = host_quit_cb;

    UrgalCreateDescV1 desc{};
    desc.struct_size = static_cast<uint32_t>(sizeof(UrgalCreateDescV1));
    desc.engine_kind = URGAL_ENGINE_SIGLUS;
    desc.nls = URGAL_NLS_SHIFT_JIS;
    desc.render_mode = URGAL_RENDER_MODE_HYBRID;
    desc.viewport_width = 320u;
    desc.viewport_height = 240u;
    desc.audio_sample_rate = 48000u;
    desc.audio_channels = 2u;
    desc.game_root_utf8 = game_dir.c_str();
    desc.vfs = vfs;
    desc.host_callbacks = &host_cb;

    UrgalCoreInstance* inst = nullptr;
    URGAL_CHECK(api->create(&desc, &inst) == URGAL_CORE_OK);
    URGAL_CHECK(inst != nullptr);

    std::vector<uint64_t> frame_indices;
    frame_indices.reserve(frame_count);
    uint32_t actual_width = 0u;
    uint32_t actual_height = 0u;

    for (uint32_t i = 0u; i < frame_count; ++i) {
        const float px_x = 120.0f + static_cast<float>(i) * 4.0f;
        const float px_y = 80.0f + static_cast<float>(i) * 2.0f;
        const uint32_t keycode = 65u + (i % 26u);

        URGAL_CHECK(api->on_pointer(
            inst,
            URGAL_POINTER_MOVE,
            px_x,
            px_y,
            URGAL_MOUSE_BUTTON_LEFT,
            0.0f,
            0.0f,
            URGAL_INPUT_MOD_SHIFT
        ) == URGAL_CORE_OK);
        URGAL_CHECK(api->on_key(inst, URGAL_KEY_DOWN, keycode, 30u, keycode, 0u) == URGAL_CORE_OK);

        UrgalStepResultV1 step_res{};
        step_res.struct_size = static_cast<uint32_t>(sizeof(UrgalStepResultV1));
        URGAL_CHECK(api->step(inst, 16000u, &step_res) == URGAL_CORE_OK);
        URGAL_CHECK(step_res.frame_index == static_cast<uint64_t>(i) + 1u);
        URGAL_CHECK((step_res.flags & URGAL_STEP_FLAG_FRAME_DIRTY) != 0u);
        URGAL_CHECK((step_res.flags & URGAL_STEP_FLAG_IR_DIRTY) != 0u);
        frame_indices.push_back(step_res.frame_index);

        UrgalRenderIrViewV1 ir{};
        ir.struct_size = static_cast<uint32_t>(sizeof(UrgalRenderIrViewV1));
        URGAL_CHECK(api->acquire_render_ir(inst, &ir) == URGAL_CORE_OK);
        URGAL_CHECK(ir.ir_version == 1u);
        URGAL_CHECK(ir.command_bytes != nullptr && ir.command_byte_len > 0u);
        const std::filesystem::path ir_path =
            out_dir / ("frame_" + std::to_string(i) + "_ir.json");
        write_bytes_file(ir_path, ir.command_bytes, ir.command_byte_len);
        api->release_render_ir(inst, &ir);

        UrgalFramebufferViewV1 fb{};
        fb.struct_size = static_cast<uint32_t>(sizeof(UrgalFramebufferViewV1));
        URGAL_CHECK(api->acquire_framebuffer(inst, &fb) == URGAL_CORE_OK);
        URGAL_CHECK(fb.width > 0u && fb.height > 0u);
        if (i == 0u) {
            actual_width = fb.width;
            actual_height = fb.height;
        } else {
            URGAL_CHECK(fb.width == actual_width);
            URGAL_CHECK(fb.height == actual_height);
        }
        URGAL_CHECK(fb.pixel_format == URGAL_PIXEL_FORMAT_RGBA8888);
        URGAL_CHECK(fb.pixels != nullptr);
        URGAL_CHECK(fb.byte_len == static_cast<size_t>(fb.width) * fb.height * 4u);
        const std::filesystem::path fb_path =
            out_dir / ("frame_" + std::to_string(i) + "_fb.rgba");
        write_bytes_file(fb_path, fb.pixels, fb.byte_len);
        api->release_framebuffer(inst, &fb);
    }

    std::string manifest = "{\n";
    manifest += "  \"width\": " + std::to_string(actual_width) + ",\n";
    manifest += "  \"height\": " + std::to_string(actual_height) + ",\n";
    manifest += "  \"frame_count\": " + std::to_string(frame_count) + ",\n";
    manifest += "  \"frame_indices\": [";
    for (size_t idx = 0u; idx < frame_indices.size(); ++idx) {
        if (idx > 0u) {
            manifest += ", ";
        }
        manifest += std::to_string(frame_indices[idx]);
    }
    manifest += "]\n}\n";
    write_bytes_file(out_dir / "manifest.json", manifest.data(), manifest.size());

    api->destroy(inst);
}

} // namespace

int main(int argc, char** argv) {
    std::string so_path;
    std::string game_dir;
    std::string dump_ir_path;
    std::string dump_ir_cand_path;
    std::string dump_sequence_dir;
    uint32_t sequence_frames = 6u;

    for (int i = 1; i < argc; ++i) {
        const std::string_view arg(argv[i]);
        if (arg == "--game-dir") {
            if (i + 1 >= argc) {
                std::fprintf(stderr, "[FAIL] missing value for --game-dir\n");
                return 2;
            }
            game_dir = argv[++i];
        } else if (arg == "--dump-ir") {
            if (i + 1 >= argc) {
                std::fprintf(stderr, "[FAIL] missing value for --dump-ir\n");
                return 2;
            }
            dump_ir_path = argv[++i];
        } else if (arg == "--dump-ir-cand") {
            if (i + 1 >= argc) {
                std::fprintf(stderr, "[FAIL] missing value for --dump-ir-cand\n");
                return 2;
            }
            dump_ir_cand_path = argv[++i];
        } else if (arg == "--dump-sequence") {
            if (i + 1 >= argc) {
                std::fprintf(stderr, "[FAIL] missing value for --dump-sequence\n");
                return 2;
            }
            dump_sequence_dir = argv[++i];
        } else if (arg == "--frames") {
            if (i + 1 >= argc) {
                std::fprintf(stderr, "[FAIL] missing value for --frames\n");
                return 2;
            }
            const std::string_view raw_val(argv[++i]);
            if (raw_val.empty()) {
                std::fprintf(stderr, "[FAIL] invalid --frames value: empty\n");
                return 2;
            }
            for (const char ch : raw_val) {
                if (ch < '0' || ch > '9') {
                    std::fprintf(
                        stderr,
                        "[FAIL] invalid --frames value (digits only): %.*s\n",
                        static_cast<int>(raw_val.size()),
                        raw_val.data()
                    );
                    return 2;
                }
            }
            uint32_t parsed = 0u;
            const auto [ptr, ec] = std::from_chars(
                raw_val.data(),
                raw_val.data() + raw_val.size(),
                parsed,
                10
            );
            if (ec != std::errc{} || ptr != raw_val.data() + raw_val.size()
                || parsed < 1u || parsed > 1024u) {
                std::fprintf(
                    stderr,
                    "[FAIL] invalid --frames value (expected 1..1024): %.*s\n",
                    static_cast<int>(raw_val.size()),
                    raw_val.data()
                );
                return 2;
            }
            sequence_frames = parsed;
        } else if (!arg.empty() && arg.front() == '-') {
            std::fprintf(
                stderr,
                "[FAIL] unknown option: %.*s\n",
                static_cast<int>(arg.size()),
                arg.data()
            );
            return 2;
        } else if (so_path.empty()) {
            so_path = std::string(arg);
        } else if (dump_ir_path.empty()) {
            dump_ir_path = std::string(arg);
        } else {
            std::fprintf(
                stderr,
                "[FAIL] unexpected positional argument: %.*s\n",
                static_cast<int>(arg.size()),
                arg.data()
            );
            return 2;
        }
    }

    if (game_dir.empty()) {
        std::fprintf(stderr, "[FAIL] missing required --game-dir <dir>\n");
        return 2;
    }
    if (!std::filesystem::is_directory(game_dir)) {
        std::fprintf(stderr, "[FAIL] --game-dir is not a directory: %s\n", game_dir.c_str());
        return 2;
    }

    if (so_path.empty()) {
        const std::string lib_name =
            urgal::UrgalCoreLoader::platform_library_filename("urgal_siglus_core");
        so_path = (std::filesystem::path("native") / "cores" / "siglus" / "target" / "release"
                   / lib_name)
                      .string();
    }

    URGAL_CHECK(std::filesystem::is_regular_file(so_path));

    auto& loader = urgal::UrgalCoreLoader::instance();
    const auto load_res = loader.load(so_path);
    if (!load_res.ok()) {
        std::fprintf(stderr, "[FAIL] UrgalCoreLoader::load(%s) failed: %s\n",
                     so_path.c_str(), load_res.error.c_str());
        return 1;
    }

    const UrgalCoreApiV1* api = load_res.api;
    URGAL_CHECK(urgal_core_validate_api_v1(api) == 1);
    URGAL_CHECK(api->engine_kind == URGAL_ENGINE_SIGLUS);
    URGAL_CHECK(std::string_view(api->core_name_utf8) == "urgal_siglus_core");
    URGAL_CHECK(api->supported_render_modes == URGAL_RENDER_MODE_KNOWN_MASK);

    MemoryVfsState vfs_state{};
    // Mirror the entire fixture directory into the in-memory VFS so `game_fs`
    // (engine detection, VM scenario/asset reads, and Kira pull-audio) runs
    // cleanly through `UrgalVfsV1` -> `UrgalGameFsAdapter` for Siglus/RealLive/AVG32/UK2.
    for (const auto& entry : std::filesystem::recursive_directory_iterator(game_dir)) {
        const std::string rel =
            std::filesystem::relative(entry.path(), game_dir).generic_string();
        if (entry.is_directory()) {
            if (!rel.empty() && rel != ".") {
                vfs_state.dirs.insert(rel);
            }
            continue;
        }
        if (!entry.is_regular_file()) {
            continue;
        }
        std::filesystem::path parent = std::filesystem::path(rel).parent_path();
        while (!parent.empty() && parent != ".") {
            vfs_state.dirs.insert(parent.generic_string());
            parent = parent.parent_path();
        }
        std::ifstream in(entry.path(), std::ios::binary);
        URGAL_CHECK(static_cast<bool>(in));
        std::vector<uint8_t> bytes(
            (std::istreambuf_iterator<char>(in)),
            std::istreambuf_iterator<char>()
        );
        vfs_state.files[rel] = std::move(bytes);
    }
    vfs_state.archives[{"Scene.pck", "boot.ss"}] = {'O', 'K'};
    const UrgalVfsV1 vfs = make_memory_vfs(&vfs_state);
    URGAL_CHECK(urgal_vfs_validate_v1(&vfs) == 1);

    HostState host_a{};
    const std::string ir_a = run_deterministic_session(api, &vfs, game_dir, &host_a);
    URGAL_CHECK(vfs_state.open_handles == 0u);
    URGAL_CHECK(!host_a.logs.empty());

    // Run a second independent session to verify deterministic lockstep parity.
    HostState host_b{};
    const std::string ir_b = run_deterministic_session(api, &vfs, game_dir, &host_b);
    URGAL_CHECK(ir_a == ir_b);

    if (!dump_ir_path.empty()) {
        write_text_file(dump_ir_path, ir_a);
    }
    if (!dump_ir_cand_path.empty()) {
        write_text_file(dump_ir_cand_path, ir_b);
    }
    if (!dump_sequence_dir.empty()) {
        dump_deterministic_sequence(
            api,
            &vfs,
            game_dir,
            std::filesystem::path(dump_sequence_dir),
            sequence_frames
        );
    }

    std::printf("[PASS] test_siglus_rust_core_bridge: loaded %s (game_dir=%s), IR=%zu bytes\n",
                so_path.c_str(), game_dir.c_str(), ir_a.size());
    return 0;
}
