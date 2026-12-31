#include "urgal_core_loader.hpp"

#include <condition_variable>
#include <cstring>
#include <filesystem>
#include <limits>
#include <memory>
#include <mutex>
#include <sstream>
#include <thread>
#include <unordered_map>

#if defined(_WIN32)
#  ifndef WIN32_LEAN_AND_MEAN
#    define WIN32_LEAN_AND_MEAN
#  endif
#  include <windows.h>
#else
#  include <dlfcn.h>
#endif

namespace urgal {

namespace {

constexpr std::size_t kMaxCorePathBytes = 32768;

struct CoreEntry {
    void* resident_handle = nullptr;
    const UrgalCoreApiV1* api = nullptr;
    const UrgalHostInteractionApiV1* host_interaction = nullptr;
    const UrgalHostBitmapWorkApiV1* host_bitmap_work = nullptr;
    std::thread::id loading_thread;
};

struct LoaderState {
    mutable std::mutex mutex;
    std::condition_variable cv;
    // A null API is a reservation. Size bounds native opens in flight as
    // well as published entries. Dropping metadata at process teardown
    // does not close a resident module.
    std::unordered_map<std::string, CoreEntry> entries;
    std::size_t resident_count = 0;
};

LoaderState& global_state() {
    static LoaderState state;
    return state;
}

bool has_embedded_nul(std::string_view value) noexcept {
    return value.find('\0') != std::string_view::npos;
}

bool is_bare_library_name(std::string_view raw_path) noexcept {
    return raw_path.find_first_of("/\\:") == std::string_view::npos;
}

bool is_valid_base_name(std::string_view base_name) noexcept {
    if (base_name.empty()) return false;
    if (has_embedded_nul(base_name)) return false;
    if (base_name.find_first_of("/\\:") != std::string_view::npos) return false;
    if (base_name == "." || base_name.find("..") != std::string_view::npos) return false;
    return true;
}

// The Godot bridge and LoadLibraryExW use UTF-8 at this boundary.
// Keep Windows filesystem probing out of the current ANSI code page.
std::filesystem::path path_from_utf8(std::string_view value) {
#if defined(_WIN32)
    return std::filesystem::path(std::u8string(value.begin(), value.end()));
#else
    return std::filesystem::path(value);
#endif
}

std::string path_to_utf8(const std::filesystem::path& path) {
#if defined(_WIN32)
    const auto text = path.u8string();
    return std::string(reinterpret_cast<const char*>(text.data()), text.size());
#else
    return path.string();
#endif
}

std::string normalize_cache_key(const std::string& raw_path) try {
    // Preserve bare sonames / DLL names (no path separators or drive colons)
    // so the OS dynamic linker performs its standard search without prepending CWD.
    if (is_bare_library_name(raw_path)) {
        return raw_path;
    }

    std::error_code ec;
    auto p = path_from_utf8(raw_path);
    auto canon = std::filesystem::canonical(p, ec);
    if (!ec && !canon.empty()) {
        return path_to_utf8(canon);
    }
    ec.clear();
    auto weak = std::filesystem::weakly_canonical(p, ec);
    if (!ec && !weak.empty()) {
        return path_to_utf8(weak);
    }
    return path_to_utf8(p.lexically_normal());
} catch (const std::filesystem::filesystem_error&) {
    return {};
}

#if defined(_WIN32)
std::string format_win32_error(DWORD code) {
    LPSTR buf = nullptr;
    DWORD flags = FORMAT_MESSAGE_ALLOCATE_BUFFER | FORMAT_MESSAGE_FROM_SYSTEM |
                  FORMAT_MESSAGE_IGNORE_INSERTS;
    DWORD len = FormatMessageA(
        flags,
        nullptr,
        code,
        MAKELANGID(LANG_NEUTRAL, SUBLANG_DEFAULT),
        reinterpret_cast<LPSTR>(&buf),
        0,
        nullptr
    );
    std::string msg;
    if (len > 0 && buf != nullptr) {
        msg.assign(buf, len);
        while (!msg.empty() && (msg.back() == '\r' || msg.back() == '\n' || msg.back() == ' ')) {
            msg.pop_back();
        }
    } else {
        std::ostringstream oss;
        oss << "Win32 error " << code;
        msg = oss.str();
    }
    if (buf != nullptr) {
        LocalFree(buf);
    }
    return msg;
}

bool utf8_to_wide(const std::string& utf8, std::wstring& out_wide, std::string& out_err) {
    if (utf8.empty()) {
        out_err = "library path is empty";
        return false;
    }
    if (has_embedded_nul(utf8)) {
        out_err = "library path contains embedded NUL";
        return false;
    }
    if (utf8.size() > static_cast<std::size_t>((std::numeric_limits<int>::max)())) {
        out_err = "library path exceeds maximum Win32 UTF-8 length";
        return false;
    }
    const int utf8_len = static_cast<int>(utf8.size());
    int needed = MultiByteToWideChar(
        CP_UTF8,
        MB_ERR_INVALID_CHARS,
        utf8.data(),
        utf8_len,
        nullptr,
        0
    );
    if (needed <= 0) {
        out_err = "invalid UTF-8 library path: " + format_win32_error(GetLastError());
        return false;
    }
    out_wide.resize(static_cast<std::size_t>(needed));
    int written = MultiByteToWideChar(
        CP_UTF8,
        MB_ERR_INVALID_CHARS,
        utf8.data(),
        utf8_len,
        out_wide.data(),
        needed
    );
    if (written != needed) {
        out_err = "failed to convert library path to UTF-16: " + format_win32_error(GetLastError());
        return false;
    }
    return true;
}

void* open_native_library(const std::string& path, std::string& out_err) {
    std::wstring wide_path;
    if (!utf8_to_wide(path, wide_path, out_err)) {
        return nullptr;
    }
    const DWORD search_flags = is_bare_library_name(path)
        ? LOAD_LIBRARY_SEARCH_DEFAULT_DIRS
        : (LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_DEFAULT_DIRS);
    HMODULE mod = LoadLibraryExW(wide_path.c_str(), nullptr, search_flags);
    if (!mod) {
        out_err = "LoadLibraryExW('" + path + "') failed: " + format_win32_error(GetLastError());
        return nullptr;
    }
    return static_cast<void*>(mod);
}

void close_unpublished_library(void* handle) noexcept {
    if (handle != nullptr) {
        FreeLibrary(static_cast<HMODULE>(handle));
    }
}

UrgalCoreGetApiFn lookup_get_api_symbol(void* handle, const std::string& path, std::string& out_err) {
    FARPROC proc = GetProcAddress(static_cast<HMODULE>(handle), URGAL_CORE_EXPORT_SYMBOL);
    if (!proc) {
        out_err = "library '" + path + "' is missing exported symbol '" +
                  std::string(URGAL_CORE_EXPORT_SYMBOL) + "': " +
                  format_win32_error(GetLastError());
        return nullptr;
    }
    UrgalCoreGetApiFn fn = nullptr;
    static_assert(sizeof(fn) == sizeof(proc), "function pointer size mismatch");
    std::memcpy(&fn, &proc, sizeof(fn));
    return fn;
}
#else
void* open_native_library(const std::string& path, std::string& out_err) {
    // Clear any stale dlerror state before dlopen.
    (void)dlerror();
    void* handle = dlopen(path.c_str(), RTLD_NOW | RTLD_LOCAL);
    if (!handle) {
        const char* err = dlerror();
        out_err = "dlopen('" + path + "', RTLD_NOW | RTLD_LOCAL) failed: " +
                  std::string(err ? err : "unknown dlopen error");
        return nullptr;
    }
    return handle;
}

void close_unpublished_library(void* handle) noexcept {
    // Only unpublished candidates reach this function. The V1 API query
    // does not initialize or publish an instance or any borrower.
    if (handle != nullptr) {
        (void)dlclose(handle);
    }
}

UrgalCoreGetApiFn lookup_get_api_symbol(void* handle, const std::string& path, std::string& out_err) {
    (void)dlerror();
    void* sym = dlsym(handle, URGAL_CORE_EXPORT_SYMBOL);
    const char* err = dlerror();
    if (err != nullptr || sym == nullptr) {
        out_err = "library '" + path + "' is missing exported symbol '" +
                  std::string(URGAL_CORE_EXPORT_SYMBOL) + "'";
        if (err != nullptr) {
            out_err += ": ";
            out_err += err;
        }
        return nullptr;
    }
    UrgalCoreGetApiFn fn = nullptr;
    static_assert(sizeof(fn) == sizeof(sym), "function pointer size mismatch");
    std::memcpy(&fn, &sym, sizeof(fn));
    return fn;
}
#endif

template<typename Getter>
Getter lookup_same_core_getter(void* handle, UrgalCoreGetApiFn base, const char* symbol) {
#if defined(_WIN32)
    (void)base;
    auto sym = GetProcAddress(static_cast<HMODULE>(handle), symbol);
    if (!sym) return nullptr;
    HMODULE owner = nullptr;
    LPCWSTR address = nullptr;
    static_assert(sizeof(address) == sizeof(sym));
    std::memcpy(&address, &sym, sizeof(address));
    if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
                            GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT, address, &owner) ||
        owner != static_cast<HMODULE>(handle)) return nullptr;
#else
    (void)dlerror();
    auto sym = dlsym(handle, symbol);
    if (dlerror() != nullptr) return nullptr;
    // dlsym may also find a dependency's symbol. This capability must come
    // from the module providing the admitted base API, not a co-loaded core.
    void* base_address = nullptr;
    static_assert(sizeof(base_address) == sizeof(base));
    std::memcpy(&base_address, &base, sizeof(base));
    Dl_info a{}, b{};
    if (!sym || !dladdr(base_address,&a) || !dladdr(sym,&b) || a.dli_fbase != b.dli_fbase) return nullptr;
#endif
    if (!sym) return nullptr;
    Getter fn = nullptr;
    static_assert(sizeof(fn) == sizeof(sym));
    std::memcpy(&fn, &sym, sizeof(fn));
    return fn;
}
const UrgalHostInteractionApiV1* lookup_host_interaction(void* handle, UrgalCoreGetApiFn base) {
    auto fn=lookup_same_core_getter<UrgalHostInteractionGetApiFn>(handle,base,URGAL_HOST_INTERACTION_EXPORT_SYMBOL);
    if(!fn)return nullptr;
    const auto* api = fn(URGAL_HOST_INTERACTION_VERSION_1);
    if (!api || api->abi_version != URGAL_HOST_INTERACTION_VERSION_1 ||
        api->struct_size < sizeof(UrgalHostInteractionApiV1) || !api->enable || !api->peek || !api->respond)
        return nullptr;
    return api;
}

