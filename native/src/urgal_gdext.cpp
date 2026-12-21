#include "gdext/godot_bindings.hpp"
#include "urgal_reader.hpp"

#include <algorithm>
#include <array>
#include <cstdio>
#include <cstring>
#include <optional>

namespace urgal::gdext {
namespace {

// Godot 4.x opaque type storage sizes (64-bit)
struct OpaqueStringName { uint64_t data[1]; };
struct OpaqueString { uint64_t data[1]; };
struct OpaquePackedByteArray { uint64_t data[2]; };
struct OpaquePackedVector2Array { uint64_t data[2]; };

GDExtensionInterfaceGetProcAddress g_get_proc = nullptr;
GDExtensionClassLibraryPtr g_library = nullptr;

// Interface function pointers
GDExtensionInterfaceStringNameNewWithUtf8Chars fn_sn_new = nullptr;
GDExtensionInterfaceStringNewWithUtf8Chars fn_str_new = nullptr;
GDExtensionInterfaceStringNewWithUtf8CharsAndLen fn_str_new_len = nullptr;
GDExtensionInterfaceStringToUtf8Chars fn_str_to_utf8 = nullptr;
GDExtensionInterfaceVariantDestroy fn_variant_destroy = nullptr;
GDExtensionInterfaceVariantNewNil fn_variant_new_nil = nullptr;
GDExtensionInterfaceVariantNewCopy fn_variant_new_copy = nullptr;
GDExtensionInterfaceVariantGetType fn_variant_type = nullptr;
GDExtensionInterfaceVariantGetPtrDestructor fn_get_destructor = nullptr;
GDExtensionInterfaceVariantGetPtrConstructor fn_get_constructor = nullptr;
GDExtensionInterfaceVariantGetPtrBuiltinMethod fn_get_builtin_method = nullptr;
GDExtensionInterfaceGetVariantFromTypeConstructor fn_var_from_type = nullptr;
GDExtensionInterfaceGetVariantToTypeConstructor fn_type_from_var = nullptr;
GDExtensionInterfacePackedByteArrayOperatorIndex fn_pba_index = nullptr;
GDExtensionInterfacePackedByteArrayOperatorIndexConst fn_pba_const_index = nullptr;
GDExtensionInterfacePackedVector2ArrayOperatorIndex fn_pv2a_index = nullptr;
GDExtensionInterfaceClassdbConstructObject2 fn_construct_obj = nullptr;
GDExtensionInterfaceObjectSetInstance fn_obj_set_instance = nullptr;
GDExtensionInterfaceObjectDestroy fn_destroy_obj = nullptr;
GDExtensionInterfaceClassdbRegisterExtensionClass2 fn_register_class = nullptr;
GDExtensionInterfaceClassdbRegisterExtensionClassMethod fn_register_method = nullptr;
GDExtensionInterfaceClassdbUnregisterExtensionClass fn_unregister_class = nullptr;

GDExtensionPtrDestructor dtor_string_name = nullptr;
GDExtensionPtrDestructor dtor_string = nullptr;
GDExtensionPtrDestructor dtor_pba = nullptr;
GDExtensionPtrConstructor ctor_pba_default = nullptr;
GDExtensionPtrBuiltInMethod pba_size_method = nullptr;
GDExtensionPtrBuiltInMethod pba_resize_method = nullptr;

GDExtensionPtrDestructor dtor_pv2a = nullptr;
GDExtensionPtrConstructor ctor_pv2a_default = nullptr;
GDExtensionPtrBuiltInMethod pv2a_size_method = nullptr;
GDExtensionPtrBuiltInMethod pv2a_resize_method = nullptr;

GDExtensionVariantFromTypeConstructorFunc var_from_bool = nullptr;
GDExtensionVariantFromTypeConstructorFunc var_from_int = nullptr;
GDExtensionVariantFromTypeConstructorFunc var_from_float = nullptr;
GDExtensionVariantFromTypeConstructorFunc var_from_string = nullptr;
GDExtensionVariantFromTypeConstructorFunc var_from_pba = nullptr;
GDExtensionVariantFromTypeConstructorFunc var_from_pv2a = nullptr;
GDExtensionTypeFromVariantConstructorFunc int_from_var = nullptr;
GDExtensionTypeFromVariantConstructorFunc float_from_var = nullptr;
GDExtensionTypeFromVariantConstructorFunc string_from_var = nullptr;
GDExtensionTypeFromVariantConstructorFunc pba_from_var = nullptr;

struct VariantConversionError {};

void require_variant(GDExtensionConstVariantPtr v, GDExtensionVariantType type) {
    if (!v || fn_variant_type(v) != type) throw VariantConversionError{};
}

struct ScopedStringName {
    OpaqueStringName v{};
    explicit ScopedStringName(const char* s) { fn_sn_new(&v, s); }
    ScopedStringName(const ScopedStringName&) = delete;
    ~ScopedStringName() { if (dtor_string_name) dtor_string_name(&v); }
    GDExtensionStringNamePtr ptr() { return &v; }
};

struct ScopedString {
    OpaqueString v{};
    explicit ScopedString(const char* s) { fn_str_new(&v, s); }
    explicit ScopedString(std::string_view s) {
        if (!std::in_range<GDExtensionInt>(s.size())) throw VariantConversionError{};
        fn_str_new_len(&v, s.empty() ? "" : s.data(), static_cast<GDExtensionInt>(s.size()));
    }
    explicit ScopedString(GDExtensionConstVariantPtr v_) {
        require_variant(v_, GDEXTENSION_VARIANT_TYPE_STRING);
        string_from_var(&v, const_cast<GDExtensionVariantPtr>(v_));
    }
    ScopedString(const ScopedString&) = delete;
    ~ScopedString() { dtor_string(&v); }
    GDExtensionStringPtr ptr() { return &v; }
};

struct ScopedPackedBytes {
    OpaquePackedByteArray v{};
    ScopedPackedBytes() { ctor_pba_default(&v, nullptr); }
    explicit ScopedPackedBytes(GDExtensionConstVariantPtr v_) {
        require_variant(v_, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY);
        pba_from_var(&v, const_cast<GDExtensionVariantPtr>(v_));
    }
    ScopedPackedBytes(const ScopedPackedBytes&) = delete;
    ~ScopedPackedBytes() { dtor_pba(&v); }

