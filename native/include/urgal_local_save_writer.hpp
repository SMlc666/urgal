#ifndef URGAL_LOCAL_SAVE_WRITER_HPP
#define URGAL_LOCAL_SAVE_WRITER_HPP

#include "urgal_local_owned_read.hpp"

#if !defined(_WIN32)
# include <sys/file.h>
#endif

namespace urgal::local_vfs {

// Cross-process lease for a pre-existing exact local save directory.
// POSIX locks its opened directory (no reserved file to replace). Win32
// uses one atomically created kernel mutex namespace entry keyed by the
// opened directory's volume/file identity, not a path alias. Keeping only
// its handle alive provides a non-recursive claim until normal destruction
// or process exit; a second CreateMutex, even on the same thread, is busy.
// No content is read or written. Uncooperative programs and
// network-distributed writers are not covered.
class NativeSaveWriter {
public:
    NativeSaveWriter() = default;
    NativeSaveWriter(const NativeSaveWriter&) = delete;
    NativeSaveWriter& operator=(const NativeSaveWriter&) = delete;
    ~NativeSaveWriter() noexcept { reset(); }

    bool active() const noexcept {
#if defined(_WIN32)
        return mutex_ != nullptr;
#else
        return fd_ >= 0;
#endif
    }

    void reset() noexcept {
#if defined(_WIN32)
        if (mutex_) CloseHandle(std::exchange(mutex_, nullptr));
        if (directory_ != INVALID_HANDLE_VALUE)
            CloseHandle(std::exchange(directory_, INVALID_HANDLE_VALUE));
#else
        if (fd_ >= 0) ::close(std::exchange(fd_, -1));
#endif
    }

    int32_t acquire(const std::string& root) {
        if (active()) return -EBUSY;
        CheckedPath resolved;
        const auto rc = checked_absolute(root, false, resolved);
        if (rc != 0) return rc;
        if (!fs::is_directory(resolved.status)) return -ENOTDIR;
        const auto expected = from_utf8(root);
#if defined(_WIN32)
        OwnedNativeRead directory;
        directory.handle = CreateFileW(expected.c_str(), FILE_READ_ATTRIBUTES,
            FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
            OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
        if (directory.empty()) return -EACCES;
        BY_HANDLE_FILE_INFORMATION info{};
        if (GetFileType(directory.handle) != FILE_TYPE_DISK ||
            !GetFileInformationByHandle(directory.handle, &info) ||
            (info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) == 0 ||
            (info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) != 0 ||
            same_opened_path(directory.handle, expected) != 0 ||
            (info.nFileIndexHigh == 0 && info.nFileIndexLow == 0)) return -EACCES;
        std::wstring volume(kMaxPathBytes, L'\0');
        if (!GetVolumePathNameW(expected.c_str(), volume.data(), static_cast<DWORD>(volume.size())))
            return URGAL_VFS_SAVE_WRITER_UNSUPPORTED;
        const auto drive = GetDriveTypeW(volume.c_str());
        if (drive != DRIVE_FIXED && drive != DRIVE_REMOVABLE)
            return URGAL_VFS_SAVE_WRITER_UNSUPPORTED;
        const std::wstring name = L"Global\\UrgalSaveWriterV1-" +
            std::to_wstring(info.dwVolumeSerialNumber) + L"-" +
            std::to_wstring(info.nFileIndexHigh) + L"-" + std::to_wstring(info.nFileIndexLow);
        // Claim atomically by creation, never wait on a recursive
        // thread-owned mutex and never retain an abandoned lock.
        SetLastError(ERROR_SUCCESS);
        const HANDLE mutex = CreateMutexW(nullptr, FALSE, name.c_str());
        const DWORD result = GetLastError();
        if (!mutex) return -EACCES;
        if (result == ERROR_ALREADY_EXISTS) {
            CloseHandle(mutex);
            return URGAL_VFS_SAVE_WRITER_BUSY;
        }
        directory_ = std::exchange(directory.handle, INVALID_HANDLE_VALUE);
        mutex_ = mutex;
#else
        OwnedNativeRead directory;
        const auto opened = open_owned_directory(expected, directory);
        if (opened != 0) return opened;
        if (::flock(directory.fd, LOCK_EX | LOCK_NB) != 0) {
            if (errno == EWOULDBLOCK || errno == EAGAIN) return URGAL_VFS_SAVE_WRITER_BUSY;
            return last_errno();
        }
        fd_ = std::exchange(directory.fd, -1);
#endif
        return 0;
    }

private:
#if defined(_WIN32)
    HANDLE directory_ = INVALID_HANDLE_VALUE;
    HANDLE mutex_ = nullptr;
#else
    int fd_ = -1;
#endif
};

} // namespace urgal::local_vfs
#endif