const UrgalHostBitmapWorkApiV1* lookup_host_bitmap_work(void* handle,UrgalCoreGetApiFn base) {
    auto fn=lookup_same_core_getter<UrgalHostBitmapWorkGetApiFn>(handle,base,URGAL_HOST_BITMAP_WORK_EXPORT_SYMBOL);
    if(!fn)return nullptr;
    const auto* api=fn(URGAL_HOST_BITMAP_WORK_VERSION_1);
    return api&&api->abi_version==URGAL_HOST_BITMAP_WORK_VERSION_1&&api->struct_size>=sizeof(UrgalHostBitmapWorkApiV1)&&api->enable?api:nullptr;
}

std::string describe_abi_failure(const UrgalCoreApiV1* api, const std::string& path) {
    if (!api) {
        return "library '" + path + "' returned NULL from " +
               std::string(URGAL_CORE_EXPORT_SYMBOL) + "(1)";
    }
    std::ostringstream oss;
    oss << "library '" << path << "' failed UrgalCoreApiV1 validation: ";
    if (api->abi_version != URGAL_CORE_ABI_VERSION_1) {
        oss << "abi_version=" << api->abi_version
            << " (expected " << URGAL_CORE_ABI_VERSION_1 << ")";
        return oss.str();
    }
    if (api->struct_size < sizeof(UrgalCoreApiV1)) {
        oss << "struct_size=" << api->struct_size
            << " (minimum required " << sizeof(UrgalCoreApiV1) << ")";
        return oss.str();
    }
    if (!api->core_name_utf8 || api->core_name_utf8[0] == '\0') {
        oss << "core_name_utf8 is null or empty";
        return oss.str();
    }
    if (!api->create || !api->destroy || !api->step) {
        oss << "missing required lifecycle callbacks (create/destroy/step)";
        return oss.str();
    }
    if (api->supported_render_modes == 0u) {
        oss << "supported_render_modes is 0";
        return oss.str();
    }
    if ((api->supported_render_modes & ~URGAL_RENDER_MODE_KNOWN_MASK) != 0u) {
        oss << "supported_render_modes=0x" << std::hex << api->supported_render_modes
            << " contains unknown bits";
        return oss.str();
    }
    if ((api->supported_render_modes &
         (URGAL_RENDER_MODE_BIT(URGAL_RENDER_MODE_CPU_FRAMEBUFFER) |
          URGAL_RENDER_MODE_BIT(URGAL_RENDER_MODE_HYBRID))) != 0u &&
        (!api->acquire_framebuffer || !api->release_framebuffer)) {
        oss << "declares CPU_FRAMEBUFFER/HYBRID render mode but acquire_framebuffer or release_framebuffer is NULL";
        return oss.str();
    }
    if ((api->supported_render_modes &
         (URGAL_RENDER_MODE_BIT(URGAL_RENDER_MODE_RENDER_IR) |
          URGAL_RENDER_MODE_BIT(URGAL_RENDER_MODE_HYBRID))) != 0u &&
        (!api->acquire_render_ir || !api->release_render_ir || !api->acquire_texture)) {
        oss << "declares RENDER_IR/HYBRID render mode but acquire_render_ir, release_render_ir, or acquire_texture is NULL";
        return oss.str();
    }
    oss << "unknown validation error";
    return oss.str();
}

