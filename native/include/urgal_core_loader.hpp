#ifndef URGAL_CORE_LOADER_HPP
#define URGAL_CORE_LOADER_HPP

#include <cstddef>
#include <string>
#include <string_view>
#include <vector>

#include "urgal_core_api.h"

namespace urgal {

struct CoreLoadResult {
    const UrgalCoreApiV1* api = nullptr;
    std::string resolved_path;
    std::string error;
    bool from_cache = false;

    bool ok() const noexcept {
        return api != nullptr && error.empty();
    }
};

/**
 * Cross-platform selective on-demand engine core loader.
 *
 * - Uses dlopen(..., RTLD_NOW | RTLD_LOCAL) on POSIX/Linux/Android/macOS and
 *   LoadLibraryExW on Windows to guarantee symbol isolation between co-loaded
 *   engine cores.
 * - Maintains a thread-safe process-lifetime cache and intentionally never
 *   calls dlclose/FreeLibrary on validated cores (Rust cdylib cores hold TLS,
 *   OnceLock, and allocator state that cannot be safely unloaded).
 * - Strictly validates URGAL_CORE_ABI_VERSION_1, struct_size, and required
 *   function pointers before caching or returning any core API table.
 */
class UrgalCoreLoader {
public:
    static UrgalCoreLoader& instance();

    /**
     * Load (or retrieve from the process-lifetime cache) an engine core shared
     * library by explicit filesystem path.
     */
    CoreLoadResult load(const std::string& library_path);

    /**
     * Search `search_dirs` in order for `platform_library_filename(base_name)`
     * and load the first existing candidate.
     */
    CoreLoadResult load_from_search_paths(
        std::string_view base_name,
        const std::vector<std::string>& search_dirs
    );

    /**
     * Returns true if `library_path` (after path normalization) is already in
     * the process-lifetime cache.
     */
    bool is_loaded(const std::string& library_path) const;

    /**
     * Number of validated cores currently held in the process-lifetime cache.
     */
    std::size_t cached_count() const;

    /**
     * Returns the platform-conventional shared library filename for `base_name`
     * (e.g. "urgal_siglus_core" -> "liburgal_siglus_core.so" on Linux/Android,
     * "liburgal_siglus_core.dylib" on macOS, "urgal_siglus_core.dll" on Windows).
     */
    static std::string platform_library_filename(std::string_view base_name);

    UrgalCoreLoader(const UrgalCoreLoader&) = delete;
    UrgalCoreLoader& operator=(const UrgalCoreLoader&) = delete;

private:
    UrgalCoreLoader() = default;
    ~UrgalCoreLoader() = default;
};

} // namespace urgal

#endif // URGAL_CORE_LOADER_HPP
