#include "urgal_core_api.h"
#include "urgal_core_loader.hpp"

#include <array>
#include <atomic>
#include <barrier>
#include <cerrno>
#include <cmath>
#include <condition_variable>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <limits>
#include <mutex>
#include <string>
#include <string_view>
#include <thread>
#include <vector>

#if !defined(_WIN32)
#  include <dlfcn.h>
#endif

#define URGAL_CHECK(expr)                                                      \
    do {                                                                       \
        if (!(expr)) {                                                         \
            std::fprintf(stderr, "[FAIL] %s:%d: check failed: %s\n",           \
                         __FILE__, __LINE__, #expr);                           \
            std::abort();                                                      \
        }                                                                      \
    } while (0)

namespace {

void set_env_var(const char* name, const char* value) {
#if defined(_WIN32)
    _putenv_s(name, value ? value : "");
#else
    if (value != nullptr) {
        setenv(name, value, 1);
    } else {
        unsetenv(name);
    }
#endif
}

struct HostLogState {
    std::vector<std::string> messages;
    bool quit_called = false;
    int32_t quit_code = -1;
};

void host_log_cb(void* user_data, uint32_t level, const char* msg_utf8, size_t msg_len) {
    (void)level;
    auto* st = static_cast<HostLogState*>(user_data);
    if (st && msg_utf8) {
        st->messages.emplace_back(msg_utf8, msg_len);
    }
}

void host_quit_cb(void* user_data, int32_t exit_code) {
    auto* st = static_cast<HostLogState*>(user_data);
    if (st) {
        st->quit_called = true;
        st->quit_code = exit_code;
    }
}

// Minimal stub VFS to verify UrgalVfsV1 handoff across the dynamic core boundary.
int32_t stub_vfs_stat(void*, const char* path_utf8, UrgalVfsStat* out_stat) {
    if (!path_utf8 || !out_stat) return -EINVAL;
    if (std::strcmp(path_utf8, "game/boot.txt") == 0) {
        out_stat->kind = URGAL_VFS_KIND_FILE;
        out_stat->flags = URGAL_VFS_FLAG_READONLY;
        out_stat->size_bytes = 4u;
        out_stat->mtime_unix_ms = 0;
        return 0;
    }
    return -ENOENT;
}
int32_t stub_vfs_read_dir(void*, const char*, UrgalVfsDirEntryCb, void*) { return 0; }
int32_t stub_vfs_open_read(void*, const char*, UrgalVfsFileHandle*) { return -ENOENT; }
int64_t stub_vfs_file_read(void*, UrgalVfsFileHandle, uint8_t*, size_t) { return -EBADF; }
int64_t stub_vfs_file_seek(void*, UrgalVfsFileHandle, int64_t, uint32_t) { return -EBADF; }
void stub_vfs_file_close(void*, UrgalVfsFileHandle) {}

// Dummy callbacks for direct urgal_core_validate_api_v1() unit tests.
int32_t dummy_create(const UrgalCreateDescV1*, UrgalCoreInstance**) { return URGAL_CORE_ERR_UNSUPPORTED; }
void dummy_destroy(UrgalCoreInstance*) {}
int32_t dummy_step(UrgalCoreInstance*, uint64_t, UrgalStepResultV1*) { return URGAL_CORE_ERR_UNSUPPORTED; }
int32_t dummy_acq_fb(UrgalCoreInstance*, UrgalFramebufferViewV1*) { return URGAL_CORE_ERR_UNSUPPORTED; }
void dummy_rel_fb(UrgalCoreInstance*, const UrgalFramebufferViewV1*) {}
int32_t dummy_acq_ir(UrgalCoreInstance*, UrgalRenderIrViewV1*) { return URGAL_CORE_ERR_UNSUPPORTED; }
void dummy_rel_ir(UrgalCoreInstance*, const UrgalRenderIrViewV1*) {}
int32_t dummy_acq_tex(UrgalCoreInstance*, uint32_t, UrgalTextureViewV1*) { return URGAL_CORE_ERR_UNSUPPORTED; }

UrgalCoreApiV1 make_base_api() {
    UrgalCoreApiV1 api{};
    api.abi_version = URGAL_CORE_ABI_VERSION_1;
    api.struct_size = static_cast<uint32_t>(sizeof(UrgalCoreApiV1));
    api.engine_kind = URGAL_ENGINE_MOCK;
    api.supported_render_modes = URGAL_RENDER_MODE_BIT(URGAL_RENDER_MODE_CPU_FRAMEBUFFER);
    api.core_name_utf8 = "unit_test_core";
    api.core_version_utf8 = "1.0.0";
    api.create = dummy_create;
    api.destroy = dummy_destroy;
    api.step = dummy_step;
    api.acquire_framebuffer = dummy_acq_fb;
    api.release_framebuffer = dummy_rel_fb;
    return api;
}

void test_validate_api_render_modes() {
    UrgalCoreApiV1 api = make_base_api();
    URGAL_CHECK(urgal_core_validate_api_v1(&api) == 1);

    // Zero render modes rejected.
    api.supported_render_modes = 0u;
    URGAL_CHECK(urgal_core_validate_api_v1(&api) == 0);

    // Unknown render mode bitmask rejected.
    api.supported_render_modes =
        URGAL_RENDER_MODE_BIT(URGAL_RENDER_MODE_CPU_FRAMEBUFFER) | (1u << 9);
    URGAL_CHECK(urgal_core_validate_api_v1(&api) == 0);

    // CPU_FRAMEBUFFER requires both acquire_framebuffer and release_framebuffer.
    api = make_base_api();
    api.release_framebuffer = nullptr;
    URGAL_CHECK(urgal_core_validate_api_v1(&api) == 0);

    // RENDER_IR requires acquire_render_ir, release_render_ir, and acquire_texture.
    api = make_base_api();
    api.supported_render_modes = URGAL_RENDER_MODE_BIT(URGAL_RENDER_MODE_RENDER_IR);
    api.acquire_framebuffer = nullptr;
    api.release_framebuffer = nullptr;
    api.acquire_render_ir = dummy_acq_ir;
    api.release_render_ir = dummy_rel_ir;
    api.acquire_texture = nullptr;
    URGAL_CHECK(urgal_core_validate_api_v1(&api) == 0);

    api.acquire_texture = dummy_acq_tex;
    URGAL_CHECK(urgal_core_validate_api_v1(&api) == 1);

    api.release_render_ir = nullptr;
    URGAL_CHECK(urgal_core_validate_api_v1(&api) == 0);

    // HYBRID requires both framebuffer and render-IR/texture callbacks.
    api = make_base_api();
    api.supported_render_modes = URGAL_RENDER_MODE_BIT(URGAL_RENDER_MODE_HYBRID);
    URGAL_CHECK(urgal_core_validate_api_v1(&api) == 0);

    api.acquire_render_ir = dummy_acq_ir;
    api.release_render_ir = dummy_rel_ir;
    api.acquire_texture = dummy_acq_tex;
    URGAL_CHECK(urgal_core_validate_api_v1(&api) == 1);

    api.acquire_framebuffer = nullptr;
    URGAL_CHECK(urgal_core_validate_api_v1(&api) == 0);
}

std::string resolve_mock_library_path(int argc, char** argv) {
    if (argc > 1 && argv[1] != nullptr && argv[1][0] != '\0') {
        return argv[1];
    }
    const std::string lib_name = urgal::UrgalCoreLoader::platform_library_filename("urgal_mock_core");
    if (argc > 0 && argv[0] != nullptr) {
        std::filesystem::path exe_dir = std::filesystem::path(argv[0]).parent_path();
        if (!exe_dir.empty()) {
            std::filesystem::path sibling = exe_dir / lib_name;
            if (std::filesystem::is_regular_file(sibling)) {
                return sibling.string();
            }
        }
    }
    return (std::filesystem::path("native") / "build" / lib_name).string();
}

void test_residency_limit(urgal::UrgalCoreLoader& loader, const std::string& mock_path,
                          const std::filesystem::path& fixture_dir, const UrgalCreateDescV1& desc) {
    constexpr auto limit = urgal::UrgalCoreLoader::kMaxResidentCoreKeys;
    URGAL_CHECK(limit >= 3u);
    URGAL_CHECK(loader.cached_count() == 1u);
    URGAL_CHECK(std::filesystem::is_directory(fixture_dir));

    auto copy_mock = [&](std::size_t i) {
        const auto name = urgal::UrgalCoreLoader::platform_library_filename("fixture_core_" + std::to_string(i));
        const auto dst = fixture_dir / name;
        URGAL_CHECK(std::filesystem::copy_file(mock_path, dst));
        return dst.string();
    };

    // Reserve one slot for two competing valid binaries. Both have
    // different physical paths; no malformed code or game data is used.
    for (std::size_t i = 2u; i < limit; ++i) {
        const auto path = copy_mock(i);
        auto candidate = loader.load(path);
        URGAL_CHECK(candidate.ok() && !candidate.from_cache);
        URGAL_CHECK(loader.cached_count() == i);
    }
    URGAL_CHECK(loader.cached_count() == limit - 1u);
    const auto missing_path = fixture_dir /
        urgal::UrgalCoreLoader::platform_library_filename("absent_fixture");
    URGAL_CHECK(!loader.load(missing_path.string()).ok());
    URGAL_CHECK(loader.cached_count() == limit - 1u);

    const std::array<std::string, 2> paths{copy_mock(limit), copy_mock(limit + 1u)};
    std::array<urgal::CoreLoadResult, 2> results{};
    std::barrier<> start(3);
    std::thread first([&] { start.arrive_and_wait(); results[0] = loader.load(paths[0]); });
    std::thread second([&] { start.arrive_and_wait(); results[1] = loader.load(paths[1]); });
    start.arrive_and_wait();
    first.join();
    second.join();
    URGAL_CHECK(results[0].ok() != results[1].ok());
    const std::size_t rejected = results[0].ok() ? 1u : 0u;
    URGAL_CHECK(results[rejected].api == nullptr);
    URGAL_CHECK(results[rejected].error.find("capacity") != std::string::npos);
    URGAL_CHECK(loader.cached_count() == limit);
    URGAL_CHECK(!loader.is_loaded(paths[rejected]));

    const auto denied = loader.load(paths[rejected]);
    URGAL_CHECK(!denied.ok() && denied.error.find("restart") != std::string::npos);

    // A caller can retain the published pointer after its load result and
    // original instance are gone. Capacity pressure must not evict it.
    const UrgalCoreApiV1* borrowed = [&] {
        const auto cached = loader.load(mock_path);
        URGAL_CHECK(cached.ok() && cached.from_cache);
        return cached.api;
    }();
    URGAL_CHECK(std::strcmp(borrowed->core_name_utf8, "urgal_mock_core") == 0);
    UrgalCoreInstance* game = nullptr;
    URGAL_CHECK(borrowed->create(&desc, &game) == URGAL_CORE_OK && game);
    UrgalStepResultV1 frame{};
    frame.struct_size = sizeof(frame);
    URGAL_CHECK(borrowed->step(game, 16667u, &frame) == URGAL_CORE_OK && frame.frame_index == 1u);
    borrowed->destroy(game);
    URGAL_CHECK(loader.cached_count() == limit);
    std::puts("[PASS] test_core_loader: bounded concurrent module residency and durable API borrow");
}

} // namespace

int main(int argc, char** argv) {
    test_validate_api_render_modes();

    auto& loader = urgal::UrgalCoreLoader::instance();
    const std::string mock_path = resolve_mock_library_path(argc, argv);
    URGAL_CHECK(std::filesystem::is_regular_file(mock_path));
    const std::string mock_dir = std::filesystem::path(mock_path).parent_path().string();

    // 1. Missing library, bare soname preservation, embedded NUL, and path traversal rejection.
    {
        auto missing = loader.load("/nonexistent/urgal_core_dir/liburgal_does_not_exist.so");
        URGAL_CHECK(!missing.ok());
        URGAL_CHECK(missing.api == nullptr);
        URGAL_CHECK(!missing.error.empty());
        URGAL_CHECK(loader.cached_count() == 0u);

        // Bare soname must NOT have CWD prepended (must remain unchanged for OS linker search).
        const std::string bare_soname = "liburgal_nonexistent_bare_soname_99999.so";
        auto bare_res = loader.load(bare_soname);
        URGAL_CHECK(!bare_res.ok());
        URGAL_CHECK(bare_res.error.find(bare_soname) != std::string::npos);
        URGAL_CHECK(bare_res.error.find("/" + bare_soname) == std::string::npos);
        URGAL_CHECK(!loader.is_loaded(bare_soname));

        const auto too_long = loader.load(std::string(32769u, 'x'));
        URGAL_CHECK(!too_long.ok() && too_long.error.find("path size limit") != std::string::npos);

        // Embedded NUL in library_path must be rejected.
        std::string nul_path = mock_path;
        nul_path.push_back('\0');
        nul_path += "trailing";
        auto nul_res = loader.load(nul_path);
        URGAL_CHECK(!nul_res.ok());
        URGAL_CHECK(nul_res.error.find("NUL") != std::string::npos);
        URGAL_CHECK(!loader.is_loaded(nul_path));

        // Missing library via search paths.
        auto missing_search = loader.load_from_search_paths(
            "urgal_does_not_exist",
            {"/nonexistent/dir_a", "/nonexistent/dir_b"}
        );
        URGAL_CHECK(!missing_search.ok());
        URGAL_CHECK(!missing_search.error.empty());

        // Path traversal and forbidden characters in base_name must be rejected.
        const std::vector<std::string_view> bad_base_names = {
            "../urgal_mock_core",
            "sub/urgal_mock_core",
            "sub\\urgal_mock_core",
            "C:urgal_mock_core",
            "..",
            ".",
            "urgal..mock",
            std::string_view("urgal\0mock", 10)
        };
        for (std::string_view bad_name : bad_base_names) {
            auto bad_search = loader.load_from_search_paths(bad_name, {mock_dir});
            URGAL_CHECK(!bad_search.ok());
            URGAL_CHECK(!bad_search.error.empty());
        }
        URGAL_CHECK(loader.cached_count() == 0u);
    }

    // 2. Missing exported symbol (urgal_core_get_api) on an existing non-core shared library.
#if defined(__linux__) && !defined(__ANDROID__)
    {
        // Bare soname "libm.so.6" also exercises dynamic linker search without CWD prefixing.
        auto no_sym = loader.load("libm.so.6");
        URGAL_CHECK(!no_sym.ok());
        URGAL_CHECK(no_sym.api == nullptr);
        URGAL_CHECK(no_sym.error.find(URGAL_CORE_EXPORT_SYMBOL) != std::string::npos);
        URGAL_CHECK(!loader.is_loaded("libm.so.6"));
        URGAL_CHECK(loader.cached_count() == 0u);
    }
#endif

    // 3. Bad-ABI rejection (bad version, bad size, NULL API, missing callback, invalid render modes).
    for (const char* bad_mode : {
             "bad_version",
             "bad_size",
             "null_api",
             "missing_cb",
             "zero_modes",
             "unknown_mode",
             "hybrid_missing_ir"}) {
        set_env_var("URGAL_MOCK_CORE_MODE", bad_mode);
        auto bad = loader.load(mock_path);
        URGAL_CHECK(!bad.ok());
        URGAL_CHECK(bad.api == nullptr);
        URGAL_CHECK(!bad.error.empty());
        URGAL_CHECK(!loader.is_loaded(mock_path));
        URGAL_CHECK(loader.cached_count() == 0u);
    }
    set_env_var("URGAL_MOCK_CORE_MODE", nullptr);

    // 4. Concurrent multi-threaded first load of the same core via search paths.
    //    Verifies per-key in-flight synchronization: exactly one thread loads,
    //    all others wait and hit cache with the identical API pointer.
    urgal::CoreLoadResult loaded;
    {
        constexpr std::size_t kThreads = 8u;
        std::vector<urgal::CoreLoadResult> results(kThreads);
        std::mutex start_mtx;
        std::condition_variable start_cv;
        std::size_t ready_count = 0u;
        bool go = false;

        std::vector<std::thread> workers;
        workers.reserve(kThreads);
        for (std::size_t i = 0u; i < kThreads; ++i) {
            workers.emplace_back([&, i]() {
                {
                    std::unique_lock<std::mutex> lock(start_mtx);
                    ++ready_count;
                    if (ready_count == kThreads) {
                        start_cv.notify_all();
                    }
                    start_cv.wait(lock, [&]() { return go; });
                }
                results[i] = loader.load_from_search_paths(
                    "urgal_mock_core",
                    {"/nonexistent/dir", mock_dir}
                );
            });
        }
        {
            std::unique_lock<std::mutex> lock(start_mtx);
            start_cv.wait(lock, [&]() { return ready_count == kThreads; });
            go = true;
            start_cv.notify_all();
        }
        for (auto& t : workers) {
            t.join();
        }

        std::size_t fresh_loads = 0u;
        std::size_t cache_hits = 0u;
        for (std::size_t i = 0u; i < kThreads; ++i) {
            URGAL_CHECK(results[i].ok());
            URGAL_CHECK(results[i].api != nullptr);
            if (results[i].from_cache) {
                ++cache_hits;
            } else {
                ++fresh_loads;
                loaded = results[i];
            }
            URGAL_CHECK(results[i].api == results[0].api);
        }
        URGAL_CHECK(fresh_loads == 1u);
        URGAL_CHECK(cache_hits == kThreads - 1u);
    }

    URGAL_CHECK(loaded.ok());
    URGAL_CHECK(!loaded.from_cache);
    URGAL_CHECK(loaded.api != nullptr);
    URGAL_CHECK(urgal_core_validate_api_v1(loaded.api) == 1);
    URGAL_CHECK(loaded.api->abi_version == URGAL_CORE_ABI_VERSION_1);
    URGAL_CHECK(loaded.api->struct_size >= sizeof(UrgalCoreApiV1));
    URGAL_CHECK(loaded.api->engine_kind == URGAL_ENGINE_MOCK);
    URGAL_CHECK(loaded.host_interaction == nullptr); // old V1 module has no optional message table
    URGAL_CHECK(std::strcmp(loaded.api->core_name_utf8, "urgal_mock_core") == 0);
    URGAL_CHECK(loader.is_loaded(mock_path));
    URGAL_CHECK(loader.cached_count() == 1u);

    // 5. Symbol isolation check: RTLD_LOCAL must keep core symbols out of RTLD_DEFAULT.
#if !defined(_WIN32)
    {
        (void)dlerror();
        void* leaked_sym = dlsym(RTLD_DEFAULT, "urgal_mock_isolated_symbol");
        URGAL_CHECK(leaked_sym == nullptr);
        void* leaked_entry = dlsym(RTLD_DEFAULT, URGAL_CORE_EXPORT_SYMBOL);
        URGAL_CHECK(leaked_entry == nullptr);
    }
#endif

    // 6. Cache hit on repeated load (same path and equivalent normalized path).
    {
        auto cached = loader.load(mock_path);
        URGAL_CHECK(cached.ok());
        URGAL_CHECK(cached.from_cache);
        URGAL_CHECK(cached.api == loaded.api);
        URGAL_CHECK(cached.host_interaction == nullptr);
        URGAL_CHECK(loader.cached_count() == 1u);

        std::string alt_path = mock_dir + "/./" +
                               urgal::UrgalCoreLoader::platform_library_filename("urgal_mock_core");
        auto cached_alt = loader.load(alt_path);
        URGAL_CHECK(cached_alt.ok());
        URGAL_CHECK(cached_alt.from_cache);
        URGAL_CHECK(cached_alt.api == loaded.api);
        URGAL_CHECK(loader.cached_count() == 1u);
    }

    // 7. Full lifecycle: create (with VFS + host callbacks), pointer/key input,
    //    step, acquire_framebuffer, audio_pull_f32, resize, destroy.
    const UrgalCoreApiV1* api = loaded.api;
    HostLogState host_state{};
    UrgalHostCallbacksV1 host_cb{};
    host_cb.struct_size = static_cast<uint32_t>(sizeof(UrgalHostCallbacksV1));
    host_cb.user_data = &host_state;
    host_cb.log = host_log_cb;
    host_cb.request_quit = host_quit_cb;

    UrgalVfsV1 vfs{};
    vfs.abi_version = URGAL_VFS_ABI_VERSION_1;
    vfs.struct_size = static_cast<uint32_t>(sizeof(UrgalVfsV1));
    vfs.stat = stub_vfs_stat;
    vfs.read_dir = stub_vfs_read_dir;
    vfs.open_read = stub_vfs_open_read;
    vfs.file_read = stub_vfs_file_read;
    vfs.file_seek = stub_vfs_file_seek;
    vfs.file_close = stub_vfs_file_close;

    UrgalCreateDescV1 desc{};
    desc.struct_size = static_cast<uint32_t>(sizeof(UrgalCreateDescV1));
    desc.engine_kind = URGAL_ENGINE_MOCK;
    desc.nls = URGAL_NLS_SHIFT_JIS;
    desc.render_mode = URGAL_RENDER_MODE_CPU_FRAMEBUFFER;
    desc.viewport_width = 32u;
    desc.viewport_height = 16u;
    desc.audio_sample_rate = 48000u;
    desc.audio_channels = 2u;
    desc.game_root_utf8 = "game";
    desc.vfs = &vfs;
    desc.host_callbacks = &host_cb;

    UrgalCoreInstance* inst = nullptr;
    URGAL_CHECK(api->create(&desc, &inst) == URGAL_CORE_OK);
    URGAL_CHECK(inst != nullptr);
    URGAL_CHECK(!host_state.messages.empty());

    // Also exercise negative/non-finite pointer coords to confirm safe float-to-uint clamping.
    URGAL_CHECK(api->on_pointer(inst, URGAL_POINTER_MOVE, -42.5f, std::numeric_limits<float>::quiet_NaN(),
                                URGAL_MOUSE_BUTTON_NONE, 0.0f, 0.0f, 0u) == URGAL_CORE_OK);
    URGAL_CHECK(api->on_pointer(inst, URGAL_POINTER_DOWN, 12.0f, 8.0f, URGAL_MOUSE_BUTTON_LEFT,
                                0.0f, 0.0f, URGAL_INPUT_MOD_SHIFT) == URGAL_CORE_OK);
    URGAL_CHECK(api->on_key(inst, URGAL_KEY_DOWN, 65u, 30u, 'A', URGAL_INPUT_MOD_CTRL) == URGAL_CORE_OK);

    UrgalStepResultV1 step_res{};
    step_res.struct_size = static_cast<uint32_t>(sizeof(UrgalStepResultV1));
    URGAL_CHECK(api->step(inst, 16667u, &step_res) == URGAL_CORE_OK);
    URGAL_CHECK(step_res.frame_index == 1u);
    URGAL_CHECK((step_res.flags & URGAL_STEP_FLAG_FRAME_DIRTY) != 0u);
    URGAL_CHECK((step_res.flags & URGAL_STEP_FLAG_AUDIO_ACTIVE) != 0u);
    URGAL_CHECK((step_res.flags & URGAL_STEP_FLAG_QUIT_REQUESTED) == 0u);

    UrgalFramebufferViewV1 fb{};
    fb.struct_size = static_cast<uint32_t>(sizeof(UrgalFramebufferViewV1));
    URGAL_CHECK(api->acquire_framebuffer(inst, &fb) == URGAL_CORE_OK);
    URGAL_CHECK(fb.width == 32u && fb.height == 16u);
    URGAL_CHECK(fb.stride_bytes == 32u * 4u);
    URGAL_CHECK(fb.pixel_format == URGAL_PIXEL_FORMAT_RGBA8888);
    URGAL_CHECK(fb.pixels != nullptr && fb.byte_len == 32u * 16u * 4u);
    URGAL_CHECK(fb.generation >= 2u);
    // Alpha == 0xFF confirms mock core queried our VFS stat("game/boot.txt") across the ABI.
    URGAL_CHECK(fb.pixels[3] == 0xFFu);
    // Pixel 1 red byte holds instance_id (1 for first instance).
    URGAL_CHECK(fb.pixels[4] == 1u);
    api->release_framebuffer(inst, &fb);

    // Audio pull check: verify INT32_MAX guard and stereo interleaved float32 samples.
    float dummy_sample = 0.0f;
    URGAL_CHECK(api->audio_pull_f32(
                    inst,
                    &dummy_sample,
                    static_cast<uint32_t>(std::numeric_limits<int32_t>::max()) + 1u,
                    2u) == URGAL_CORE_ERR_INVALID_ARG);

    std::vector<float> pcm(128u * 2u, 0.0f);
    int32_t frames = api->audio_pull_f32(inst, pcm.data(), 128u, 2u);
    URGAL_CHECK(frames == 128);
    float peak = 0.0f;
    for (float s : pcm) {
        URGAL_CHECK(std::isfinite(s));
        float a = std::fabs(s);
        if (a > peak) peak = a;
    }
    URGAL_CHECK(peak > 0.01f && peak <= 1.0f);

    // Resize + ESC key quit request check.
    URGAL_CHECK(api->on_resize(inst, 64u, 32u) == URGAL_CORE_OK);
    URGAL_CHECK(api->on_key(inst, URGAL_KEY_DOWN, 27u, 1u, 0u, 0u) == URGAL_CORE_OK);
    URGAL_CHECK(host_state.quit_called && host_state.quit_code == 0);
    URGAL_CHECK(api->step(inst, 16667u, &step_res) == URGAL_CORE_OK);
    URGAL_CHECK((step_res.flags & URGAL_STEP_FLAG_QUIT_REQUESTED) != 0u);
    URGAL_CHECK(api->acquire_framebuffer(inst, &fb) == URGAL_CORE_OK);
    URGAL_CHECK(fb.width == 64u && fb.height == 32u && fb.byte_len == 64u * 32u * 4u);
    api->release_framebuffer(inst, &fb);

    api->destroy(inst);
    inst = nullptr;

    // 8. Repeated create/step/destroy cycles without unloading the .so.
    //    Verifies process-lifetime residency (monotonic instance_id & destroy count).
    for (uint32_t cycle = 2u; cycle <= 6u; ++cycle) {
        auto again = loader.load(mock_path);
        URGAL_CHECK(again.ok() && again.from_cache && again.api == api);

        UrgalCoreInstance* cyc_inst = nullptr;
        URGAL_CHECK(api->create(&desc, &cyc_inst) == URGAL_CORE_OK);
        URGAL_CHECK(cyc_inst != nullptr);

        UrgalStepResultV1 cyc_step{};
        cyc_step.struct_size = static_cast<uint32_t>(sizeof(UrgalStepResultV1));
        URGAL_CHECK(api->step(cyc_inst, 16667u, &cyc_step) == URGAL_CORE_OK);
        URGAL_CHECK(cyc_step.frame_index == 1u);

        UrgalFramebufferViewV1 cyc_fb{};
        cyc_fb.struct_size = static_cast<uint32_t>(sizeof(UrgalFramebufferViewV1));
        URGAL_CHECK(api->acquire_framebuffer(cyc_inst, &cyc_fb) == URGAL_CORE_OK);
        URGAL_CHECK(cyc_fb.pixels[4] == static_cast<uint8_t>(cycle));
        URGAL_CHECK(cyc_fb.pixels[5] == static_cast<uint8_t>(cycle - 1u));
        api->release_framebuffer(cyc_inst, &cyc_fb);

        api->destroy(cyc_inst);
    }
    URGAL_CHECK(loader.cached_count() == 1u);

    if (argc > 2) {
        // CTest owns this disposable directory and removes it only after
        // this process exits (Windows keeps loaded DLL files in use).
        test_residency_limit(loader, mock_path, argv[2], desc);
    }

    std::puts("[PASS] test_core_loader: dynamic dlopen/RTLD_LOCAL/ABI/concurrency/lifecycle/cache contract verified");
    return 0;
}
