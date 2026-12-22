#ifndef URGAL_GDEXT_CORE_HOST_STATE_HPP
#define URGAL_GDEXT_CORE_HOST_STATE_HPP

#include "urgal_core_api.h"
#include "godot_bindings.hpp"
#include <memory>

#include <atomic>
#include <deque>
#include <limits>
#include <mutex>
#include <string>
#include <utility>
#include <vector>

namespace urgal::gdext {

struct UrgalCoreHostInstance;

namespace core_host {

inline constexpr uint64_t kNoVirtualClock = std::numeric_limits<uint64_t>::max();

template <typename Fn>
struct ScopeGuard {
    Fn fn;
    explicit ScopeGuard(Fn f) : fn(std::move(f)) {}
    ScopeGuard(const ScopeGuard&) = delete;
    ScopeGuard& operator=(const ScopeGuard&) = delete;
    ~ScopeGuard() noexcept { try { fn(); } catch (...) {} }
};

void init_host_tables(UrgalCoreHostInstance* host);

} // namespace core_host

// Scene-thread wrapper. Production pumps audio synchronously from its tick
// and stops playback before destroying the core. Every borrowed render view
// is copied and released inside its native method; no view escapes to Godot.
struct UrgalCoreHostInstance {
    const UrgalCoreApiV1* api = nullptr;
    UrgalCoreInstance* core_instance = nullptr;
    std::string last_error;
    std::string game_dir;
    std::string save_dir;
    std::string overlay_dir;
    std::unique_ptr<GdVariant> vfs_delegate;
    double last_audio_peak = 0.0;
    double last_audio_rms = 0.0;
    UrgalVfsV1 vfs{};
    UrgalHostCallbacksV1 host_cb{};
    std::mutex msg_mutex;
    std::deque<std::string> message_boxes;
    uint32_t fb_width = 0;
    uint32_t fb_height = 0;
    struct CachedIrTexture {
        uint32_t texture_id = 0;
        uint32_t width = 0;
        uint32_t height = 0;
        uint64_t generation = 0;
        std::string hash_hex;
        std::string key;
        std::vector<uint8_t> rgba8;
    };

    uint64_t frame_index = 0;
    uint64_t cached_ir_generation = 0;
    std::vector<CachedIrTexture> cached_ir_textures;
    std::vector<float> audio_scratch;
    std::atomic<uint64_t> virtual_clock_us{core_host::kNoVirtualClock};

    ~UrgalCoreHostInstance();
    void destroy_instance();
};

} // namespace urgal::gdext
#endif
