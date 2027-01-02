#include "core_host_state.hpp"
#include "urgal_local_file_io.hpp"
#include "urgal_local_owned_read.hpp"

#include <algorithm>
#include <cerrno>
#include <chrono>
#include <cstring>
#include <new>
#include <type_traits>
#include <unordered_set>
#include <vector>

namespace urgal::gdext::core_host {
namespace {

namespace fs = std::filesystem;
using urgal::local_vfs::CheckedPath;
using urgal::local_vfs::checked_child;
using urgal::local_vfs::inspect_no_link;
using urgal::local_vfs::map_fs_error;
using urgal::local_vfs::sanitize_relative_path;
using urgal::local_vfs::to_utf8;

constexpr size_t kMaxMessageBoxes = 1024u;
constexpr size_t kMaxLogMessageBytes = 16 * 1024;

// Function tables are C ABI entry points even when their definitions are
// internal C++ functions. Do not unwind across either side of this boundary.
template <auto Callback>
struct CAbi;
template <typename Ret, typename... Args, Ret (*Callback)(Args...)>
struct CAbi<Callback> {
    static Ret call(Args... args) noexcept {
        try {
            return Callback(args...);
        } catch (const std::bad_alloc&) {
            if constexpr (std::is_integral_v<Ret> && std::is_signed_v<Ret>) return static_cast<Ret>(-ENOMEM);
        } catch (...) {
            if constexpr (std::is_integral_v<Ret> && std::is_signed_v<Ret>) return static_cast<Ret>(-EIO);
        }
        if constexpr (!std::is_void_v<Ret>) return Ret{};
    }
};

bool checked_add_i64(int64_t a, int64_t b, int64_t& out) noexcept {
    if (b > 0 && a > std::numeric_limits<int64_t>::max() - b) return false;
    if (b < 0 && a < std::numeric_limits<int64_t>::min() - b) return false;
    out = a + b;
    return true;
}

// V1 cores use this logical scope for reads/writes of the configured
// save directory. It never participates in game/patch overlay resolution.
constexpr std::string_view kSaveRootPrefix = "@save";
bool is_save_path(std::string_view rel) noexcept {
    return rel == kSaveRootPrefix ||
        (rel.size() > kSaveRootPrefix.size() && rel.starts_with(kSaveRootPrefix) &&
         rel[kSaveRootPrefix.size()] == '/');
}

std::string save_relative(std::string_view rel) {
    if (rel == kSaveRootPrefix) return {};
    return std::string(rel.substr(kSaveRootPrefix.size() + 1));
}

// Opaque session-owned tokens are not pointers to provider descriptors.
// A stale close cannot match a newly allocated file (or another host).
void* new_file_token() noexcept {
    static std::atomic<uintptr_t> next{1};
    auto token = next.load(std::memory_order_relaxed);
    while (token != std::numeric_limits<uintptr_t>::max()) {
        if (next.compare_exchange_weak(token, token + 1, std::memory_order_relaxed))
            return reinterpret_cast<void*>(token);
    }
    return nullptr;
}

HostVfsFile* find_file(UrgalCoreHostInstance& host, UrgalVfsFileHandle handle) {
    const auto it = host.open_files.find(handle.opaque);
    return it == host.open_files.end() ? nullptr : it->second.get();
}

int32_t register_file(UrgalCoreHostInstance& host, std::unique_ptr<HostVfsFile> file,
                      UrgalVfsFileHandle& handle) {
    void* token = new_file_token();
    if (!token) return -EMFILE;
    if (!host.open_files.emplace(token, std::move(file)).second) return -EIO;
    handle.opaque = token;
    return 0;
}

int64_t file_time_to_unix_ms(const fs::file_time_type& ft) noexcept {
    using namespace std::chrono;
    const auto file_ms = duration_cast<milliseconds>(ft.time_since_epoch()).count();
    const auto file_now_ms = duration_cast<milliseconds>(fs::file_time_type::clock::now().time_since_epoch()).count();
    const auto system_now_ms = duration_cast<milliseconds>(system_clock::now().time_since_epoch()).count();
    return static_cast<int64_t>(file_ms - file_now_ms + system_now_ms);
}

// Exclusions describe only exact physical patch origins from the launch
// catalog. Never exclude the overlay's virtual mount or the private save root.
bool base_excluded(const UrgalCoreHostInstance& host, std::string_view rel) {
    if (rel.empty()) return false;
    const auto same = [](std::string_view a, std::string_view b) {
#if defined(_WIN32)
        const auto aw = urgal::local_vfs::from_utf8(a).native();
        const auto bw = urgal::local_vfs::from_utf8(b).native();
        return CompareStringOrdinal(aw.data(), static_cast<int>(aw.size()), bw.data(),
                                    static_cast<int>(bw.size()), TRUE) == CSTR_EQUAL;
#else
        return a == b;
#endif
    };
    for (const auto& exclusion : host.base_exclusions) {
        std::string_view prefix(exclusion), rest(rel);
        for (;;) {
            const auto a = prefix.find('/');
            const auto b = rest.find('/');
            if (!same(prefix.substr(0, a), rest.substr(0, b))) break;
            if (a == std::string_view::npos) return true;
            if (b == std::string_view::npos) break;
            prefix.remove_prefix(a + 1);
            rest.remove_prefix(b + 1);
        }
    }
    return false;
}

int32_t resolve_read_path(const UrgalCoreHostInstance& host, const std::string& rel, CheckedPath& out,
                          bool& from_overlay) {
    if (is_save_path(rel)) {
        from_overlay = false;
        if (host.save_dir.empty()) return -ENOENT;
        return checked_child(host.save_dir, save_relative(rel), false, false, out);
    }
    if (!host.overlay_dir.empty()) {
        const int32_t rc = checked_child(host.overlay_dir, rel, false, false, out);
        if (rc != -ENOENT) {
            from_overlay = rc == 0;
            return rc; // A denied patch path may not silently select the base.
        }
    }
    from_overlay = false;
    if (host.read_provider || host.game_dir.empty() || base_excluded(host, rel)) return -ENOENT;
    return checked_child(host.game_dir, rel, false, false, out);
}

int32_t vfs_stat(void* ctx, const char* path_utf8, UrgalVfsStat* out_stat) {
    if (!ctx || !path_utf8 || !out_stat) return -EINVAL;
    auto* host = static_cast<UrgalCoreHostInstance*>(ctx);
    if (!host->on_owner_thread()) return -EPERM;
    if (host->provider_call) return -EBUSY;
    std::string rel;
    if (!sanitize_relative_path(path_utf8, rel, true)) return -EINVAL;

    *out_stat = {};
    CheckedPath resolved;
    bool from_overlay = false;
    const int32_t rc = resolve_read_path(*host, rel, resolved, from_overlay);
    if (rc == -ENOENT && host->read_provider && !is_save_path(rel) && !base_excluded(*host, rel)) {
        const ActiveFlag busy(host->provider_call);
        return host->read_provider->stat(rel, *out_stat);
    }
    if (rc != 0) return rc;
    const auto& st = resolved.status;
    std::error_code ec;

    out_stat->kind = URGAL_VFS_KIND_NONE;
    out_stat->flags = from_overlay ? (URGAL_VFS_FLAG_READONLY | URGAL_VFS_FLAG_FROM_OVERLAY_PATCH) : 0u;
    out_stat->size_bytes = 0u;
    out_stat->mtime_unix_ms = 0;

    if (fs::is_regular_file(st)) {
        out_stat->kind = URGAL_VFS_KIND_FILE;
        uint64_t sz = fs::file_size(resolved.path, ec);
        if (!ec) out_stat->size_bytes = sz;
    } else if (fs::is_directory(st)) {
        out_stat->kind = URGAL_VFS_KIND_DIR;
    } else {
        return -ENOENT;
    }

    ec.clear();
    auto mtime = fs::last_write_time(resolved.path, ec);
    if (!ec) out_stat->mtime_unix_ms = file_time_to_unix_ms(mtime);
    return 0;
}

int32_t vfs_read_dir(void* ctx, const char* path_utf8, UrgalVfsDirEntryCb cb, void* cb_user) {
    if (!ctx || !path_utf8 || !cb) return -EINVAL;
    auto* host = static_cast<UrgalCoreHostInstance*>(ctx);
    if (!host->on_owner_thread()) return -EPERM;
    if (host->provider_call) return -EBUSY;
    std::string rel;
    if (!sanitize_relative_path(path_utf8, rel, true)) return -EINVAL;

    if (host->read_provider && !is_save_path(rel)) {
        VfsEntries merged;
        std::unordered_set<std::string> seen;
        bool has_overlay_dir = false;
        if (!host->overlay_dir.empty()) {
            CheckedPath local;
            const auto rc = checked_child(host->overlay_dir, rel, false, false, local);
            if (rc != 0 && rc != -ENOENT) return rc;
            if (rc == 0) {
                if (!fs::is_directory(local.status)) return -ENOTDIR;
                has_overlay_dir = true;
                std::error_code ec;
                fs::directory_iterator it(local.path, ec), end;
                if (ec) return map_fs_error(ec);
                while (it != end) {
                    const auto name = to_utf8(it->path().filename());
                    if (rel.empty() && is_save_path(name)) {
                        it.increment(ec);
                        if (ec) return map_fs_error(ec);
                        continue;
                    }
                    // A denied local overlay entry shadows its lower name
                    // rather than exposing the base through an invalid path.
                    if (urgal::local_vfs::safe_segment(name) &&
                        name.size() <= urgal::local_vfs::kMaxPathBytes && seen.insert(name).second) {
                        fs::file_status st;
                        const auto inspected = inspect_no_link(it->path(), st);
                        if (inspected != 0 && inspected != -ELOOP && inspected != -EACCES) return inspected;
                        if (inspected == 0 && fs::exists(st))
                            merged.emplace_back(name, fs::is_regular_file(st) ? URGAL_VFS_KIND_FILE : URGAL_VFS_KIND_DIR);
                    }
                    it.increment(ec);
                    if (ec) return map_fs_error(ec);
                }
            }
        }
        if (!base_excluded(*host, rel)) {
            VfsEntries entries;
            {
                const ActiveFlag busy(host->provider_call);
                const auto rc = host->read_provider->read_dir(rel, entries);
                if (rc != 0) {
                    if (rc == -ENOTDIR && has_overlay_dir) {
                        UrgalVfsStat lower{};
                        const auto stat = host->read_provider->stat(rel, lower);
                        if (stat != 0) return stat;
                        if (lower.kind != URGAL_VFS_KIND_FILE) return -EIO;
                    } else if (rc != -ENOENT || !has_overlay_dir) {
                        return rc;
                    }
                    entries.clear();
                }
            }
            // Refuse malformed complete provider inventory before any callbacks,
            // including hidden/shadowed entries.
            std::unordered_set<std::string_view> names;
            for (const auto& [name, kind] : entries) {
                if (!urgal::local_vfs::safe_segment(name) || name.size() > urgal::local_vfs::kMaxPathBytes ||
                    (kind != URGAL_VFS_KIND_FILE && kind != URGAL_VFS_KIND_DIR) || !names.insert(name).second)
                    return -EIO;
            }
            for (const auto& [name, kind] : entries) {
                if ((rel.empty() && is_save_path(name)) ||
                    base_excluded(*host, rel.empty() ? name : rel + "/" + name) ||
                    !seen.insert(name).second) continue;
                merged.emplace_back(name, kind);
            }
        } else if (!has_overlay_dir) {
            return -ENOENT;
        }
        for (const auto& [name, kind] : merged) {
            if (cb(cb_user, name.c_str(), static_cast<uint32_t>(name.size()), kind) != 0) break;
        }
        return 0;
    }

    struct Directory { fs::path path; bool base; };
    std::vector<Directory> dirs;
    if (is_save_path(rel)) {
        CheckedPath found;
        bool unused_overlay = false;
        const int32_t rc = resolve_read_path(*host, rel, found, unused_overlay);
        if (rc != 0) return rc;
        if (!fs::is_directory(found.status)) return -ENOTDIR;
        dirs.push_back({std::move(found.path), false});
    } else {
        for (const auto* root : {&host->overlay_dir, &host->game_dir}) {
            const bool base = root == &host->game_dir;
            if (root->empty() || (base && base_excluded(*host, rel))) continue;
            CheckedPath found;
            const int32_t rc = checked_child(*root, rel, false, false, found);
            if (rc == -ENOENT) continue;
            if (rc != 0) return rc;
            if (!fs::is_directory(found.status)) {
                if (dirs.empty()) return -ENOTDIR;
                continue; // A confirmed overlay directory shadows a file in base.
            }
            dirs.push_back({std::move(found.path), base});
        }
    }
    if (dirs.empty()) return -ENOENT;

    std::error_code ec;
    std::unordered_set<std::string> seen;
    for (const auto& d : dirs) {
        ec.clear();
        fs::directory_iterator it(d.path, ec);
        if (ec) return map_fs_error(ec);
        fs::directory_iterator end;
        while (it != end) {
            const auto& entry = *it;
            const auto name = to_utf8(entry.path().filename());
            const bool hidden = d.base && base_excluded(*host, rel.empty() ? name : rel + "/" + name);
            if (!hidden && !name.empty() && !(rel.empty() && is_save_path(name)) && seen.insert(name).second) {
                fs::file_status status;
                const int32_t rc = inspect_no_link(entry.path(), status);
                if (rc != 0 && rc != -ELOOP && rc != -EACCES) return rc;
                if (rc == 0 && urgal::local_vfs::safe_segment(name) &&
                    std::in_range<uint32_t>(name.size()) && fs::exists(status)) {
                    const uint32_t kind = fs::is_regular_file(status) ? URGAL_VFS_KIND_FILE : URGAL_VFS_KIND_DIR;
                    if (cb(cb_user, name.c_str(), static_cast<uint32_t>(name.size()), kind) != 0)
                        return 0;
                }
            }
            it.increment(ec);
            if (ec) return map_fs_error(ec);
        }
    }
    return 0;
}

int32_t vfs_open_read(void* ctx, const char* path_utf8, UrgalVfsFileHandle* out_handle) {
    if (!ctx || !path_utf8 || !out_handle) return -EINVAL;
    out_handle->opaque = nullptr;
    auto* host = static_cast<UrgalCoreHostInstance*>(ctx);
    if (!host->on_owner_thread()) return -EPERM;
    if (host->provider_call) return -EBUSY;
    std::string rel;
    if (!sanitize_relative_path(path_utf8, rel, false)) return -EINVAL;

    CheckedPath resolved;
    bool from_overlay = false;
    const int32_t rc = resolve_read_path(*host, rel, resolved, from_overlay);
    if (rc == -ENOENT && host->read_provider && !is_save_path(rel) && !base_excluded(*host, rel)) {
        if (host->open_files.size() >= 256) return -EMFILE;
        const ActiveFlag busy(host->provider_call);
        auto file = std::make_unique<HostVfsFile>();
        const int32_t provider_rc = host->read_provider->open(rel, file->reader);
        if (provider_rc != 0) return provider_rc;
        if (!file->reader) return -EIO;
        file->size = file->reader->length;
        if (!std::in_range<int64_t>(file->size)) return -EOVERFLOW;
        return register_file(*host, std::move(file), *out_handle);
    }
    if (rc != 0) return rc;
    if (!fs::is_regular_file(resolved.status)) return -EISDIR;

    std::error_code ec;
    const auto fsize = fs::file_size(resolved.path, ec);
    if (ec) return map_fs_error(ec);
    if (!std::in_range<int64_t>(fsize)) return -EOVERFLOW;
    auto file = std::make_unique<HostVfsFile>();
    file->fp = urgal::local_vfs::open_read_file(resolved.path);
    if (!file->fp) return errno > 0 ? -errno : -EIO;
    file->size = fsize;
    return register_file(*host, std::move(file), *out_handle);
}

int32_t vfs_open_owned_read(void* ctx, const char* path_utf8, UrgalVfsOwnedReadV1* out) {
    if (!ctx || !path_utf8 || !out || out->struct_size < sizeof(UrgalVfsOwnedReadV1)) return -EINVAL;
    *out = UrgalVfsOwnedReadV1{static_cast<uint32_t>(sizeof(UrgalVfsOwnedReadV1)),
                              URGAL_VFS_NATIVE_HANDLE_NONE, 0, 0};
    auto& host = *static_cast<UrgalCoreHostInstance*>(ctx);
    if (!host.on_owner_thread()) return -EPERM;
    if (host.provider_call) return -EBUSY;
    std::string rel;
    if (!sanitize_relative_path(path_utf8, rel, false)) return -EINVAL;
    if (is_save_path(rel)) return -EPERM;
    urgal::local_vfs::OwnedNativeRead file;
    if (!host.overlay_dir.empty()) {
        const auto rc = urgal::local_vfs::open_owned_resource(host.overlay_dir, rel, file);
        if (rc == 0) {
            file.transfer(*out);
            return 0;
        }
        if (rc != -ENOENT) return rc; // A denied overlay must never select the base.
    }
    if (base_excluded(host, rel)) return -ENOENT;
    if (host.read_provider) {
        const ActiveFlag busy(host.provider_call);
        const auto rc = host.read_provider->open_owned(rel, file);
        if (rc != 0) return rc;
        if (file.empty()) return -EIO;
        file.transfer(*out);
        return 0;
    }
    if (host.game_dir.empty()) return -ENOENT;
    const auto rc = urgal::local_vfs::open_owned_resource(host.game_dir, rel, file);
    if (rc == 0) file.transfer(*out);
    return rc;
}

int64_t vfs_file_read(void* ctx, UrgalVfsFileHandle handle, uint8_t* dst, size_t len) {
    if (!ctx) return -EBADF;
    auto& host = *static_cast<UrgalCoreHostInstance*>(ctx);
    if (!host.on_owner_thread()) return -EPERM;
    if (host.provider_call) return -EBUSY;
    auto* f = find_file(host, handle);
    if (!f) return -EBADF;
    if (len == 0) return 0;
    if (!dst) return -EINVAL;

    constexpr size_t kMaxI64 = static_cast<size_t>(std::numeric_limits<int64_t>::max());
    if (f->pos > f->size) return -EIO;
    const auto req = static_cast<size_t>(std::min<uint64_t>(std::min(len, kMaxI64), f->size - f->pos));
    if (req == 0) return 0;
    if (f->reader) {
        const ActiveFlag busy(host.provider_call);
        if (f->seek_failed) return -EIO;
        const auto got = f->reader->read(dst, req);
        // Failure before the measured end of the descriptor is not EOF.
        if (got == 0 || got > req) return -EIO;
        f->pos += got;
        return static_cast<int64_t>(got);
    }
    const size_t got = std::fread(dst, 1, req, f->fp);
    if (got == 0 && std::ferror(f->fp)) {
        return -EIO;
    }
    f->pos += got;
    return static_cast<int64_t>(got);
}

int64_t vfs_file_seek(void* ctx, UrgalVfsFileHandle handle, int64_t offset, uint32_t origin) {
    if (!ctx) return -EBADF;
    auto& host = *static_cast<UrgalCoreHostInstance*>(ctx);
    if (!host.on_owner_thread()) return -EPERM;
    if (host.provider_call) return -EBUSY;
    auto* f = find_file(host, handle);
    if (!f) return -EBADF;
    constexpr uint64_t kMaxI64 = static_cast<uint64_t>(std::numeric_limits<int64_t>::max());
    if (f->pos > kMaxI64 || f->size > kMaxI64) return -EOVERFLOW;

    int64_t base = 0;
    if (origin == URGAL_VFS_SEEK_SET) base = 0;
    else if (origin == URGAL_VFS_SEEK_CUR) base = static_cast<int64_t>(f->pos);
    else if (origin == URGAL_VFS_SEEK_END) base = static_cast<int64_t>(f->size);
    else return -EINVAL;

    int64_t next = 0;
    if (!checked_add_i64(base, offset, next)) return -EOVERFLOW;
    if (next < 0 || static_cast<uint64_t>(next) > f->size) return -EINVAL;

    if (f->reader) {
        const ActiveFlag busy(host.provider_call);
        f->seek_failed = true;
        if (!f->reader->seek(static_cast<uint64_t>(next))) return -EIO;
        f->seek_failed = false;
        f->pos = static_cast<uint64_t>(next);
        return next;
    }
#if defined(_WIN32)
    if (_fseeki64(f->fp, next, SEEK_SET) != 0) return -EIO;
#else
    if (!std::in_range<off_t>(next)) return -EOVERFLOW;
    if (fseeko(f->fp, static_cast<off_t>(next), SEEK_SET) != 0) return -EIO;
#endif
    f->pos = static_cast<uint64_t>(next);
    return next;
}

void vfs_file_close(void* ctx, UrgalVfsFileHandle handle) {
    if (!ctx) return;
    auto& host = *static_cast<UrgalCoreHostInstance*>(ctx);
    // Close returns void. An invalid-thread request cannot release a lease;
    // core destruction/owner cleanup still closes any outstanding file.
    if (!host.on_owner_thread() || host.provider_call) return;
    const ActiveFlag busy(host.provider_call);
    host.open_files.erase(handle.opaque);
}

int32_t vfs_read_all(void* ctx, const char* path_utf8, UrgalVfsAllocCb alloc_cb, void* cb_user) {
    if (!ctx || !path_utf8 || !alloc_cb) return -EINVAL;
    UrgalVfsFileHandle handle{nullptr};
    int32_t rc = vfs_open_read(ctx, path_utf8, &handle);
    if (rc != 0) return rc;

    ScopeGuard close_file([&] { vfs_file_close(ctx, handle); });
    const auto& host = *static_cast<UrgalCoreHostInstance*>(ctx);
    const auto* f = host.open_files.at(handle.opaque).get();
    if (!std::in_range<size_t>(f->size)) return -EOVERFLOW;
    const size_t sz = static_cast<size_t>(f->size);
    uint8_t* ptr = nullptr;
    const int32_t alloc_rc = alloc_cb(cb_user, sz, &ptr);
    if (alloc_rc != 0) return alloc_rc;
    if (sz != 0 && !ptr) return -ENOMEM;
    size_t total = 0;
    while (total < sz) {
        const int64_t n = vfs_file_read(ctx, handle, ptr + total, sz - total);
        if (n <= 0) return n < 0 ? static_cast<int32_t>(n) : -EIO;
        total += static_cast<size_t>(n);
    }
    return 0;
}

int32_t resolve_writable_path(
    const UrgalCoreHostInstance* host,
    const char* path_utf8,
    bool allow_empty,
    bool allow_missing,
    CheckedPath& out
) {
    const std::string& root = host->save_dir;
    if (root.empty()) return -EROFS;
    std::string rel;
    if (!sanitize_relative_path(path_utf8, rel, allow_empty)) return -EINVAL;
    if (is_save_path(rel)) rel = save_relative(rel);
    if (!allow_empty && rel.empty()) return -EINVAL;
    return checked_child(root, rel, allow_missing, allow_missing, out);
}

int32_t vfs_write_all(void* ctx, const char* path_utf8, const uint8_t* data, size_t len) {
    if (!ctx || !path_utf8 || (len > 0 && !data)) return -EINVAL;
    const auto* host = static_cast<const UrgalCoreHostInstance*>(ctx);
    if (!host->on_owner_thread()) return -EPERM;
    if (host->provider_call) return -EBUSY;
    CheckedPath dst;
    const int32_t rc = resolve_writable_path(host, path_utf8, false, true, dst);
    if (rc != 0) return rc;
    if (fs::exists(dst.status) && !fs::is_regular_file(dst.status)) return -EISDIR;

    std::error_code ec;
    fs::create_directories(dst.path.parent_path(), ec);
    if (ec) return map_fs_error(ec);
    // Recheck the new parent before creating the stage. The original
    // destination is never opened for in-place writes.
    const int32_t recheck = resolve_writable_path(host, path_utf8, false, true, dst);
    if (recheck != 0) return recheck;
    if (fs::exists(dst.status) && !fs::is_regular_file(dst.status)) return -EISDIR;
    return urgal::local_vfs::write_file_atomic(dst.path, data, len);
}

int32_t vfs_create_dir_all(void* ctx, const char* path_utf8) {
    if (!ctx || !path_utf8) return -EINVAL;
    const auto* host = static_cast<const UrgalCoreHostInstance*>(ctx);
    if (!host->on_owner_thread()) return -EPERM;
    if (host->provider_call) return -EBUSY;
    CheckedPath dst;
    const int32_t rc = resolve_writable_path(host, path_utf8, true, true, dst);
    if (rc != 0) return rc;
    std::error_code ec;
    fs::create_directories(dst.path, ec);
    return map_fs_error(ec);
}

int32_t vfs_remove_file(void* ctx, const char* path_utf8) {
    if (!ctx || !path_utf8) return -EINVAL;
    const auto* host = static_cast<const UrgalCoreHostInstance*>(ctx);
    if (!host->on_owner_thread()) return -EPERM;
    if (host->provider_call) return -EBUSY;
    CheckedPath dst;
    const int32_t rc = resolve_writable_path(host, path_utf8, false, false, dst);
    if (rc != 0) return rc;
    if (!fs::is_regular_file(dst.status)) return -EISDIR;
    std::error_code ec;
    const bool removed = fs::remove(dst.path, ec);
    return ec ? map_fs_error(ec) : removed ? 0 : -ENOENT;
}

int32_t vfs_remove_dir_all(void* ctx, const char* path_utf8) {
    if (!ctx || !path_utf8) return -EINVAL;
    const auto* host = static_cast<const UrgalCoreHostInstance*>(ctx);
    if (!host->on_owner_thread()) return -EPERM;
    if (host->provider_call) return -EBUSY;
    CheckedPath dst;
    const int32_t rc = resolve_writable_path(host, path_utf8, false, false, dst);
    if (rc != 0) return rc;
    if (!fs::is_directory(dst.status)) return -ENOTDIR;
    std::error_code ec;
    const auto count = fs::remove_all(dst.path, ec);
    return ec ? map_fs_error(ec) : count > 0 ? 0 : -ENOENT;
}

int32_t vfs_acquire_save_writer(void* ctx, uint64_t* out_token) {
    if (!ctx || !out_token) return -EINVAL;
    *out_token = 0;
    auto* host = static_cast<UrgalCoreHostInstance*>(ctx);
    if (!host->on_owner_thread()) return -EPERM;
    if (host->provider_call || host->save_writer_token) return -EBUSY;
    if (host->save_dir.empty()) return -EROFS;
    const auto rc = host->save_writer.acquire(host->save_dir);
    if (rc != 0) return rc;
    // Opaque monotonic session token, independently verified on release.
    const auto token = reinterpret_cast<uintptr_t>(new_file_token());
    if (!token) {
        host->save_writer.reset();
        return -EMFILE;
    }
    *out_token = host->save_writer_token = static_cast<uint64_t>(token);
    return 0;
}

int32_t vfs_release_save_writer(void* ctx, uint64_t token) {
    if (!ctx || !token) return -EINVAL;
    auto* host = static_cast<UrgalCoreHostInstance*>(ctx);
    if (!host->on_owner_thread()) return -EPERM;
    if (host->provider_call || host->save_writer_token != token) return -EINVAL;
    host->save_writer.reset();
    host->save_writer_token = 0;
    return 0;
}

int32_t vfs_canonicalize(void*, const char* path_utf8, char* out_buf, size_t out_cap, size_t* out_len) {
    if (!path_utf8) return -EINVAL;
    std::string rel;
    if (!sanitize_relative_path(path_utf8, rel, true)) return -EINVAL;
    if (out_len) *out_len = rel.size();
    if (!out_buf || out_cap == 0) return 0;
    if (rel.size() + 1 > out_cap) return -ERANGE;
    if (!rel.empty()) std::memcpy(out_buf, rel.data(), rel.size());
    out_buf[rel.size()] = '\0';
    return 0;
}

void host_log(void* user_data, uint32_t level, const char* msg_utf8, size_t msg_len) {
    if (!user_data || !msg_utf8 || msg_len == 0) return;
    auto* host = static_cast<UrgalCoreHostInstance*>(user_data);
    if (level >= static_cast<uint32_t>(URGAL_LOG_ERROR)) {
        msg_len = std::min(msg_len, kMaxLogMessageBytes);
        std::lock_guard<std::mutex> lk(host->msg_mutex);
        if (host->message_boxes.size() >= kMaxMessageBoxes) {
            host->message_boxes.pop_front();
        }
        host->message_boxes.emplace_back(msg_utf8, msg_len);
    }
}

uint64_t host_monotonic_time_us(void* user_data) {
    auto* host = static_cast<UrgalCoreHostInstance*>(user_data);
    if (host) {
        const uint64_t vclk = host->virtual_clock_us.load(std::memory_order_relaxed);
        if (vclk != kNoVirtualClock) {
            return vclk;
        }
    }
    using namespace std::chrono;
    return static_cast<uint64_t>(duration_cast<microseconds>(steady_clock::now().time_since_epoch()).count());
}

} // namespace

void init_host_tables(UrgalCoreHostInstance* host) {
    host->vfs = UrgalVfsSaveWriterApiV1{};
    auto& vfs = host->vfs.owned_read.base;
    vfs.abi_version = URGAL_VFS_ABI_VERSION_1;
    vfs.struct_size = static_cast<uint32_t>(sizeof(UrgalVfsSaveWriterApiV1));
    vfs.ctx = host;
    vfs.stat = CAbi<vfs_stat>::call;
    vfs.read_dir = CAbi<vfs_read_dir>::call;
    vfs.open_read = CAbi<vfs_open_read>::call;
    vfs.file_read = CAbi<vfs_file_read>::call;
    vfs.file_seek = CAbi<vfs_file_seek>::call;
    vfs.file_close = CAbi<vfs_file_close>::call;
    vfs.read_all = CAbi<vfs_read_all>::call;
    vfs.read_archive_entry = nullptr;
    vfs.write_all = CAbi<vfs_write_all>::call;
    vfs.create_dir_all = CAbi<vfs_create_dir_all>::call;
    vfs.remove_file = CAbi<vfs_remove_file>::call;
    vfs.remove_dir_all = CAbi<vfs_remove_dir_all>::call;
    vfs.canonicalize = CAbi<vfs_canonicalize>::call;
    host->vfs.owned_read.owned_read_version = URGAL_VFS_OWNED_READ_VERSION_1;
    host->vfs.owned_read.open_owned_read = CAbi<vfs_open_owned_read>::call;
    host->vfs.save_writer_version = URGAL_VFS_SAVE_WRITER_VERSION_1;
    host->vfs.acquire_save_writer = CAbi<vfs_acquire_save_writer>::call;
    host->vfs.release_save_writer = CAbi<vfs_release_save_writer>::call;

    host->host_cb = UrgalHostCallbacksV1{};
    host->host_cb.struct_size = static_cast<uint32_t>(sizeof(UrgalHostCallbacksV1));
    host->host_cb.reserved = 0u;
    host->host_cb.user_data = host;
    host->host_cb.log = CAbi<host_log>::call;
    host->host_cb.set_window_title = nullptr;
    host->host_cb.request_quit = nullptr;
    host->host_cb.monotonic_time_us = CAbi<host_monotonic_time_us>::call;
}

} // namespace urgal::gdext::core_host