    int64_t size() {
        int64_t n = -1;
        pba_size_method(&v, nullptr, &n, 0);
        return n;
    }
};

struct ScopedPackedVector2 {
    OpaquePackedVector2Array v{};
    ScopedPackedVector2() { ctor_pv2a_default(&v, nullptr); }
    ScopedPackedVector2(const ScopedPackedVector2&) = delete;
    ~ScopedPackedVector2() { dtor_pv2a(&v); }

    int64_t size() {
        int64_t n = -1;
        pv2a_size_method(&v, nullptr, &n, 0);
        return n;
    }
};

} // namespace

std::string variant_to_std_string(GDExtensionConstVariantPtr v) {
    ScopedString s(v);
    const auto len = fn_str_to_utf8(s.ptr(), nullptr, 0);
    if (!std::in_range<size_t>(len)) throw VariantConversionError{};
    std::string out(static_cast<size_t>(len), '\0');
    if (len != 0 && fn_str_to_utf8(s.ptr(), out.data(), len) != len)
        throw VariantConversionError{};
    return out;
}

int64_t variant_to_int64(GDExtensionConstVariantPtr v) {
    require_variant(v, GDEXTENSION_VARIANT_TYPE_INT);
    int64_t out = 0;
    int_from_var(&out, const_cast<GDExtensionVariantPtr>(v));
    return out;
}

double variant_to_float(GDExtensionConstVariantPtr v) {
    require_variant(v, GDEXTENSION_VARIANT_TYPE_FLOAT);
    double out = 0.0;
    float_from_var(&out, const_cast<GDExtensionVariantPtr>(v));
    return out;
}

std::vector<uint8_t> variant_to_bytes(GDExtensionConstVariantPtr v) {
    ScopedPackedBytes pba(v);
    const int64_t size = pba.size();
    if (!std::in_range<size_t>(size)) throw VariantConversionError{};
    if (!size) return {};
    const uint8_t* ptr = fn_pba_const_index(&pba.v, 0);
    if (!ptr) throw VariantConversionError{};
    return std::vector<uint8_t>(ptr, ptr + static_cast<size_t>(size));
}

// Godot passes an initialized Variant to GDExtensionClassMethodCall.
// The from-type constructors require uninitialized storage.
void replace_return(GDExtensionVariantPtr ret, GDExtensionVariantFromTypeConstructorFunc ctor,
                    GDExtensionTypePtr value) {
    fn_variant_destroy(ret);
    ctor(ret, value);
}

void set_return_raw_bytes(GDExtensionVariantPtr r_ret, const uint8_t* data, size_t len) {
    ScopedPackedBytes pba;
    if (len != 0) {
        int64_t actual = -1;
        if (data && std::in_range<int64_t>(len)) {
            const int64_t n = static_cast<int64_t>(len);
            const GDExtensionConstTypePtr args[] = { &n };
            int64_t error = -1;
            pba_resize_method(&pba.v, args, &error, 1);
            if (error == 0) actual = pba.size();
            if (error == 0 && actual == n) {
                if (uint8_t* dst = fn_pba_index(&pba.v, 0)) {
                    std::memcpy(dst, data, len);
                    replace_return(r_ret, var_from_pba, &pba.v);
                    return;
                }
            }
        }
        // A failed resize may leave a nonempty array. Do not return or copy it.
        ScopedPackedBytes empty;
        replace_return(r_ret, var_from_pba, &empty.v);
        return;
    }
    replace_return(r_ret, var_from_pba, &pba.v);
}

void set_return_bytes(GDExtensionVariantPtr r_ret, const std::vector<uint8_t>& data) {
    set_return_raw_bytes(r_ret, data.data(), data.size());
}

void set_return_packed_vector2_array(GDExtensionVariantPtr r_ret, const float* interleaved_xy, size_t count) {
    ScopedPackedVector2 pv2a;
    if (count != 0) {
        int64_t actual = -1;
        if (interleaved_xy && std::in_range<int64_t>(count)) {
            const int64_t n = static_cast<int64_t>(count);
            const GDExtensionConstTypePtr args[] = { &n };
            int64_t error = -1;
            pv2a_resize_method(&pv2a.v, args, &error, 1);
            if (error == 0) actual = pv2a.size();
            if (error == 0 && actual == n) {
                if (GDExtensionTypePtr dst = fn_pv2a_index(&pv2a.v, 0)) {
                    std::memcpy(dst, interleaved_xy, count * 2u * sizeof(float));
                    replace_return(r_ret, var_from_pv2a, &pv2a.v);
                    return;
                }
            }
        }
        ScopedPackedVector2 empty;
        replace_return(r_ret, var_from_pv2a, &empty.v);
        return;
    }
    replace_return(r_ret, var_from_pv2a, &pv2a.v);
}

void set_return_string(GDExtensionVariantPtr r_ret, std::string_view str) {
    ScopedString s(str);
    replace_return(r_ret, var_from_string, s.ptr());
}

void set_return_bool(GDExtensionVariantPtr r_ret, bool val) {
    GDExtensionBool b = val ? 1 : 0;
    replace_return(r_ret, var_from_bool, &b);
}

void set_return_int(GDExtensionVariantPtr r_ret, int64_t val) {
    replace_return(r_ret, var_from_int, &val);
}

void set_return_float(GDExtensionVariantPtr r_ret, double val) {
    replace_return(r_ret, var_from_float, &val);
}

namespace {

// Variant owns the FileAccess RefCounted for the complete decoder lifetime.
// Each decoder/worker opens its own handle; there is no shared seek position.
struct FileVariant {
    alignas(8) uint8_t data[40]{};
    bool live = true;
    FileVariant() { fn_variant_new_nil(data); }
    FileVariant(const FileVariant&) = delete;
    ~FileVariant() { if (live) fn_variant_destroy(data); }