struct ReservationGuard {
    LoaderState& state;
    const std::string& key;
    bool committed = false;

    ~ReservationGuard() {
        if (!committed) {
            std::lock_guard<std::mutex> lock(state.mutex);
            state.entries.erase(key);
            state.cv.notify_all();
        }
    }
};

} // namespace

UrgalCoreLoader& UrgalCoreLoader::instance() {
    static UrgalCoreLoader loader;
    return loader;
}

CoreLoadResult UrgalCoreLoader::load(const std::string& library_path) {
    CoreLoadResult result;
    if (library_path.empty()) {
        result.error = "cannot load Urgal core: library_path is empty";
        return result;
    }
    if (library_path.size() > kMaxCorePathBytes) {
        result.error = "cannot load Urgal core: library_path exceeds the path size limit";
        return result;
    }
    if (has_embedded_nul(library_path)) {
        result.error = "cannot load Urgal core: library_path contains embedded NUL";
        return result;
    }

    std::string key = normalize_cache_key(library_path);
    if (key.empty() || key.size() > kMaxCorePathBytes) {
        result.error = "cannot load Urgal core: normalized library path is invalid";
        return result;
    }

    LoaderState& state = global_state();
    const auto caller = std::this_thread::get_id();
    CoreEntry* entry = nullptr;

    // Reserve storage before entering the OS loader or core query. Once
    // the API validated, publication requires no allocations. There is no
    // OS loader or core call under the cache mutex.
    {
        std::unique_lock<std::mutex> lock(state.mutex);
        for (;;) {
            auto it = state.entries.find(key);
            if (it != state.entries.end()) {
                if (it->second.api) {
                    result.api = it->second.api;
                    result.host_interaction = it->second.host_interaction;
                    result.host_bitmap_work = it->second.host_bitmap_work;
                    result.resolved_path = it->first;
                    result.from_cache = true;
                    return result;
                }
                if (it->second.loading_thread == caller) {
                    result.error = "cannot load Urgal core: recursive load of a pending library";
                    return result;
                }
                state.cv.wait(lock);
                continue;
            }
            if (state.entries.size() >= kMaxResidentCoreKeys) {
                result.error = state.resident_count == kMaxResidentCoreKeys
                    ? "Urgal core capacity reached; restart before loading another library"
                    : "Urgal core capacity reserved by pending loads; retry when they finish";
                return result;
            }
            // Unordered-map rehash preserves pointers to its elements, and
            // this thread owns the sole reservation which may erase this one.
            entry = &state.entries.try_emplace(key).first->second;
            entry->loading_thread = caller;
            break;
        }
    }
    ReservationGuard reservation{state, key};
    std::string err;
    std::unique_ptr<void, decltype(&close_unpublished_library)> candidate(
        open_native_library(key, err), close_unpublished_library);
    if (!candidate) {
        result.error = std::move(err);
        return result;
    }

    UrgalCoreGetApiFn get_api = lookup_get_api_symbol(candidate.get(), key, err);
    if (!get_api) {
        result.error = std::move(err);
        return result;
    }
    const UrgalCoreApiV1* api = get_api(URGAL_CORE_ABI_VERSION_1);
    if (urgal_core_validate_api_v1(api) == 0) {
        result.error = describe_abi_failure(api, key);
        return result;
    }

    const auto* interaction = lookup_host_interaction(candidate.get(), get_api);
    const auto* bitmap_work = lookup_host_bitmap_work(candidate.get(),get_api);
    {
        std::lock_guard<std::mutex> lock(state.mutex);
        // Published V1 tables never expire; the OS releases the module at
        // process exit. Do not introduce eviction under capacity pressure.
        entry->resident_handle = candidate.release();
        entry->api = api;
        entry->host_interaction = interaction;
        entry->host_bitmap_work = bitmap_work;
        entry->loading_thread = {};
        ++state.resident_count;
        reservation.committed = true;
    }
    state.cv.notify_all();

    result.api = api;
    result.host_interaction = interaction;
    result.host_bitmap_work = bitmap_work;
    result.resolved_path = std::move(key);
    return result;
}

