#ifndef URGAL_CORE_LOADER_HPP
#define URGAL_CORE_LOADER_HPP

#include <cstddef>
#include <string>
#include <string_view>
#include <vector>

#include "urgal_core_api.h"

namespace urgal {

struct CoreLoadResult {
    // Borrowed from a successfully published V1 module. Destroying this
    // result or a core instance does not invalidate the API or its metadata.
    const UrgalCoreApiV1* api = nullptr;
    std::string resolved_path;
    std::string error;
    bool from_cache = false;
    const UrgalHostInteractionApiV1* host_interaction = nullptr;
    const UrgalHostBitmapWorkApiV1* host_bitmap_work = nullptr;

    bool ok() const noexcept {
        return api != nullptr && error.empty();
    }
};

/** A known optional tail, never read from an old or incomplete V1 table. */
inline const UrgalCoreInputObservationApiV1* input_observation_api(const UrgalCoreApiV1* api) noexcept {
    if (!api || api->abi_version != URGAL_CORE_ABI_VERSION_1 ||
        api->struct_size < sizeof(UrgalCoreInputObservationApiV1)) return nullptr;
    const auto* extended = reinterpret_cast<const UrgalCoreInputObservationApiV1*>(api);
    return extended->observation_version == URGAL_CORE_INPUT_OBSERVATION_VERSION_1 &&
           extended->observation_reserved == 0 && extended->observe_input ? extended : nullptr;
}

/** The second tail retains the entire old optional input observation prefix. */
inline const UrgalCoreSelbtnObservationApiV1* selbtn_observation_api(const UrgalCoreApiV1* api) noexcept {
    if (!input_observation_api(api) ||
        api->struct_size < sizeof(UrgalCoreSelbtnObservationApiV1)) return nullptr;
    const auto* extended = reinterpret_cast<const UrgalCoreSelbtnObservationApiV1*>(api);
    return extended->selbtn_version == URGAL_CORE_SELBTN_OBSERVATION_VERSION_1 &&
           extended->selbtn_reserved == 0 && extended->observe_selbtn ? extended : nullptr;
}

/** The optional GROUP tail does not reinterpret either older wait domain. */
inline const UrgalCoreGroupObservationApiV1* group_observation_api(const UrgalCoreApiV1* api) noexcept {
    if (!selbtn_observation_api(api) ||
        api->struct_size < sizeof(UrgalCoreGroupObservationApiV1)) return nullptr;
    const auto* extended = reinterpret_cast<const UrgalCoreGroupObservationApiV1*>(api);
    return extended->group_version == URGAL_CORE_GROUP_OBSERVATION_VERSION_1 &&
           extended->group_reserved == 0 && extended->observe_group ? extended : nullptr;
}

/** The MWND tail retains every older independent native observation API. */
inline const UrgalCoreMwndObservationApiV1* mwnd_observation_api(const UrgalCoreApiV1* api) noexcept {
    if (!group_observation_api(api) ||
        api->struct_size < sizeof(UrgalCoreMwndObservationApiV1)) return nullptr;
    const auto* extended = reinterpret_cast<const UrgalCoreMwndObservationApiV1*>(api);
    return extended->mwnd_version == URGAL_CORE_MWND_OBSERVATION_VERSION_1 &&
           extended->mwnd_reserved == 0 && extended->observe_mwnd ? extended : nullptr;
}

/**
 * Cross-platform selective on-demand engine core loader.
 *
 * - Uses dlopen(..., RTLD_NOW | RTLD_LOCAL) on POSIX/Linux/Android/macOS and
 *   LoadLibraryExW on Windows to guarantee symbol isolation between co-loaded
 *   engine cores.
 * - Keeps successfully published V1 modules resident. The raw API table and
 *   its pointers are borrowable independently of any instance; V1 has no
 *   module-retirement protocol. See docs/architecture/core-module-lifetime.md.
 * - Bounds resident entries and concurrent reservations. Cache hits still
 *   work at capacity, and failed candidates do not consume a resident slot.
 * - Strictly validates URGAL_CORE_ABI_VERSION_1, struct_size, and required
 *   function pointers before caching or returning any core API table.
 */
class UrgalCoreLoader {
public:
    // Upper bound on direct OS loader references we publish and retain.
    // Different normalized paths count separately, even if the OS deduplicates.
    static constexpr std::size_t kMaxResidentCoreKeys = 16;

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
     * In-flight loads reserve capacity but are not included in this count.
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
