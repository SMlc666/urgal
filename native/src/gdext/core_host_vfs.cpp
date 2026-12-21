#include "core_host_state.hpp"
#include "urgal_local_file_io.hpp"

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

bool has_vfs_delegate(const UrgalCoreHostInstance* host) noexcept {
    return host && host->vfs_delegate && host->vfs_delegate->is_object();
}

bool parse_i64_token(std::string_view tok, int64_t& out) noexcept {
    if (tok.empty()) return false;
    size_t idx = 0;
    bool neg = false;
    if (tok[0] == '-') { neg = true; idx = 1; }
    if (idx >= tok.size()) return false;
    uint64_t acc = 0;
    for (; idx < tok.size(); ++idx) {
        const char c = tok[idx];
        if (c < '0' || c > '9') return false;
        const uint64_t d = static_cast<uint64_t>(c - '0');
        if (acc > (std::numeric_limits<uint64_t>::max() - d) / 10u) return false;
        acc = acc * 10u + d;
    }
    if (neg) {
        if (acc > static_cast<uint64_t>(std::numeric_limits<int64_t>::max()) + 1u) return false;
        out = acc == static_cast<uint64_t>(std::numeric_limits<int64_t>::max()) + 1u
            ? std::numeric_limits<int64_t>::min()
            : -static_cast<int64_t>(acc);
    } else {
        if (acc > static_cast<uint64_t>(std::numeric_limits<int64_t>::max())) return false;
        out = static_cast<int64_t>(acc);
    }
    return true;
}

struct HostVfsFile {
    std::FILE* fp = nullptr;
    UrgalCoreHostInstance* host = nullptr;
    int64_t delegate_handle = 0;
    uint64_t size = 0;
    uint64_t pos = 0;
    ~HostVfsFile() {
        if (fp) {
            std::fclose(fp);
        } else if (delegate_handle > 0 && has_vfs_delegate(host)) {
            GdVariant arg, res;
            arg.set_int(delegate_handle);
            call_object_method(*host->vfs_delegate, "vfs_close", &arg, 1, res);
        }
    }
};

int64_t file_time_to_unix_ms(const fs::file_time_type& ft) noexcept {
    using namespace std::chrono;
    const auto file_ms = duration_cast<milliseconds>(ft.time_since_epoch()).count();
    const auto file_now_ms = duration_cast<milliseconds>(fs::file_time_type::clock::now().time_since_epoch()).count();
    const auto system_now_ms = duration_cast<milliseconds>(system_clock::now().time_since_epoch()).count();
    return static_cast<int64_t>(file_ms - file_now_ms + system_now_ms);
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
    if (host.game_dir.empty()) return -ENOENT;
    return checked_child(host.game_dir, rel, false, false, out);
}

