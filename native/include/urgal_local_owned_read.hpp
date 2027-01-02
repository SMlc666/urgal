#ifndef URGAL_LOCAL_OWNED_READ_HPP
#define URGAL_LOCAL_OWNED_READ_HPP

#include "urgal_local_file_io.hpp"
#include "urgal_vfs_api.h"

#include <limits>

namespace urgal::local_vfs {

// A resource-only OS handle. Ownership is independent of the VFS client and
// its provider. No host-owned token or Godot object crosses the thread boundary.
struct OwnedNativeRead {
#if defined(_WIN32)
    HANDLE handle = INVALID_HANDLE_VALUE;
#else
    int fd = -1;
#endif
    uint64_t size = 0;

    OwnedNativeRead() = default;
    OwnedNativeRead(const OwnedNativeRead&) = delete;
    OwnedNativeRead& operator=(const OwnedNativeRead&) = delete;
    ~OwnedNativeRead() noexcept {
#if defined(_WIN32)
        if (handle != INVALID_HANDLE_VALUE) CloseHandle(handle);
#else
        if (fd >= 0) ::close(fd);
#endif
    }

    bool empty() const noexcept {
#if defined(_WIN32)
        return handle == INVALID_HANDLE_VALUE;
#else
        return fd < 0;
#endif
    }