    template <typename Call>
    void construct_result(Call call) {
        fn_variant_destroy(data);
        live = false;
        // Unlike GDExtensionClassMethodCall, these engine interface functions
        // construct their return value, even if the call returned an error.
        call(data);
        live = true;
    }
};

struct GodotReader final : urgal::Reader {
    FileVariant file;
    static inline GDExtensionInterfaceVariantCall call;
    static inline GDExtensionInterfaceObjectMethodBindCall invoke;
    static inline GDExtensionInterfaceClassdbGetMethodBind lookup;

    static Ptr open_file(const std::string& path) {
        ScopedStringName cls("FileAccess"), method("open");
        // FileAccess.open(String, ModeFlags), Godot 4.7 extension_api.json.
        auto bind = lookup(cls.ptr(), method.ptr(), 1247358404);
        if (!bind) return {};
        auto reader = std::make_unique<GodotReader>();
        FileVariant name, mode;
        set_return_string(name.data, path);
        set_return_int(mode.data, 1); // READ
        GDExtensionConstVariantPtr args[] = {name.data, mode.data};
        GDExtensionCallError error{};
        reader->file.construct_result([&](GDExtensionUninitializedVariantPtr result) {
            invoke(bind, nullptr, args, 2, result, &error);
        });
        if (error.error || fn_variant_type(reader->file.data) != GDEXTENSION_VARIANT_TYPE_OBJECT) return {};
        auto length = reader->integer_method("get_length");
        if (length < 0) return {};
        reader->length = static_cast<uint64_t>(length);
        if (!reader->seek(0)) return {};
        return reader;
    }

