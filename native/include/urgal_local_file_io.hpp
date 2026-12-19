#ifndef URGAL_LOCAL_FILE_IO_HPP
#define URGAL_LOCAL_FILE_IO_HPP

#include "urgal_local_vfs_path.hpp"

#include <algorithm>
#include <atomic>
#include <cstdint>
#include <fcntl.h>
#include <sys/stat.h>
#if defined(_WIN32)
# include <io.h>
#else
# include <unistd.h>
#endif

namespace urgal::local_vfs {

inline int32_t last_errno() noexcept { return errno > 0 ? -errno : -EIO; }

// One rename; no removal of the destination and no cross-volume copy.
// The caller validates scope and owns and flushes the staged file.
inline int32_t replace_same_filesystem(const fs::path& stage, const fs::path& target) {
    if (stage == target) return -EINVAL;
#if defined(_WIN32)
    if (MoveFileExW(stage.c_str(), target.c_str(),
                    MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH) != 0) return 0;
    return map_fs_error(std::error_code(static_cast<int>(GetLastError()), std::system_category()));
#else
    std::error_code ec;
    fs::rename(stage, target, ec);
    return map_fs_error(ec);
#endif
}

inline int32_t replace_sibling(const fs::path& stage, const fs::path& target) {
    if (stage.parent_path() != target.parent_path()) return -EXDEV;
    return replace_same_filesystem(stage, target);
}

// Numbered and system saves reserve an exclusive direct child directory
// before using Godot FileAccess. Keep the same directory-only policy for
// normal callers, allowing only this precise scoped staging layout.
inline bool valid_save_staging_source(const fs::path& stage, const fs::path& target) {
    const auto staged_parent = stage.parent_path();
    const auto target_parent = target.parent_path();
    if (staged_parent == target_parent) return true;
    constexpr std::string_view stage_prefix = ".urgal-save-";
    const auto name = to_utf8(staged_parent.filename());
    return staged_parent.parent_path() == target_parent &&
           (name.size() > stage_prefix.size()) && name.starts_with(stage_prefix) &&
           to_utf8(stage.filename()) == "payload.tmp";
}

inline int close_stage_fd(int fd) noexcept {
#if defined(_WIN32)
    return _close(fd);
#else
    return ::close(fd);
#endif
}

struct StagedFile {
    fs::path path;
    int fd = -1;
    bool published = false;

    StagedFile() = default;
    StagedFile(const StagedFile&) = delete;
    StagedFile& operator=(const StagedFile&) = delete;
    ~StagedFile() noexcept {
        if (fd >= 0) close_stage_fd(fd);
        if (!published && !path.empty()) {
            try {
                std::error_code ignored;
                fs::remove(path, ignored);
            } catch (...) {}
        }
    }
};

inline int32_t write_file_atomic(const fs::path& target, const uint8_t* data, size_t len) {
    if (len > 0 && !data) return -EINVAL;
    StagedFile stage;
    static std::atomic<uint64_t> sequence{0};
#if defined(_WIN32)
    const auto pid = GetCurrentProcessId();
#else
    const auto pid = ::getpid();
#endif
    const auto parent = target.parent_path();
    const auto prefix = ".urgal-save-stage-" + std::to_string(pid) + "-";
    for (int attempt = 0; attempt < 64; ++attempt) {
        auto candidate = parent / (prefix + std::to_string(sequence.fetch_add(1, std::memory_order_relaxed)) + ".tmp");
#if defined(_WIN32)
        const int fd = _wopen(candidate.c_str(), _O_WRONLY | _O_CREAT | _O_EXCL | _O_BINARY | _O_NOINHERIT,
                              _S_IREAD | _S_IWRITE);
#else
        const int fd = ::open(candidate.c_str(), O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, S_IRUSR | S_IWUSR);
#endif
        if (fd >= 0) {
            stage.fd = fd;
            stage.path = std::move(candidate);
            break;
        }
        if (errno != EEXIST) return last_errno();
    }
    if (stage.fd < 0) return -EEXIST;

    size_t done = 0;
    while (done < len) {
        const auto count = static_cast<unsigned int>(std::min<size_t>(len - done, 1024 * 1024));
#if defined(_WIN32)
        const auto got = _write(stage.fd, data + done, count);
#else
        const auto got = ::write(stage.fd, data + done, count);
#endif
        if (got < 0) {
            if (errno == EINTR) continue;
            return last_errno();
        }
        if (got == 0) return -EIO;
        done += static_cast<size_t>(got);
    }
    int synced = -1;
    do {
#if defined(_WIN32)
        synced = _commit(stage.fd);
#else
        synced = fsync(stage.fd);
#endif
    } while (synced < 0 && errno == EINTR);
    if (synced < 0) return last_errno();
    if (close_stage_fd(std::exchange(stage.fd, -1)) != 0) return last_errno();

    const int32_t rc = replace_sibling(stage.path, target);
    stage.published = rc == 0;
    return rc;
}

} // namespace urgal::local_vfs
#endif