CoreLoadResult UrgalCoreLoader::load_from_search_paths(
    std::string_view base_name,
    const std::vector<std::string>& search_dirs
) {
    CoreLoadResult result;
    if (base_name.empty()) {
        result.error = "cannot load Urgal core: base_name is empty";
        return result;
    }
    if (!is_valid_base_name(base_name)) {
        result.error = "cannot load Urgal core: base_name contains forbidden path characters or NUL";
        return result;
    }

    const std::string filename = platform_library_filename(base_name);
    std::ostringstream tried;
    bool first = true;
    for (const std::string& dir : search_dirs) {
        if (has_embedded_nul(dir)) {
            result.error = "cannot load Urgal core: search_dirs entry contains embedded NUL";
            return result;
        }
        try {
            const auto candidate = path_from_utf8(dir) / path_from_utf8(filename);
            const auto candidate_utf8 = path_to_utf8(candidate);
            std::error_code ec;
            if (std::filesystem::is_regular_file(candidate, ec)) {
                return load(candidate_utf8);
            }
            if (!first) tried << ", ";
            tried << candidate_utf8;
        } catch (const std::filesystem::filesystem_error&) {
            result.error = "cannot load Urgal core: invalid search path encoding";
            return result;
        }
        first = false;
    }

#if defined(__ANDROID__)
    // An opt-in APK can store this packaged library unextracted. Let the
    // app linker resolve only recognized built-in core names in that case.
    if (base_name == "urgal_siglus_core" || base_name == "urgal_ethornell_core") {
        auto packaged = load(filename);
        if (packaged.api) return packaged;
        result.error = "Urgal core '" + filename + "' not found in search paths: [" + tried.str()
            + "]; app linker: " + packaged.error;
        return result;
    }
#endif
    result.error = "Urgal core '" + filename + "' not found in search paths: [" + tried.str() + "]";
    return result;
}

bool UrgalCoreLoader::is_loaded(const std::string& library_path) const {
    if (library_path.empty() || library_path.size() > kMaxCorePathBytes ||
        has_embedded_nul(library_path)) return false;
    const std::string key = normalize_cache_key(library_path);
    const LoaderState& state = global_state();
    std::lock_guard<std::mutex> lock(state.mutex);
    const auto it = state.entries.find(key);
    return it != state.entries.end() && it->second.api != nullptr;
}

std::size_t UrgalCoreLoader::cached_count() const {
    const LoaderState& state = global_state();
    std::lock_guard<std::mutex> lock(state.mutex);
    return state.resident_count;
}

std::string UrgalCoreLoader::platform_library_filename(std::string_view base_name) {
#if defined(_WIN32)
    return std::string(base_name) + ".dll";
#elif defined(__APPLE__)
    return "lib" + std::string(base_name) + ".dylib";
#else
    return "lib" + std::string(base_name) + ".so";
#endif
}

} // namespace urgal