    int64_t integer_method(const char* method) {
        ScopedStringName name(method);
        GDExtensionCallError error{};
        FileVariant output;
        output.construct_result([&](GDExtensionUninitializedVariantPtr result) {
            call(file.data, name.ptr(), nullptr, 0, result, &error);
        });
        return !error.error && fn_variant_type(output.data) == GDEXTENSION_VARIANT_TYPE_INT ?
            variant_to_int64(output.data) : -1;
    }

    bool seek(uint64_t offset) override {
        if (offset > length || !std::in_range<int64_t>(offset)) return false;
        ScopedStringName method("seek");
        FileVariant position, result;
        set_return_int(position.data, static_cast<int64_t>(offset));
        GDExtensionConstVariantPtr args[] = {position.data};
        GDExtensionCallError error{};
        result.construct_result([&](GDExtensionUninitializedVariantPtr out) {
            call(file.data, method.ptr(), args, 1, out, &error);
        });
        return !error.error && integer_method("get_position") == static_cast<int64_t>(offset);
    }

    size_t read(uint8_t* dst, size_t count) override {
        if (!dst || count == 0) return 0;
        const int64_t position = integer_method("get_position");
        if (position < 0 || static_cast<uint64_t>(position) > length) return 0;
        count = static_cast<size_t>(std::min<uint64_t>(count, length - static_cast<uint64_t>(position)));
        ScopedStringName method("get_buffer");
        size_t total = 0;
        while (total < count) {
            FileVariant amount, buffer;
            const auto chunk = std::min<size_t>(count - total, 1024 * 1024);
            set_return_int(amount.data, static_cast<int64_t>(chunk));
            GDExtensionConstVariantPtr args[] = {amount.data};
            GDExtensionCallError error{};
            buffer.construct_result([&](GDExtensionUninitializedVariantPtr out) {
                call(file.data, method.ptr(), args, 1, out, &error);
            });
            if (error.error || fn_variant_type(buffer.data) != GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY) break;
            auto bytes = variant_to_bytes(buffer.data);
            if (bytes.empty() || bytes.size() > chunk) break;
            std::memcpy(dst + total, bytes.data(), bytes.size());
            total += bytes.size();
        }
        return total;
    }
};

constexpr size_t kMaxMethodArgs = 5;
struct MethodCallSpec {
    GDExtensionClassMethodCall fn{};
    std::array<GDExtensionVariantType, kMaxMethodArgs> args{};
    size_t argc = 0;
    bool is_static = false;
};
std::array<MethodCallSpec, 128> method_specs{};
size_t method_spec_count = 0;

void guarded_method_call(void* data, GDExtensionClassInstancePtr instance,
                         const GDExtensionConstVariantPtr* args, GDExtensionInt argc,
                         GDExtensionVariantPtr ret, GDExtensionCallError* error) noexcept {
    if (!error) return;
    *error = {GDEXTENSION_CALL_OK, 0, 0};
    const auto* spec = static_cast<const MethodCallSpec*>(data);
    if (!spec || !spec->fn || !ret) {
        error->error = GDEXTENSION_CALL_ERROR_INVALID_METHOD;
        return;
    }
    if (!instance && !spec->is_static) {
        error->error = GDEXTENSION_CALL_ERROR_INSTANCE_IS_NULL;
        return;
    }
    const auto n = static_cast<GDExtensionInt>(spec->argc);
    if (argc != n) {
        error->error = argc < n ? GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS
                                : GDEXTENSION_CALL_ERROR_TOO_MANY_ARGUMENTS;
        error->expected = static_cast<int32_t>(n);
        return;
    }
    try {
        for (size_t i = 0; i < spec->argc; ++i) {
            if (!args || !args[i] || fn_variant_type(args[i]) != spec->args[i]) {
                *error = {GDEXTENSION_CALL_ERROR_INVALID_ARGUMENT,
                          static_cast<int32_t>(i), static_cast<int32_t>(spec->args[i])};
                return;
            }
        }
        spec->fn(nullptr, instance, args, argc, ret, error);
    } catch (...) {
        // No C++ exception, borrowed content or diagnostic text may cross
        // into the Godot call boundary. The result remains a valid Variant.
        fn_variant_destroy(ret);
        fn_variant_new_nil(ret);
        error->error = GDEXTENSION_CALL_ERROR_INVALID_METHOD;
    }
}

std::array<const char*, 4> registered_classes{};
size_t registered_class_count = 0;

void unregister_urgal_classes() noexcept {
    while (registered_class_count > 0) {
        try {
            ScopedStringName name(registered_classes[--registered_class_count]);
            fn_unregister_class(g_library, name.ptr());
        } catch (...) {}
    }
    method_spec_count = 0;
}

void initialize_urgal(void*, GDExtensionInitializationLevel level) noexcept try {
    if (level != GDEXTENSION_INITIALIZATION_SCENE) return;
    register_hy_codec_bindings();
    register_entis_codec_bindings();
    register_mpeg1_decoder_bindings();
    register_core_host_bindings();
} catch (...) {
    unregister_urgal_classes();
    std::fputs("Urgal native registration was stopped.\n", stderr);
}

void deinitialize_urgal(void*, GDExtensionInitializationLevel level) noexcept {
    if (level != GDEXTENSION_INITIALIZATION_SCENE) return;
    urgal::Reader::open_virtual = nullptr;
    unregister_urgal_classes();
}

} // namespace

GDExtensionObjectPtr bind_refcounted_instance(const char* name, GDExtensionClassInstancePtr instance) {
    ScopedStringName parent("RefCounted"), cls(name);
    std::unique_ptr<void, GDExtensionInterfaceObjectDestroy> object{
        fn_construct_obj(parent.ptr()), fn_destroy_obj};
    if (!object) return nullptr;
    fn_obj_set_instance(object.get(), cls.ptr(), instance);
    return object.release();
}

void register_refcounted_class(const char* name, GDExtensionClassCreateInstance create,
                                GDExtensionClassFreeInstance free, BindClassMethods methods) {
    if (registered_class_count >= registered_classes.size()) throw VariantConversionError{};
    ScopedStringName cls(name), parent("RefCounted");
    GDExtensionClassCreationInfo2 info{};
    info.is_exposed = 1;
    info.create_instance_func = create;
    info.free_instance_func = free;
    fn_register_class(g_library, cls.ptr(), parent.ptr(), &info);
    registered_classes[registered_class_count++] = name;
    methods(cls.ptr());
}

void register_method(
    GDExtensionStringNamePtr cls_name,
    const char* method_name,
    GDExtensionClassMethodCall call_fn,
    GDExtensionVariantType ret_type,
    std::initializer_list<std::pair<const char*, GDExtensionVariantType>> params,
    bool is_static
) {
    if (params.size() > kMaxMethodArgs || method_spec_count >= method_specs.size())
        throw VariantConversionError{};
    auto& spec = method_specs[method_spec_count++];
    spec.fn = call_fn;
    spec.argc = params.size();
    spec.is_static = is_static;
    ScopedStringName mname(method_name);
    ScopedStringName empty_sn("");
    ScopedString empty_str("");

    GDExtensionPropertyInfo ret_info{};
    ret_info.type = ret_type;
    ret_info.name = empty_sn.ptr();
    ret_info.class_name = empty_sn.ptr();
    ret_info.hint = 0;
    ret_info.hint_string = empty_str.ptr();
    ret_info.usage = 6; // PROPERTY_USAGE_DEFAULT

    std::array<std::optional<ScopedStringName>, kMaxMethodArgs> arg_names;
    std::array<GDExtensionPropertyInfo, kMaxMethodArgs> arg_infos{};
    std::array<GDExtensionClassMethodArgumentMetadata, kMaxMethodArgs> arg_meta{};
    size_t i = 0;
    for (const auto& [param_name, param_type] : params) {
        arg_names[i].emplace(param_name);
        arg_infos[i].type = param_type;
        arg_infos[i].name = arg_names[i]->ptr();
        arg_infos[i].class_name = empty_sn.ptr();
        arg_infos[i].hint = 0;
        arg_infos[i].hint_string = empty_str.ptr();
        arg_infos[i].usage = 6;
        arg_meta[i] = GDEXTENSION_METHOD_ARGUMENT_METADATA_NONE;
        spec.args[i] = param_type;
        ++i;
    }

    GDExtensionClassMethodInfo mi{};
    mi.name = mname.ptr();
    mi.method_userdata = &spec;
    mi.call_func = guarded_method_call;
    mi.ptrcall_func = nullptr;
    mi.method_flags = GDEXTENSION_METHOD_FLAG_NORMAL |
        (is_static ? GDEXTENSION_METHOD_FLAG_STATIC : 0);
    mi.has_return_value = (ret_type != GDEXTENSION_VARIANT_TYPE_NIL) ? 1 : 0;
    mi.return_value_info = (ret_type != GDEXTENSION_VARIANT_TYPE_NIL) ? &ret_info : nullptr;
    mi.return_value_metadata = GDEXTENSION_METHOD_ARGUMENT_METADATA_NONE;
    mi.argument_count = static_cast<uint32_t>(params.size());
    mi.arguments_info = params.size() == 0 ? nullptr : arg_infos.data();
    mi.arguments_metadata = params.size() == 0 ? nullptr : arg_meta.data();
    mi.default_argument_count = 0;
    mi.default_arguments = nullptr;

    fn_register_method(g_library, cls_name, &mi);
}

GdVariant::GdVariant() noexcept {
    if (fn_variant_new_nil) {
        fn_variant_new_nil(data);
        live = true;
    }
}

GdVariant::~GdVariant() noexcept {
    reset();
}

void GdVariant::reset() noexcept {
    if (live && fn_variant_destroy) {
        fn_variant_destroy(data);
        live = false;
    }
}

void GdVariant::copy_from(GDExtensionConstVariantPtr src) noexcept {
    reset();
    if (src && fn_variant_new_copy) {
        fn_variant_new_copy(data, src);
        live = true;
    } else if (fn_variant_new_nil) {
        fn_variant_new_nil(data);
        live = true;
    }
}

void GdVariant::set_string(std::string_view value) {
    if (!live && fn_variant_new_nil) { fn_variant_new_nil(data); live = true; }
    set_return_string(data, value);
}

void GdVariant::set_int(int64_t value) {
    if (!live && fn_variant_new_nil) { fn_variant_new_nil(data); live = true; }
    set_return_int(data, value);
}

bool GdVariant::is_object() const noexcept {
    return live && fn_variant_type && fn_variant_type(data) == GDEXTENSION_VARIANT_TYPE_OBJECT;
}

bool GdVariant::is_string() const noexcept {
    return live && fn_variant_type && fn_variant_type(data) == GDEXTENSION_VARIANT_TYPE_STRING;
}

bool GdVariant::is_int() const noexcept {
    return live && fn_variant_type && fn_variant_type(data) == GDEXTENSION_VARIANT_TYPE_INT;
}

bool GdVariant::is_bytes() const noexcept {
    return live && fn_variant_type && fn_variant_type(data) == GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY;
}

std::string GdVariant::as_string() const {
    return variant_to_std_string(data);
}

int64_t GdVariant::as_int() const {
    return variant_to_int64(data);
}

std::vector<uint8_t> GdVariant::as_bytes() const {
    return variant_to_bytes(data);
}

bool call_object_method(const GdVariant& target, const char* method,
                        const GdVariant* args, size_t argc, GdVariant& out_result) noexcept {
    if (!target.is_object() || !method || !GodotReader::call || !fn_variant_destroy) return false;
    try {
        ScopedStringName mname(method);
        std::array<GDExtensionConstVariantPtr, 8> arg_ptrs{};
        if (argc > arg_ptrs.size()) return false;
        for (size_t i = 0; i < argc; ++i) {
            arg_ptrs[i] = args[i].data;
        }
        out_result.reset();
        GDExtensionCallError error{};
        GodotReader::call(const_cast<uint8_t*>(target.data), mname.ptr(),
                          argc == 0 ? nullptr : arg_ptrs.data(),
                          static_cast<GDExtensionInt>(argc), out_result.data, &error);
        out_result.live = true;
        return error.error == GDEXTENSION_CALL_OK;
    } catch (...) {
        out_result.reset();
        return false;
    }
}

} // namespace urgal::gdext