    void transfer(UrgalVfsOwnedReadV1& out) noexcept {
        out.size_bytes = size;
#if defined(_WIN32)
        out.handle_kind = URGAL_VFS_NATIVE_HANDLE_WIN32;
        out.native_handle = reinterpret_cast<uintptr_t>(std::exchange(handle, INVALID_HANDLE_VALUE));
#else
        out.handle_kind = URGAL_VFS_NATIVE_HANDLE_POSIX_FD;
        out.native_handle = static_cast<uintptr_t>(std::exchange(fd, -1));
#endif
    }
};

#if defined(_WIN32)
inline int32_t same_opened_path(HANDLE file, const fs::path& expected) {
    constexpr DWORD flags = FILE_NAME_NORMALIZED | VOLUME_NAME_DOS;
    const DWORD needed = GetFinalPathNameByHandleW(file, nullptr, 0, flags);
    if (!needed || needed > kMaxPathBytes) return -EACCES;
    std::wstring actual(needed, L'\0');
    const DWORD got = GetFinalPathNameByHandleW(file, actual.data(), needed, flags);
    if (!got || got >= needed) return -EACCES;
    actual.resize(got);
    const std::wstring extended_unc = L"\\\\?\\UNC\\";
    const std::wstring extended = L"\\\\?\\";
    if (actual.starts_with(extended_unc)) {
        actual = L"\\\\" + actual.substr(extended_unc.size());
    } else if (actual.starts_with(extended)) {
        actual.erase(0, extended.size());
    } else {
        return -EACCES;
    }
    // Compare the opened descriptor's actual path to the original requested
    // lexical path, not merely a previously canonicalized path that may have
    // followed a newly substituted reparse point during a race.
    return fs::path(actual).lexically_normal() == expected.lexically_normal() ? 0 : -EACCES;
}
#endif

#if !defined(_WIN32)
// This borrows a Java PFD's fd during the owner callback. The Java original
// remains strongly retained until this independent native descriptor is
// ready. Never let the worker retain or close the Java object.
inline int32_t duplicate_borrowed_resource(int fd, uint64_t expected_size, OwnedNativeRead& out) {
    if (!out.empty() || fd < 0) return -EINVAL;
    if (!std::in_range<int64_t>(expected_size)) return -EOVERFLOW;
    OwnedNativeRead own;
    own.fd = ::fcntl(fd, F_DUPFD_CLOEXEC, 0);
    if (own.fd < 0) return last_errno();
    struct stat info{};
    if (::fstat(own.fd, &info) != 0) return last_errno();
    const auto mode = ::fcntl(own.fd, F_GETFL);
    if (mode < 0) return last_errno();
    if (!S_ISREG(info.st_mode) || (mode & O_ACCMODE) != O_RDONLY) return URGAL_VFS_OWNED_READ_UNSUPPORTED;
    if (info.st_size < 0 || !std::in_range<int64_t>(info.st_size)) return -EOVERFLOW;
    if (static_cast<uint64_t>(info.st_size) != expected_size) return -EIO;
    // Dup shares the file-description offset. The Java lease must not use
    // it after this point; prove seekability and return the worker at zero.
    if (::lseek(own.fd, 1, SEEK_SET) != 1 || ::lseek(own.fd, 0, SEEK_SET) != 0)
        return URGAL_VFS_OWNED_READ_UNSUPPORTED;
    out.size = expected_size;
    out.fd = std::exchange(own.fd, -1);
    return 0;
}

inline int32_t open_owned_directory(const fs::path& expected, OwnedNativeRead& out) {
    if (!out.empty() || !expected.is_absolute()) return -EINVAL;
    OwnedNativeRead directory;
    // Linux/Android app-private roots can have search-only ancestors (for
    // example /data). Opening each ancestor O_RDONLY unnecessarily requires
    // permission to list it. O_PATH retains a verified directory reference
    // for openat without adding a read requirement. No symlink is followed.
#if defined(__linux__) && defined(O_PATH)
    constexpr int walk_flags = O_PATH | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC;
#else
    constexpr int walk_flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC;
#endif
    directory.fd = ::open(expected.root_path().c_str(), walk_flags);
    if (directory.fd < 0) return last_errno();
    size_t depth = 0;
    for (const auto& part : expected.relative_path()) {
        if (part.empty()) continue;
        if (++depth > 2 * kMaxPathComponents || !safe_segment(to_utf8(part))) return -EINVAL;
        const int next = ::openat(directory.fd, part.c_str(), walk_flags);
        if (next < 0) return last_errno();
        ::close(std::exchange(directory.fd, next));
    }
#if defined(__linux__) && defined(O_PATH)
    // Callers include the exclusive save-writer flock, which needs an actual
    // opened directory rather than an O_PATH handle. Reopen "." relative to
    // the final verified descriptor, not through the original pathname.
    const int final_fd = ::openat(directory.fd, ".", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (final_fd < 0) return last_errno();
    ::close(std::exchange(directory.fd, final_fd));
#endif
    out.fd = std::exchange(directory.fd, -1);
    return 0;
}
#endif

inline int32_t open_owned_resource(const std::string& root, const std::string& rel,
                                   OwnedNativeRead& out) {
    if (!out.empty()) return -EINVAL;
    CheckedPath resolved;
    const auto rc = checked_child(root, rel, false, false, resolved);
    if (rc != 0) return rc;
    if (!fs::is_regular_file(resolved.status)) return -EISDIR;
    const auto expected = from_utf8(root) / from_utf8(rel);
#if defined(_WIN32)
    HANDLE file = CreateFileW(expected.c_str(), GENERIC_READ,
                              FILE_SHARE_READ | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING,
                              FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
    if (file == INVALID_HANDLE_VALUE)
        return map_fs_error(std::error_code(static_cast<int>(GetLastError()), std::system_category()));
    OwnedNativeRead candidate;
    candidate.handle = file;
    BY_HANDLE_FILE_INFORMATION info{};
    if (GetFileType(file) != FILE_TYPE_DISK || !GetFileInformationByHandle(file, &info))
        return -EACCES;
    if ((info.dwFileAttributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT)) != 0)
        return -ELOOP;
    if (same_opened_path(file, expected) != 0) return -EACCES;
    LARGE_INTEGER length{};
    if (!GetFileSizeEx(file, &length) || length.QuadPart < 0) return -EIO;
    out.size = static_cast<uint64_t>(length.QuadPart);
    out.handle = std::exchange(candidate.handle, INVALID_HANDLE_VALUE);
#else
    // Descriptor-relative traversal of the original authorized lexical path.
    // Every ancestor is opened without following links; the final open is
    // nonblocking until fstat proves it is a regular file (not a FIFO/device).
    // A rename after opening cannot retarget the acquired descriptor.
    OwnedNativeRead dir;
    const auto parent = open_owned_directory(expected.parent_path(), dir);
    if (parent != 0) return parent;
    if (!safe_segment(to_utf8(expected.filename()))) return -EINVAL;
    OwnedNativeRead candidate;
    candidate.fd = ::openat(dir.fd, expected.filename().c_str(),
                            O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK);
    if (candidate.fd < 0) return last_errno();
    struct stat info{};
    if (::fstat(candidate.fd, &info) != 0) return last_errno();
    if (!S_ISREG(info.st_mode)) return -EACCES;
    if (info.st_size < 0 || !std::in_range<int64_t>(info.st_size)) return -EOVERFLOW;
    out.size = static_cast<uint64_t>(info.st_size);
    out.fd = std::exchange(candidate.fd, -1);
#endif
    return 0;
}

} // namespace urgal::local_vfs
#endif