int32_t vfs_stat(void* ctx, const char* path_utf8, UrgalVfsStat* out_stat) {
    if (!ctx || !path_utf8 || !out_stat) return -EINVAL;
    auto* host = static_cast<UrgalCoreHostInstance*>(ctx);
    std::string rel;
    if (!sanitize_relative_path(path_utf8, rel, true)) return -EINVAL;

    *out_stat = {};
    if (!is_save_path(rel) && has_vfs_delegate(host)) {
        GdVariant arg, res;
        arg.set_string(rel);
        if (!call_object_method(*host->vfs_delegate, "vfs_stat", &arg, 1, res) || !res.is_string()) {
            return -EIO;
        }
        const std::string line = res.as_string();
        if (line.empty()) return -ENOENT;
        const size_t p1 = line.find('|');
        const size_t p2 = (p1 == std::string::npos) ? std::string::npos : line.find('|', p1 + 1);
        const size_t p3 = (p2 == std::string::npos) ? std::string::npos : line.find('|', p2 + 1);
        if (p1 == std::string::npos || p2 == std::string::npos || p3 == std::string::npos) return -EIO;
        int64_t kind = 0, sz = 0, mtime = 0, ov = 0;
        if (!parse_i64_token(std::string_view(line).substr(0, p1), kind) ||
            !parse_i64_token(std::string_view(line).substr(p1 + 1, p2 - p1 - 1), sz) ||
            !parse_i64_token(std::string_view(line).substr(p2 + 1, p3 - p2 - 1), mtime) ||
            !parse_i64_token(std::string_view(line).substr(p3 + 1), ov)) {
            return -EIO;
        }
        if (kind == 1) out_stat->kind = URGAL_VFS_KIND_FILE;
        else if (kind == 2) out_stat->kind = URGAL_VFS_KIND_DIR;
        else return -ENOENT;
        out_stat->size_bytes = sz > 0 ? static_cast<uint64_t>(sz) : 0u;
        out_stat->mtime_unix_ms = mtime;
        out_stat->flags = URGAL_VFS_FLAG_READONLY | (ov != 0 ? URGAL_VFS_FLAG_FROM_OVERLAY_PATCH : 0u);
        return 0;
    }

    CheckedPath resolved;
    bool from_overlay = false;
    const int32_t rc = resolve_read_path(*host, rel, resolved, from_overlay);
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
    std::string rel;
    if (!sanitize_relative_path(path_utf8, rel, true)) return -EINVAL;

    if (!is_save_path(rel) && has_vfs_delegate(host)) {
        GdVariant arg, res;
        arg.set_string(rel);
        if (!call_object_method(*host->vfs_delegate, "vfs_read_dir", &arg, 1, res) || !res.is_string()) {
            return -EIO;
        }
        const std::string listing = res.as_string();
        if (!listing.empty() && listing[0] == '\x01') {
            if (listing == "\x01ENOTDIR") return -ENOTDIR;
            if (listing == "\x01ENOENT") return -ENOENT;
            return -EIO;
        }
        std::unordered_set<std::string> seen;
        size_t pos = 0;
        while (pos < listing.size()) {
            size_t nl = listing.find('\n', pos);
            std::string_view line = (nl == std::string::npos)
                ? std::string_view(listing).substr(pos)
                : std::string_view(listing).substr(pos, nl - pos);
            pos = (nl == std::string::npos) ? listing.size() : nl + 1;
            if (line.size() < 3 || line[1] != '\t') continue;
            uint32_t kind = 0;
            if (line[0] == 'F') kind = URGAL_VFS_KIND_FILE;
            else if (line[0] == 'D') kind = URGAL_VFS_KIND_DIR;
            else continue;
            std::string name(line.substr(2));
            if (!name.empty() && !(rel.empty() && is_save_path(name)) &&
                urgal::local_vfs::safe_segment(name) && std::in_range<uint32_t>(name.size()) &&
                seen.insert(name).second) {
                if (cb(cb_user, name.c_str(), static_cast<uint32_t>(name.size()), kind) != 0)
                    return 0;
            }
        }
        return 0;
    }

    std::vector<fs::path> dirs;
    if (is_save_path(rel)) {
        CheckedPath found;
        bool unused_overlay = false;
        const int32_t rc = resolve_read_path(*host, rel, found, unused_overlay);
        if (rc != 0) return rc;
        if (!fs::is_directory(found.status)) return -ENOTDIR;
        dirs.push_back(std::move(found.path));
    } else {
        for (const auto* root : {&host->overlay_dir, &host->game_dir}) {
            if (root->empty()) continue;
            CheckedPath found;
            const int32_t rc = checked_child(*root, rel, false, false, found);
            if (rc == -ENOENT) continue;
            if (rc != 0) return rc;
            if (!fs::is_directory(found.status)) {
                if (dirs.empty()) return -ENOTDIR;
                continue; // A confirmed overlay directory shadows a file in base.
            }
            dirs.push_back(std::move(found.path));
        }
    }
    if (dirs.empty()) return -ENOENT;

    std::error_code ec;
    std::unordered_set<std::string> seen;
    for (const auto& d : dirs) {
        ec.clear();
        fs::directory_iterator it(d, ec);
        if (ec) return map_fs_error(ec);
        fs::directory_iterator end;
        while (it != end) {
            const auto& entry = *it;
            const auto name = to_utf8(entry.path().filename());
            if (!name.empty() && !(rel.empty() && is_save_path(name)) && seen.insert(name).second) {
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
    std::string rel;
    if (!sanitize_relative_path(path_utf8, rel, false)) return -EINVAL;

    if (!is_save_path(rel) && has_vfs_delegate(host)) {
        GdVariant arg, res;
        arg.set_string(rel);
        if (!call_object_method(*host->vfs_delegate, "vfs_open", &arg, 1, res) || !res.is_string()) {
            return -EIO;
        }
        const std::string reply = res.as_string();
        if (reply.empty()) return -ENOENT;
        const size_t sep = reply.find('|');
        if (sep == std::string::npos) {
            int64_t err_code = -ENOENT;
            if (parse_i64_token(reply, err_code) && err_code < 0) return static_cast<int32_t>(err_code);
            return -ENOENT;
        }
        int64_t handle_id = 0, sz = 0;
        if (!parse_i64_token(std::string_view(reply).substr(0, sep), handle_id) ||
            !parse_i64_token(std::string_view(reply).substr(sep + 1), sz) ||
            handle_id <= 0 || sz < 0) {
            return -EIO;
        }
        auto file = std::make_unique<HostVfsFile>();
        file->host = host;
        file->delegate_handle = handle_id;
        file->size = static_cast<uint64_t>(sz);
        out_handle->opaque = file.release();
        return 0;
    }

    CheckedPath resolved;
    bool from_overlay = false;
    const int32_t rc = resolve_read_path(*host, rel, resolved, from_overlay);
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
    out_handle->opaque = file.release();
    return 0;
}

int64_t vfs_file_read(void*, UrgalVfsFileHandle handle, uint8_t* dst, size_t len) {
    auto* f = static_cast<HostVfsFile*>(handle.opaque);
    if (!f || (!f->fp && f->delegate_handle <= 0)) return -EBADF;
    if (len == 0) return 0;
    if (!dst) return -EINVAL;

    constexpr size_t kMaxI64 = static_cast<size_t>(std::numeric_limits<int64_t>::max());
    if (f->pos > f->size) return -EIO;
    const auto req = static_cast<size_t>(std::min<uint64_t>(std::min(len, kMaxI64), f->size - f->pos));
    if (req == 0) return 0;
    if (f->delegate_handle > 0) {
        if (!has_vfs_delegate(f->host)) return -EIO;
        GdVariant args[2], res;
        args[0].set_int(f->delegate_handle);
        args[1].set_int(static_cast<int64_t>(req));
        if (!call_object_method(*f->host->vfs_delegate, "vfs_read", args, 2, res) || !res.is_bytes()) {
            return -EIO;
        }
        auto bytes = res.as_bytes();
        const size_t got = std::min(bytes.size(), req);
        if (got > 0) std::memcpy(dst, bytes.data(), got);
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

int64_t vfs_file_seek(void*, UrgalVfsFileHandle handle, int64_t offset, uint32_t origin) {
    auto* f = static_cast<HostVfsFile*>(handle.opaque);
    if (!f || (!f->fp && f->delegate_handle <= 0)) return -EBADF;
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

    if (f->delegate_handle > 0) {
        if (!has_vfs_delegate(f->host)) return -EIO;
        GdVariant args[2], res;
        args[0].set_int(f->delegate_handle);
        args[1].set_int(next);
        if (!call_object_method(*f->host->vfs_delegate, "vfs_seek", args, 2, res) || !res.is_int()) {
            return -EIO;
        }
        const int64_t actual = res.as_int();
        if (actual < 0 || actual != next) return -EIO;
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

void vfs_file_close(void*, UrgalVfsFileHandle handle) {
    delete static_cast<HostVfsFile*>(handle.opaque);
}

int32_t vfs_read_all(void* ctx, const char* path_utf8, UrgalVfsAllocCb alloc_cb, void* cb_user) {
    if (!ctx || !path_utf8 || !alloc_cb) return -EINVAL;
    UrgalVfsFileHandle handle{nullptr};
    int32_t rc = vfs_open_read(ctx, path_utf8, &handle);
    if (rc != 0) return rc;

    ScopeGuard close_file([&] { vfs_file_close(ctx, handle); });
    const auto* f = static_cast<const HostVfsFile*>(handle.opaque);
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
    CheckedPath dst;
    const int32_t rc = resolve_writable_path(host, path_utf8, false, false, dst);
    if (rc != 0) return rc;
    if (!fs::is_directory(dst.status)) return -ENOTDIR;
    std::error_code ec;
    const auto count = fs::remove_all(dst.path, ec);
    return ec ? map_fs_error(ec) : count > 0 ? 0 : -ENOENT;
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
    host->vfs = UrgalVfsV1{};
    host->vfs.abi_version = URGAL_VFS_ABI_VERSION_1;
    host->vfs.struct_size = static_cast<uint32_t>(sizeof(UrgalVfsV1));
    host->vfs.ctx = host;
    host->vfs.stat = CAbi<vfs_stat>::call;
    host->vfs.read_dir = CAbi<vfs_read_dir>::call;
    host->vfs.open_read = CAbi<vfs_open_read>::call;
    host->vfs.file_read = CAbi<vfs_file_read>::call;
    host->vfs.file_seek = CAbi<vfs_file_seek>::call;
    host->vfs.file_close = CAbi<vfs_file_close>::call;
    host->vfs.read_all = CAbi<vfs_read_all>::call;
    host->vfs.read_archive_entry = nullptr;
    host->vfs.write_all = CAbi<vfs_write_all>::call;
    host->vfs.create_dir_all = CAbi<vfs_create_dir_all>::call;
    host->vfs.remove_file = CAbi<vfs_remove_file>::call;
    host->vfs.remove_dir_all = CAbi<vfs_remove_dir_all>::call;
    host->vfs.canonicalize = CAbi<vfs_canonicalize>::call;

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