extern "C" {

#ifdef _WIN32
__declspec(dllexport)
#else
__attribute__((visibility("default")))
#endif
GDExtensionBool urgal_native_init(
    GDExtensionInterfaceGetProcAddress p_get_proc_address,
    GDExtensionClassLibraryPtr p_library,
    GDExtensionInitialization* r_initialization
) noexcept try {
    using namespace urgal::gdext;
    if (!p_get_proc_address || !p_library || !r_initialization) {
        return 0;
    }
    g_get_proc = p_get_proc_address;
    g_library = p_library;
    fn_variant_destroy = reinterpret_cast<GDExtensionInterfaceVariantDestroy>(g_get_proc("variant_destroy"));
    fn_variant_new_nil = reinterpret_cast<GDExtensionInterfaceVariantNewNil>(g_get_proc("variant_new_nil"));
    fn_variant_new_copy = reinterpret_cast<GDExtensionInterfaceVariantNewCopy>(g_get_proc("variant_new_copy"));
    GodotReader::call = reinterpret_cast<GDExtensionInterfaceVariantCall>(g_get_proc("variant_call"));
    fn_variant_type = reinterpret_cast<GDExtensionInterfaceVariantGetType>(g_get_proc("variant_get_type"));
    GodotReader::lookup = reinterpret_cast<GDExtensionInterfaceClassdbGetMethodBind>(g_get_proc("classdb_get_method_bind"));
    GodotReader::invoke = reinterpret_cast<GDExtensionInterfaceObjectMethodBindCall>(g_get_proc("object_method_bind_call"));

    fn_sn_new = reinterpret_cast<GDExtensionInterfaceStringNameNewWithUtf8Chars>(g_get_proc("string_name_new_with_utf8_chars"));
    fn_str_new = reinterpret_cast<GDExtensionInterfaceStringNewWithUtf8Chars>(g_get_proc("string_new_with_utf8_chars"));
    fn_str_new_len = reinterpret_cast<GDExtensionInterfaceStringNewWithUtf8CharsAndLen>(g_get_proc("string_new_with_utf8_chars_and_len"));
    fn_str_to_utf8 = reinterpret_cast<GDExtensionInterfaceStringToUtf8Chars>(g_get_proc("string_to_utf8_chars"));
    fn_get_destructor = reinterpret_cast<GDExtensionInterfaceVariantGetPtrDestructor>(g_get_proc("variant_get_ptr_destructor"));
    fn_get_constructor = reinterpret_cast<GDExtensionInterfaceVariantGetPtrConstructor>(g_get_proc("variant_get_ptr_constructor"));
    fn_get_builtin_method = reinterpret_cast<GDExtensionInterfaceVariantGetPtrBuiltinMethod>(g_get_proc("variant_get_ptr_builtin_method"));
    fn_var_from_type = reinterpret_cast<GDExtensionInterfaceGetVariantFromTypeConstructor>(g_get_proc("get_variant_from_type_constructor"));
    fn_type_from_var = reinterpret_cast<GDExtensionInterfaceGetVariantToTypeConstructor>(g_get_proc("get_variant_to_type_constructor"));
    fn_pba_index = reinterpret_cast<GDExtensionInterfacePackedByteArrayOperatorIndex>(g_get_proc("packed_byte_array_operator_index"));
    fn_pba_const_index = reinterpret_cast<GDExtensionInterfacePackedByteArrayOperatorIndexConst>(g_get_proc("packed_byte_array_operator_index_const"));
    fn_pv2a_index = reinterpret_cast<GDExtensionInterfacePackedVector2ArrayOperatorIndex>(g_get_proc("packed_vector2_array_operator_index"));
    fn_construct_obj = reinterpret_cast<GDExtensionInterfaceClassdbConstructObject2>(g_get_proc("classdb_construct_object2"));
    fn_obj_set_instance = reinterpret_cast<GDExtensionInterfaceObjectSetInstance>(g_get_proc("object_set_instance"));
    fn_destroy_obj = reinterpret_cast<GDExtensionInterfaceObjectDestroy>(g_get_proc("object_destroy"));
    fn_register_class = reinterpret_cast<GDExtensionInterfaceClassdbRegisterExtensionClass2>(g_get_proc("classdb_register_extension_class2"));
    fn_register_method = reinterpret_cast<GDExtensionInterfaceClassdbRegisterExtensionClassMethod>(g_get_proc("classdb_register_extension_class_method"));
    fn_unregister_class = reinterpret_cast<GDExtensionInterfaceClassdbUnregisterExtensionClass>(g_get_proc("classdb_unregister_extension_class"));

    if (!fn_sn_new || !fn_str_new || !fn_str_new_len || !fn_str_to_utf8 ||
        !fn_variant_destroy || !fn_variant_new_nil || !fn_variant_new_copy || !fn_variant_type ||
        !GodotReader::call || !GodotReader::lookup || !GodotReader::invoke ||
        !fn_get_destructor || !fn_get_constructor || !fn_get_builtin_method ||
        !fn_var_from_type || !fn_type_from_var || !fn_pba_index || !fn_pba_const_index || !fn_pv2a_index ||
        !fn_construct_obj || !fn_obj_set_instance || !fn_destroy_obj ||
        !fn_register_class || !fn_register_method || !fn_unregister_class) {
        return 0;
    }

    dtor_string_name = fn_get_destructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME);
    dtor_string = fn_get_destructor(GDEXTENSION_VARIANT_TYPE_STRING);
    dtor_pba = fn_get_destructor(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY);
    ctor_pba_default = fn_get_constructor(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, 0);
    dtor_pv2a = fn_get_destructor(GDEXTENSION_VARIANT_TYPE_PACKED_VECTOR2_ARRAY);
    ctor_pv2a_default = fn_get_constructor(GDEXTENSION_VARIANT_TYPE_PACKED_VECTOR2_ARRAY, 0);
    if (!dtor_string_name || !dtor_string || !dtor_pba || !ctor_pba_default || !dtor_pv2a || !ctor_pv2a_default) return 0;

    var_from_bool = fn_var_from_type(GDEXTENSION_VARIANT_TYPE_BOOL);
    var_from_int = fn_var_from_type(GDEXTENSION_VARIANT_TYPE_INT);
    var_from_float = fn_var_from_type(GDEXTENSION_VARIANT_TYPE_FLOAT);
    var_from_string = fn_var_from_type(GDEXTENSION_VARIANT_TYPE_STRING);
    var_from_pba = fn_var_from_type(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY);
    var_from_pv2a = fn_var_from_type(GDEXTENSION_VARIANT_TYPE_PACKED_VECTOR2_ARRAY);
    int_from_var = fn_type_from_var(GDEXTENSION_VARIANT_TYPE_INT);
    float_from_var = fn_type_from_var(GDEXTENSION_VARIANT_TYPE_FLOAT);
    string_from_var = fn_type_from_var(GDEXTENSION_VARIANT_TYPE_STRING);
    pba_from_var = fn_type_from_var(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY);

    {
        ScopedStringName sn_size("size");
        ScopedStringName sn_resize("resize");
        pba_size_method = fn_get_builtin_method(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, sn_size.ptr(), 3173160232);
        pba_resize_method = fn_get_builtin_method(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, sn_resize.ptr(), 848867239);
        pv2a_size_method = fn_get_builtin_method(GDEXTENSION_VARIANT_TYPE_PACKED_VECTOR2_ARRAY, sn_size.ptr(), 3173160232);
        pv2a_resize_method = fn_get_builtin_method(GDEXTENSION_VARIANT_TYPE_PACKED_VECTOR2_ARRAY, sn_resize.ptr(), 848867239);
    }

    if (!var_from_bool || !var_from_int || !var_from_float || !var_from_string || !var_from_pba || !var_from_pv2a ||
        !int_from_var || !float_from_var || !string_from_var || !pba_from_var ||
        !pba_size_method || !pba_resize_method || !pv2a_size_method || !pv2a_resize_method) {
        return 0;
    }

    urgal::Reader::open_virtual = GodotReader::open_file;
    r_initialization->initialize = initialize_urgal;
    r_initialization->deinitialize = deinitialize_urgal;
    r_initialization->userdata = nullptr;
    r_initialization->minimum_initialization_level = GDEXTENSION_INITIALIZATION_SCENE;
    return 1;
} catch (...) {
    return 0;
}

} // extern "C"
