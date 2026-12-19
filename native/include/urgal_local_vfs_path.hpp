#ifndef URGAL_LOCAL_VFS_PATH_HPP
#define URGAL_LOCAL_VFS_PATH_HPP

#include <cerrno>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <string>
#include <string_view>
#include <system_error>
#include <utility>

#if defined(_WIN32)
# ifndef NOMINMAX
#  define NOMINMAX
# endif
# include <windows.h>
#endif

// Policy for physical paths (not Godot virtual or Android document URIs).
namespace urgal::local_vfs {
namespace fs = std::filesystem;

constexpr size_t kMaxPathBytes = 32768;
constexpr size_t kMaxPathComponents = 128;

struct CheckedPath {
    fs::path path;
    fs::file_status status;
};

inline fs::path from_utf8(std::string_view raw) {
    std::u8string bytes(raw.size(), u8'\0');
    if (!raw.empty()) std::memcpy(bytes.data(), raw.data(), raw.size());
    return fs::path(bytes);
}

inline std::string to_utf8(const fs::path& path) {
    auto utf8 = path.u8string();
    return std::string(reinterpret_cast<const char*>(utf8.data()), utf8.size());
}

inline int32_t map_fs_error(const std::error_code& ec) noexcept {
    if (!ec) return 0;
    if (ec == std::errc::no_such_file_or_directory) return -ENOENT;
    if (ec == std::errc::not_a_directory) return -ENOTDIR;
    if (ec == std::errc::is_a_directory) return -EISDIR;
    if (ec == std::errc::permission_denied) return -EACCES;
    if (ec == std::errc::too_many_symbolic_link_levels) return -ELOOP;
    if (ec == std::errc::filename_too_long) return -ENAMETOOLONG;
    if (ec == std::errc::no_space_on_device) return -ENOSPC;
    if (ec == std::errc::read_only_file_system) return -EROFS;
    if (ec == std::errc::directory_not_empty) return -ENOTEMPTY;
    if (ec == std::errc::cross_device_link) return -EXDEV;
    return -EIO;
}

inline bool safe_segment(std::string_view name) {
    if (name.empty() || name == "." || name == ".." ||
        name.find_first_of("/\\:") != std::string_view::npos ||
        name.find('\0') != std::string_view::npos)
        return false;
#if defined(_WIN32)
    // Win32 interprets these as devices/aliases, not ordinary named children.
    if (name.back() == '.' || name.back() == ' ' ||
        name.find_first_of("<>\"|?*") != std::string_view::npos)
        return false;
    for (unsigned char c : name) {
        if (c < 32) return false;
    }
    std::string_view stem = name.substr(0, name.find('.'));
    while (!stem.empty() && stem.back() == ' ') stem.remove_suffix(1);
    if (!stem.empty() && stem.size() <= 5) {
        std::string upper(stem);
        for (auto& c : upper) {
            if (c >= 'a' && c <= 'z') c = static_cast<char>(c - 'a' + 'A');
        }
        if (upper == "CON" || upper == "PRN" || upper == "AUX" || upper == "NUL")
            return false;
        if (upper.starts_with("COM") || upper.starts_with("LPT")) {
            auto suffix = std::string_view(upper).substr(3);
            if ((suffix.size() == 1 && suffix[0] >= '1' && suffix[0] <= '9') ||
                suffix == "\xc2\xb9" || suffix == "\xc2\xb2" || suffix == "\xc2\xb3")
                return false;
        }
    }
#endif
    return true;
}

inline bool sanitize_relative_path(std::string_view raw, std::string& rel, bool allow_empty) {
    rel.clear();
    if (raw.empty()) return allow_empty;
    if (raw.size() > kMaxPathBytes || raw.front() == '/' || raw.front() == '\\') return false;
    std::string normalized(raw);
    for (auto& c : normalized) {
        if (c == '\\') c = '/';
    }
    while (allow_empty && !normalized.empty() && normalized.back() == '/') normalized.pop_back();
    if (normalized.empty() || normalized.back() == '/') return false;
    std::string_view rest = normalized;
    for (size_t count = 1;; ++count) {
        const auto slash = rest.find('/');
        if (count > kMaxPathComponents || !safe_segment(rest.substr(0, slash))) return false;
        if (slash == std::string_view::npos) break;
        rest.remove_prefix(slash + 1);
    }
    rel = std::move(normalized);
    return true;
}

inline int32_t inspect_no_link(const fs::path& path, fs::file_status& status) {
    std::error_code ec;
    status = fs::symlink_status(path, ec);
    if (ec == std::errc::no_such_file_or_directory || status.type() == fs::file_type::not_found) {
        status = fs::file_status(fs::file_type::not_found);
        return 0;
    }
    if (ec) return map_fs_error(ec);
    if (fs::is_symlink(status)) return -ELOOP;
#if defined(_WIN32)
    // A directory junction/other reparse point is not reliably reported
    // as file_type::symlink by every Windows standard library.
    const DWORD attrs = GetFileAttributesW(path.c_str());
    if (attrs == INVALID_FILE_ATTRIBUTES)
        return map_fs_error(std::error_code(static_cast<int>(GetLastError()), std::system_category()));
    if ((attrs & FILE_ATTRIBUTE_REPARSE_POINT) != 0) return -ELOOP;
#endif
    if (!fs::is_regular_file(status) && !fs::is_directory(status)) return -EACCES;
    return 0;
}

inline bool within(const fs::path& root, const fs::path& child, bool allow_equal) {
    auto it = child.begin();
    for (const auto& component : root) {
        if (component.empty()) continue;
        if (it == child.end() || *it++ != component) return false;
    }
    while (it != child.end() && it->empty()) ++it;
    return allow_equal || it != child.end();
}

inline int32_t canonical_checked(const fs::path& path, const fs::file_status& status, fs::path& out) {
    std::error_code ec;
    out = fs::exists(status) ? fs::canonical(path, ec) : fs::weakly_canonical(path, ec);
    if (ec) return map_fs_error(ec);
    return !out.empty() && out.is_absolute() ? 0 : -EINVAL;
}

inline int32_t walk_from(const fs::path& start, fs::file_status status, const fs::path& tail,
                         bool allow_missing, CheckedPath& out) {
    auto path = start;
    size_t count = 0;
    for (const auto& part : tail) {
        if (part.empty()) continue; // trailing directory separator
        if (++count > kMaxPathComponents || !safe_segment(to_utf8(part))) return -EINVAL;
        if (fs::exists(status) && !fs::is_directory(status)) return -ENOTDIR;
        path /= part;
        if (fs::exists(status)) {
            const int32_t rc = inspect_no_link(path, status);
            if (rc != 0) return rc;
        }
        if (!fs::exists(status) && !allow_missing) return -ENOENT;
    }
    out.status = status;
    return canonical_checked(path, status, out.path);
}

inline int32_t checked_absolute(std::string_view raw, bool allow_missing, CheckedPath& out) {
    if (raw.empty() || raw.size() > kMaxPathBytes || raw.find('\0') != std::string_view::npos)
        return -EINVAL;
    const auto path = from_utf8(raw);
    if (!path.is_absolute()) return -EINVAL;
#if defined(_WIN32)
    const auto name = path.root_name().native();
    if (name == L"\\\\?" || name == L"\\\\.") return -EINVAL;
#endif
    const auto volume = path.root_path();
    fs::file_status status;
    const int32_t rc = inspect_no_link(volume, status);
    if (rc != 0) return rc;
    if (!fs::is_directory(status)) return -ENOENT;
    return walk_from(volume, status, path.relative_path(), allow_missing, out);
}

// Sequential no-link checks plus final component-wise canonical containment.
// This checks paths, not tied directory descriptors; the platform may still
// change the tree between validation and a later filesystem call.
inline int32_t checked_child(const std::string& root, const std::string& normalized_rel,
                             bool allow_missing_root, bool allow_missing_child, CheckedPath& out) {
    CheckedPath base;
    const int32_t rc = checked_absolute(root, allow_missing_root, base);
    if (rc != 0) return rc;
    if (fs::exists(base.status) && !fs::is_directory(base.status)) return -ENOTDIR;
    if (normalized_rel.empty()) {
        out = std::move(base);
        return 0;
    }
    const auto tail = from_utf8(normalized_rel);
    if (tail.has_root_path()) return -EINVAL;
    const int32_t child_rc = walk_from(base.path, base.status, tail, allow_missing_child, out);
    if (child_rc != 0) return child_rc;
    return within(base.path, out.path, false) ? 0 : -EACCES;
}

inline std::FILE* open_read_file(const fs::path& path) {
#if defined(_WIN32)
    return _wfopen(path.c_str(), L"rb");
#else
    return std::fopen(path.c_str(), "rb");
#endif
}

} // namespace urgal::local_vfs
#endif
