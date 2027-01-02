#ifndef URGAL_GDEXT_GODOT_BINDINGS_HPP
#define URGAL_GDEXT_GODOT_BINDINGS_HPP

#include "gdextension_interface.h"

#include <cstddef>
#include <cstdint>
#include <initializer_list>
#include <limits>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace urgal::gdext {

// Centralized owned Variant marshaling. All registered methods are invoked
// through the common shallow type/arity gate, including static methods.
std::string variant_to_std_string(GDExtensionConstVariantPtr value);
std::optional<std::vector<std::string>> variant_to_utf8_string_list(
    GDExtensionConstVariantPtr value, size_t max_entries, size_t max_entry_bytes, size_t max_total_bytes);
int64_t variant_to_int64(GDExtensionConstVariantPtr value);
double variant_to_float(GDExtensionConstVariantPtr value);
std::vector<uint8_t> variant_to_bytes(GDExtensionConstVariantPtr value,
                                      size_t max_size = std::numeric_limits<size_t>::max());
void set_return_string(GDExtensionVariantPtr ret, std::string_view value);
void set_return_bool(GDExtensionVariantPtr ret, bool value);
void set_return_int(GDExtensionVariantPtr ret, int64_t value);
void set_return_float(GDExtensionVariantPtr ret, double value);
void set_return_raw_bytes(GDExtensionVariantPtr ret, const uint8_t* data, size_t size);
void set_return_bytes(GDExtensionVariantPtr ret, const std::vector<uint8_t>& value);

using BindClassMethods = void (*)(GDExtensionStringNamePtr);
void register_refcounted_class(const char* name, GDExtensionClassCreateInstance create,
                                GDExtensionClassFreeInstance free, BindClassMethods bind);
void register_method(GDExtensionStringNamePtr name, const char* method,
                     GDExtensionClassMethodCall call, GDExtensionVariantType ret_type,
                     std::initializer_list<std::pair<const char*, GDExtensionVariantType>> params,
                     bool is_static = false);

GDExtensionObjectPtr bind_refcounted_instance(const char* name,
                                             GDExtensionClassInstancePtr instance);

template <typename Instance, typename Setup>
GDExtensionObjectPtr create_refcounted(const char* name, Setup setup) noexcept {
    try {
        auto instance = std::make_unique<Instance>();
        setup(instance.get());
        auto* object = bind_refcounted_instance(name, instance.get());
        if (object) instance.release();
        return object;
    } catch (...) {
        return nullptr;
    }
}

template <typename Instance>
GDExtensionObjectPtr create_refcounted(const char* name) noexcept {
    return create_refcounted<Instance>(name, [](Instance*) {});
}

template <typename Instance>
void free_refcounted(void*, GDExtensionClassInstancePtr object) noexcept {
    try {
        delete static_cast<Instance*>(object);
    } catch (...) {}
}

void register_hy_codec_bindings();
void register_entis_codec_bindings();
void register_mpeg1_decoder_bindings();
void register_core_host_bindings();

namespace core_host { struct VfsReadProvider; struct BitmapWorkProvider; }
std::unique_ptr<core_host::VfsReadProvider> make_godot_read_provider(GDExtensionConstVariantPtr value);
std::unique_ptr<core_host::BitmapWorkProvider> make_godot_bitmap_work_provider(GDExtensionConstVariantPtr value);

} // namespace urgal::gdext
#endif
