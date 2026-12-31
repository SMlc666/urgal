#ifndef URGAL_GDEXT_CORE_HOST_STATE_HPP
#define URGAL_GDEXT_CORE_HOST_STATE_HPP

#include "urgal_core_api.h"
#include "urgal_reader.hpp"
#include "urgal_local_save_writer.hpp"
#include "urgal_local_owned_read.hpp"

#include <atomic>
#include <deque>
#include <limits>
#include <mutex>
#include <string>
#include <string_view>
#include <thread>
#include <unordered_map>
#include <utility>
#include <vector>

namespace urgal::gdext {

struct UrgalCoreHostInstance;

namespace core_host {

inline constexpr uint32_t kMaxFramebufferDim = 16384u;
inline constexpr uint64_t kNoVirtualClock = std::numeric_limits<uint64_t>::max();

template <typename Fn>
struct ScopeGuard {
    Fn fn;
    explicit ScopeGuard(Fn f) : fn(std::move(f)) {}
    ScopeGuard(const ScopeGuard&) = delete;
    ScopeGuard& operator=(const ScopeGuard&) = delete;
    ~ScopeGuard() noexcept { try { fn(); } catch (...) {} }
};

struct ActiveFlag {
    bool& flag;
    const bool previous;
    explicit ActiveFlag(bool& value) noexcept : flag(value), previous(std::exchange(value, true)) {}
    ActiveFlag(const ActiveFlag&) = delete;
    ActiveFlag& operator=(const ActiveFlag&) = delete;
    ~ActiveFlag() { flag = previous; }
};

// An already-authorized, read-only logical tree. Explicitly no URI parsing,
// permissions, local fallback, or save operations cross this interface.
using VfsEntries = std::vector<std::pair<std::string, uint32_t>>;
struct VfsReadProvider {
    virtual ~VfsReadProvider() = default;
    virtual int32_t stat(const std::string& relative, UrgalVfsStat& out) = 0;
    virtual int32_t read_dir(const std::string& relative, VfsEntries& out) = 0;
    virtual int32_t open(const std::string& relative, Reader::Ptr& out) = 0;
    // Optional: detach a regular native descriptor, never a provider callback.
    virtual int32_t open_owned(const std::string&, local_vfs::OwnedNativeRead&) {
        return URGAL_VFS_OWNED_READ_UNSUPPORTED;
    }
};

struct BitmapWorkProvider {
    virtual ~BitmapWorkProvider() = default;
    virtual int32_t execute(const UrgalHostBitmapWorkRequestV1& request) = 0;
};

struct HostVfsFile {
    std::FILE* fp = nullptr;
    Reader::Ptr reader;
    uint64_t size = 0;
    uint64_t pos = 0;
    bool seek_failed = false;
    ~HostVfsFile() { if (fp) std::fclose(fp); }
};

inline constexpr std::string_view kProviderGameRoot = "/urgal_vfs";
void init_host_tables(UrgalCoreHostInstance* host);

} // namespace core_host

// Scene-thread wrapper. Production pumps audio synchronously from its tick
// and stops playback before destroying the core. Every borrowed render view
// is copied and released inside its native method; no view escapes to Godot.
struct UrgalCoreHostInstance {
    const UrgalCoreApiV1* api = nullptr;
    const UrgalHostInteractionApiV1* interaction_api = nullptr;
    const UrgalHostBitmapWorkApiV1* bitmap_work_api = nullptr;
    std::unique_ptr<core_host::BitmapWorkProvider> bitmap_work_provider;
    bool interactions_enabled = false;
    bool interaction_pending = false;
    UrgalCoreInstance* core_instance = nullptr;
    std::string last_error;
    std::string game_dir;
    std::string save_dir;
    std::string overlay_dir;
    std::vector<std::string> pending_base_exclusions;
    std::vector<std::string> base_exclusions;
    const std::thread::id owner_thread = std::this_thread::get_id();
    bool on_owner_thread() const noexcept { return std::this_thread::get_id() == owner_thread; }
    bool core_transition = false;
    bool provider_call = false;
    std::unique_ptr<core_host::VfsReadProvider> read_provider;
    std::unordered_map<void*, std::unique_ptr<core_host::HostVfsFile>> open_files;
    void reset_vfs_session() noexcept {
        const core_host::ActiveFlag busy(core_transition);
        open_files.clear();
        read_provider.reset();
        base_exclusions.clear();
        save_writer.reset();
        save_writer_token = 0;
    }
    local_vfs::NativeSaveWriter save_writer;
    uint64_t save_writer_token = 0;
    UrgalVfsSaveWriterApiV1 vfs{};
    UrgalHostCallbacksV1 host_cb{};
    std::mutex msg_mutex;
    std::deque<std::string> message_boxes;
    uint32_t fb_width = 0;
    uint32_t fb_height = 0;
    struct CachedIrTexture {
        uint32_t texture_id = 0;
        uint32_t width = 0;
        uint32_t height = 0;
        uint32_t source_stride = 0;
        uint64_t immutable_token = 0;
        uint64_t content_hash = 0;
        std::string hash_hex;
        std::string key;
        std::vector<uint8_t> rgba8;
    };

    uint64_t frame_index = 0;
    uint64_t cached_ir_frame_index = 0;
    uint64_t texture_instance_epoch = 1;
    std::vector<CachedIrTexture> cached_ir_textures;
    std::atomic<uint64_t> virtual_clock_us{core_host::kNoVirtualClock};

    ~UrgalCoreHostInstance();
    void destroy_instance();
};

} // namespace urgal::gdext
#endif
