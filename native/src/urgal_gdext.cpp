#include "gdext/godot_bindings.hpp"
#include "gdext/core_host_state.hpp"
#include "gdext/core_host_render_textures.hpp"
#include "urgal_reader.hpp"

#include <algorithm>
#include <array>
#include <cerrno>
#include <cstdio>
#include <cstring>
#include <optional>

namespace urgal::gdext {
namespace {

// Godot 4.x opaque type storage sizes (64-bit)
struct OpaqueStringName { uint64_t data[1]; };
struct OpaqueString { uint64_t data[1]; };
struct OpaquePackedByteArray { uint64_t data[2]; };

GDExtensionInterfaceGetProcAddress g_get_proc = nullptr;
GDExtensionClassLibraryPtr g_library = nullptr;

// Interface function pointers
GDExtensionInterfaceStringNameNewWithUtf8Chars fn_sn_new = nullptr;
GDExtensionInterfaceStringNewWithUtf8Chars fn_str_new = nullptr;
GDExtensionInterfaceStringNewWithUtf8CharsAndLen fn_str_new_len = nullptr;
GDExtensionInterfaceStringToUtf8Chars fn_str_to_utf8 = nullptr;
GDExtensionInterfaceVariantDestroy fn_variant_destroy = nullptr;
GDExtensionInterfaceVariantNewNil fn_variant_new_nil = nullptr;
GDExtensionInterfaceVariantNewCopy fn_variant_copy = nullptr;
GDExtensionInterfaceVariantCall fn_variant_call = nullptr;
GDExtensionInterfaceVariantGetIndexed fn_variant_get_indexed = nullptr;
GDExtensionInterfaceVariantGetType fn_variant_type = nullptr;
GDExtensionInterfaceVariantGetPtrDestructor fn_get_destructor = nullptr;
GDExtensionInterfaceVariantGetPtrConstructor fn_get_constructor = nullptr;
GDExtensionInterfaceVariantGetPtrBuiltinMethod fn_get_builtin_method = nullptr;
GDExtensionInterfaceGetVariantFromTypeConstructor fn_var_from_type = nullptr;
GDExtensionInterfaceGetVariantToTypeConstructor fn_type_from_var = nullptr;
GDExtensionInterfacePackedByteArrayOperatorIndex fn_pba_index = nullptr;
GDExtensionInterfacePackedByteArrayOperatorIndexConst fn_pba_const_index = nullptr;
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

GDExtensionVariantFromTypeConstructorFunc var_from_bool = nullptr;
GDExtensionVariantFromTypeConstructorFunc var_from_int = nullptr;
GDExtensionVariantFromTypeConstructorFunc var_from_float = nullptr;
GDExtensionVariantFromTypeConstructorFunc var_from_string = nullptr;
GDExtensionVariantFromTypeConstructorFunc var_from_pba = nullptr;
GDExtensionTypeFromVariantConstructorFunc bool_from_var = nullptr;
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

std::optional<std::string> bounded_utf8(GDExtensionConstVariantPtr v, size_t max_bytes) {
    ScopedString s(v);
    const auto len = fn_str_to_utf8(s.ptr(), nullptr, 0);
    if (!std::in_range<size_t>(len) || static_cast<size_t>(len) > max_bytes) return std::nullopt;
    std::string out(static_cast<size_t>(len), '\0');
    if (len != 0 && fn_str_to_utf8(s.ptr(), out.data(), len) != len) return std::nullopt;
    return out;
}

} // namespace

std::string variant_to_std_string(GDExtensionConstVariantPtr v) {
    auto out = bounded_utf8(v, std::numeric_limits<size_t>::max());
    if (!out) throw VariantConversionError{};
    return std::move(*out);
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

std::vector<uint8_t> variant_to_bytes(GDExtensionConstVariantPtr v, size_t max_size) {
    ScopedPackedBytes pba(v);
    const int64_t size = pba.size();
    if (!std::in_range<size_t>(size)) throw VariantConversionError{};
    if (!size || static_cast<size_t>(size) > max_size) return {};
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

// Owned Godot Variant. It also retains RefCounted FileAccess instances
// for their whole lease without a script-side token or late close call.
struct OwnedVariant {
    alignas(8) uint8_t data[40]{};
    bool live = true;
    OwnedVariant() { fn_variant_new_nil(data); }
    OwnedVariant(const OwnedVariant&) = delete;
    ~OwnedVariant() { if (live) fn_variant_destroy(data); }

    template <typename Call>
    void construct_result(Call call) {
        fn_variant_destroy(data);
        live = false;
        // Unlike GDExtensionClassMethodCall, these engine interface functions
        // construct their return value, even if the call returned an error.
        call(data);
        live = true;
    }

    void copy_from(GDExtensionConstVariantPtr value) {
        construct_result([&](GDExtensionUninitializedVariantPtr out) { fn_variant_copy(out, value); });
    }

    GDExtensionVariantType type() const { return fn_variant_type(data); }

    bool call_method(const char* method, OwnedVariant& out,
                     const GDExtensionConstVariantPtr* args = nullptr, GDExtensionInt count = 0) {
        ScopedStringName name(method);
        GDExtensionCallError error{};
        out.construct_result([&](GDExtensionUninitializedVariantPtr result) {
            fn_variant_call(data, name.ptr(), args, count, result, &error);
        });
        return !error.error;
    }

    bool at(int64_t index, OwnedVariant& out) const {
        GDExtensionBool valid = false, oob = false;
        out.construct_result([&](GDExtensionUninitializedVariantPtr result) {
            fn_variant_get_indexed(data, index, result, &valid, &oob);
        });
        return valid && !oob;
    }

    bool is_true() {
        GDExtensionBool result = false;
        if (type() != GDEXTENSION_VARIANT_TYPE_BOOL) return false;
        bool_from_var(&result, data);
        return result;
    }
};

bool predicate(OwnedVariant& value, const char* method, std::string_view argument) {
    OwnedVariant str, out;
    set_return_string(str.data, argument);
    const GDExtensionConstVariantPtr args[] = {str.data};
    return value.call_method(method, out, args, 1) && out.is_true();
}

struct GodotReader final : urgal::Reader {
    OwnedVariant file;
    static inline GDExtensionInterfaceObjectMethodBindCall invoke;
    static inline GDExtensionInterfaceClassdbGetMethodBind lookup;

    static Ptr open_file(const std::string& path) {
        ScopedStringName cls("FileAccess"), method("open");
        // FileAccess.open(String, ModeFlags), Godot 4.7 extension_api.json.
        auto bind = lookup(cls.ptr(), method.ptr(), 1247358404);
        if (!bind) return {};
        auto reader = std::make_unique<GodotReader>();
        OwnedVariant name, mode;
        set_return_string(name.data, path);
        set_return_int(mode.data, 1); // READ
        GDExtensionConstVariantPtr args[] = {name.data, mode.data};
        GDExtensionCallError error{};
        reader->file.construct_result([&](GDExtensionUninitializedVariantPtr result) {
            invoke(bind, nullptr, args, 2, result, &error);
        });
        if (error.error || reader->file.type() != GDEXTENSION_VARIANT_TYPE_OBJECT || !reader->prepare()) return {};
        return reader;
    }

    static Ptr adopt(OwnedVariant& opened) {
        if (opened.type() != GDEXTENSION_VARIANT_TYPE_OBJECT || !predicate(opened, "is_class", "FileAccess"))
            return {};
        auto reader = std::make_unique<GodotReader>();
        reader->file.copy_from(opened.data);
        OwnedVariant is_open;
        if (!reader->file.call_method("is_open", is_open) || !is_open.is_true() || !reader->prepare()) return {};
        return reader;
    }

    bool prepare() {
        const auto size = integer_method("get_length");
        if (size < 0) return false;
        length = static_cast<uint64_t>(size);
        return seek(0);
    }

    int64_t integer_method(const char* method) {
        OwnedVariant output;
        return file.call_method(method, output) && output.type() == GDEXTENSION_VARIANT_TYPE_INT ?
            variant_to_int64(output.data) : -1;
    }

    bool seek(uint64_t offset) override {
        if (offset > length || !std::in_range<int64_t>(offset)) return false;
        OwnedVariant position, result;
        set_return_int(position.data, static_cast<int64_t>(offset));
        GDExtensionConstVariantPtr args[] = {position.data};
        return file.call_method("seek", result, args, 1) &&
            integer_method("get_position") == static_cast<int64_t>(offset);
    }

    size_t read(uint8_t* dst, size_t count) override {
        if (!dst || count == 0) return 0;
        const int64_t position = integer_method("get_position");
        if (position < 0 || static_cast<uint64_t>(position) > length) return 0;
        count = static_cast<size_t>(std::min<uint64_t>(count, length - static_cast<uint64_t>(position)));
        size_t total = 0;
        while (total < count) {
            OwnedVariant amount, buffer;
            const auto chunk = std::min<size_t>(count - total, 1024 * 1024);
            set_return_int(amount.data, static_cast<int64_t>(chunk));
            GDExtensionConstVariantPtr args[] = {amount.data};
            if (!file.call_method("get_buffer", buffer, args, 1) ||
                buffer.type() != GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY) break;
            auto bytes = variant_to_bytes(buffer.data, chunk);
            if (bytes.empty() || bytes.size() > chunk) break;
            std::memcpy(dst + total, bytes.data(), bytes.size());
            total += bytes.size();
        }
        return total;
    }
};

int32_t provider_error(const OwnedVariant& reply) {
    if (reply.type() != GDEXTENSION_VARIANT_TYPE_STRING) return 0;
    const auto code = bounded_utf8(reply.data, 8);
    if (code == "ENOENT") return -ENOENT;
    if (code == "ENOTDIR") return -ENOTDIR;
    if (code == "EISDIR") return -EISDIR;
    if (code == "EACCES") return -EACCES;
    if (code == "EMFILE") return -EMFILE;
    return -EIO; // "EIO" and invalid provider statuses never become absence.
}

int64_t array_count(OwnedVariant& reply) {
    OwnedVariant size;
    return reply.type() == GDEXTENSION_VARIANT_TYPE_ARRAY && reply.call_method("size", size) &&
        size.type() == GDEXTENSION_VARIANT_TYPE_INT ? variant_to_int64(size.data) : -1;
}

struct GodotBitmapWorkProvider final : core_host::BitmapWorkProvider {
    OwnedVariant provider;
    int32_t execute(const UrgalHostBitmapWorkRequestV1& request) override {
        constexpr size_t max_bytes=64u*1024u*1024u;
        if(request.struct_size!=sizeof(request)||request.request_id==0||!std::in_range<int64_t>(request.request_id)||
           !std::in_range<int64_t>(request.frame_index)||request.frame_index==0||request.width==0||request.height==0||
           request.width>8192||request.height>8192||request.output_len!=static_cast<size_t>(request.width)*request.height*4||
           request.output_len>max_bytes||!request.output_rgba8)return URGAL_CORE_ERR_INVALID_ARG;
        std::string commands,descriptors="[";
        std::vector<uint8_t> payload;
        if(request.kind==URGAL_HOST_BITMAP_WORK_DRAW){
            auto* ir=request.draw_plan;
            if(!ir||ir->struct_size!=sizeof(*ir)||ir->ir_version!=2||ir->generation!=request.frame_index||
               !ir->command_bytes||ir->command_byte_len==0||ir->command_byte_len>max_bytes||
               ir->texture_count>512||(ir->texture_count!=0&&!ir->textures))return URGAL_CORE_ERR_INVALID_ARG;
            commands.assign(reinterpret_cast<const char*>(ir->command_bytes),ir->command_byte_len);
            if(commands.find('\0')!=std::string::npos)return URGAL_CORE_ERR_INVALID_ARG;
            for(uint32_t i=0;i<ir->texture_count;++i){
                const auto& t=ir->textures[i];
                if(t.struct_size!=sizeof(t)||t.texture_id==0||t.width==0||t.height==0||t.width>16384||t.height>16384||
                   t.generation!=request.frame_index||t.pixel_format!=URGAL_PIXEL_FORMAT_RGBA8888||
                   t.stride_bytes!=t.width*4u||t.byte_len!=static_cast<size_t>(t.stride_bytes)*t.height||
                   t.byte_len>max_bytes-payload.size()||!t.pixels)return URGAL_CORE_ERR_INVALID_ARG;
                std::vector<uint8_t> slice(t.pixels,t.pixels+t.byte_len);
                using namespace core_host::render_textures;
                if(i)descriptors+=",";
                descriptors+="{\"key\":\"img_"+hex(content_hash(t.width,t.height,slice))+"\",\"width\":"+std::to_string(t.width)+
                    ",\"height\":"+std::to_string(t.height)+",\"offset\":"+std::to_string(payload.size())+",\"bytes\":"+std::to_string(t.byte_len)+"}";
                payload.insert(payload.end(),slice.begin(),slice.end());
            }
        }else if(request.kind!=URGAL_HOST_BITMAP_WORK_RETAINED||request.draw_plan)return URGAL_CORE_ERR_INVALID_ARG;
        descriptors+="]";
        OwnedVariant kind,id,frame,width,height,plan,rows,bytes,reply;
        set_return_int(kind.data,request.kind);set_return_int(id.data,static_cast<int64_t>(request.request_id));
        set_return_int(frame.data,static_cast<int64_t>(request.frame_index));set_return_int(width.data,request.width);set_return_int(height.data,request.height);
        set_return_string(plan.data,commands);set_return_string(rows.data,descriptors);set_return_bytes(bytes.data,payload);
        const GDExtensionConstVariantPtr args[]={kind.data,id.data,frame.data,width.data,height.data,plan.data,rows.data,bytes.data};
        if(!provider.call_method("execute_native_bitmap_work",reply,args,8)||reply.type()!=GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY)
            return URGAL_CORE_ERR_UNSUPPORTED;
        auto pixels=variant_to_bytes(reply.data,request.output_len);
        if(pixels.size()!=request.output_len)return URGAL_CORE_ERR_UNSUPPORTED;
        for(size_t i=3;i<pixels.size();i+=4)if(pixels[i]!=255)return URGAL_CORE_ERR_UNSUPPORTED;
        std::memcpy(request.output_rgba8,pixels.data(),pixels.size());
        return URGAL_CORE_OK;
    }
};

struct GodotReadProvider final : core_host::VfsReadProvider {
    OwnedVariant provider;

    int32_t request(const char* method, const std::string& relative, OwnedVariant& reply) {
        OwnedVariant path;
        set_return_string(path.data, relative);
        const GDExtensionConstVariantPtr args[] = {path.data};
        return provider.call_method(method, reply, args, 1) ? provider_error(reply) : -EIO;
    }

    int32_t stat(const std::string& relative, UrgalVfsStat& out) override {
        OwnedVariant reply;
        if (const auto rc = request("vfs_stat", relative, reply); rc) return rc;
        if (array_count(reply) != 4) return -EIO;
        std::array<int64_t, 4> fields;
        for (size_t i = 0; i < fields.size(); ++i) {
            OwnedVariant value;
            if (!reply.at(static_cast<int64_t>(i), value) || value.type() != GDEXTENSION_VARIANT_TYPE_INT)
                return -EIO;
            fields[i] = variant_to_int64(value.data);
        }
        const auto [kind, size, mtime_ms, is_overlay] = fields;
        if ((kind != URGAL_VFS_KIND_FILE && kind != URGAL_VFS_KIND_DIR) || size < 0 ||
            (kind == URGAL_VFS_KIND_DIR && size != 0) || (is_overlay != 0 && is_overlay != 1))
            return -EIO;
        out = {static_cast<uint32_t>(kind), URGAL_VFS_FLAG_READONLY |
                    (is_overlay ? URGAL_VFS_FLAG_FROM_OVERLAY_PATCH : 0u),
               static_cast<uint64_t>(size), mtime_ms};
        return 0;
    }

    int32_t read_dir(const std::string& relative, core_host::VfsEntries& out) override {
        OwnedVariant reply;
        if (const auto rc = request("vfs_read_dir", relative, reply); rc) return rc;
        const auto size = array_count(reply);
        if (size < 0 || size % 2 != 0) return -EIO;
        if (size > 2 * 65536) return -EOVERFLOW;
        out.reserve(static_cast<size_t>(size / 2));
        size_t name_budget = 8 * 1024 * 1024;
        for (int64_t i = 0; i < size; i += 2) {
            OwnedVariant kind, name;
            if (!reply.at(i, kind) || kind.type() != GDEXTENSION_VARIANT_TYPE_INT ||
                !reply.at(i + 1, name) || name.type() != GDEXTENSION_VARIANT_TYPE_STRING)
                return -EIO;
            const auto value = variant_to_int64(kind.data);
            if (value != URGAL_VFS_KIND_FILE && value != URGAL_VFS_KIND_DIR) return -EIO;
            auto child = bounded_utf8(name.data, std::min<size_t>(32768, name_budget));
            if (!child) return -EOVERFLOW;
            name_budget -= child->size();
            out.emplace_back(std::move(*child), static_cast<uint32_t>(value));
        }
        return 0;
    }

    int32_t open(const std::string& relative, Reader::Ptr& out) override {
        OwnedVariant reply;
        if (const auto rc = request("vfs_open", relative, reply); rc) return rc;
        out = GodotReader::adopt(reply);
        return out ? 0 : -EIO;
    }

    int32_t open_owned(const std::string& relative, local_vfs::OwnedNativeRead& out) override {
#if defined(__ANDROID__)
        if (!predicate(provider, "has_method", "vfs_open_owned"))
            return URGAL_VFS_OWNED_READ_UNSUPPORTED;
        OwnedVariant lease;
        const auto requested = request("vfs_open_owned", relative, lease);
        if (lease.type() == GDEXTENSION_VARIANT_TYPE_STRING && bounded_utf8(lease.data, 8) == "ENOTSUP")
            return URGAL_VFS_OWNED_READ_UNSUPPORTED;
        if (requested != 0) return requested;
        if (lease.type() != GDEXTENSION_VARIANT_TYPE_OBJECT || !predicate(lease, "is_class", "RefCounted"))
            return -EIO;
        if (!predicate(lease, "has_method", "urgal_owned_close")) return -EIO;
        bool closed = false;
        const core_host::ScopeGuard close([&] {
            if (!closed) { OwnedVariant ignored; lease.call_method("urgal_owned_close", ignored); }
        });
        OwnedVariant fd, size, result;
        int32_t rc = -EIO;
        if (lease.call_method("urgal_owned_fd", fd) && fd.type() == GDEXTENSION_VARIANT_TYPE_INT &&
            lease.call_method("urgal_owned_size", size) && size.type() == GDEXTENSION_VARIANT_TYPE_INT) {
            const auto borrowed = variant_to_int64(fd.data);
            const auto expected = variant_to_int64(size.data);
            if (std::in_range<int>(borrowed) && borrowed >= 0 && expected >= 0)
                rc = local_vfs::duplicate_borrowed_resource(static_cast<int>(borrowed), static_cast<uint64_t>(expected), out);
        }
        closed = lease.call_method("urgal_owned_close", result) && result.is_true();
        return closed ? rc : -EIO;
#else
        (void)relative;
        (void)out;
        return URGAL_VFS_OWNED_READ_UNSUPPORTED;
#endif
    }
};

constexpr size_t kMaxMethodArgs = 5;
struct MethodCallSpec {
    GDExtensionClassMethodCall fn{};
    std::array<GDExtensionVariantType, kMaxMethodArgs> args{};
    size_t argc = 0;
    bool is_static = false;
};
// Fixed storage keeps userdata pointers stable across all registrations.
constexpr size_t kRegisteredMethodCount = 79;
std::array<MethodCallSpec, kRegisteredMethodCount> method_specs{};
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
    if (method_spec_count != kRegisteredMethodCount) throw VariantConversionError{};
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

std::optional<std::vector<std::string>> variant_to_utf8_string_list(
    GDExtensionConstVariantPtr value, size_t max_entries, size_t max_entry_bytes, size_t max_total_bytes) {
    if (!value || fn_variant_type(value) != GDEXTENSION_VARIANT_TYPE_PACKED_STRING_ARRAY)
        return std::nullopt;
    OwnedVariant array, size;
    array.copy_from(value);
    if (!array.call_method("size", size) || size.type() != GDEXTENSION_VARIANT_TYPE_INT)
        return std::nullopt;
    const auto count = variant_to_int64(size.data);
    if (!std::in_range<size_t>(count) || static_cast<size_t>(count) > max_entries)
        return std::nullopt;
    std::vector<std::string> values;
    values.reserve(static_cast<size_t>(count));
    for (int64_t i = 0; i < count; ++i) {
        OwnedVariant entry;
        if (!array.at(i, entry) || entry.type() != GDEXTENSION_VARIANT_TYPE_STRING)
            return std::nullopt;
        auto text = bounded_utf8(entry.data, std::min(max_entry_bytes, max_total_bytes));
        if (!text || text->empty() || text->find('\0') != std::string::npos)
            return std::nullopt;
        max_total_bytes -= text->size();
        values.emplace_back(std::move(*text));
    }
    return values;
}

std::unique_ptr<core_host::VfsReadProvider> make_godot_read_provider(GDExtensionConstVariantPtr value) {
    auto read_provider = std::make_unique<GodotReadProvider>();
    auto& object = read_provider->provider;
    object.copy_from(value);
    if (object.type() != GDEXTENSION_VARIANT_TYPE_OBJECT || !predicate(object, "is_class", "RefCounted"))
        return {};
    for (const auto* method : {"vfs_stat", "vfs_read_dir", "vfs_open"}) {
        if (!predicate(object, "has_method", method)) return {};
    }
    return read_provider;
}

std::unique_ptr<core_host::BitmapWorkProvider> make_godot_bitmap_work_provider(GDExtensionConstVariantPtr value){
    auto work=std::make_unique<GodotBitmapWorkProvider>();
    work->provider.copy_from(value);
    if(work->provider.type()!=GDEXTENSION_VARIANT_TYPE_OBJECT||!predicate(work->provider,"is_class","RefCounted")||
       !predicate(work->provider,"has_method","execute_native_bitmap_work"))return {};
    return work;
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
    fn_variant_copy = reinterpret_cast<GDExtensionInterfaceVariantNewCopy>(g_get_proc("variant_new_copy"));
    fn_variant_call = reinterpret_cast<GDExtensionInterfaceVariantCall>(g_get_proc("variant_call"));
    fn_variant_get_indexed = reinterpret_cast<GDExtensionInterfaceVariantGetIndexed>(g_get_proc("variant_get_indexed"));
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
    fn_construct_obj = reinterpret_cast<GDExtensionInterfaceClassdbConstructObject2>(g_get_proc("classdb_construct_object2"));
    fn_obj_set_instance = reinterpret_cast<GDExtensionInterfaceObjectSetInstance>(g_get_proc("object_set_instance"));
    fn_destroy_obj = reinterpret_cast<GDExtensionInterfaceObjectDestroy>(g_get_proc("object_destroy"));
    fn_register_class = reinterpret_cast<GDExtensionInterfaceClassdbRegisterExtensionClass2>(g_get_proc("classdb_register_extension_class2"));
    fn_register_method = reinterpret_cast<GDExtensionInterfaceClassdbRegisterExtensionClassMethod>(g_get_proc("classdb_register_extension_class_method"));
    fn_unregister_class = reinterpret_cast<GDExtensionInterfaceClassdbUnregisterExtensionClass>(g_get_proc("classdb_unregister_extension_class"));

    if (!fn_sn_new || !fn_str_new || !fn_str_new_len || !fn_str_to_utf8 ||
        !fn_variant_destroy || !fn_variant_new_nil || !fn_variant_type ||
        !fn_variant_copy || !fn_variant_call || !fn_variant_get_indexed ||
        !GodotReader::lookup || !GodotReader::invoke ||
        !fn_get_destructor || !fn_get_constructor || !fn_get_builtin_method ||
        !fn_var_from_type || !fn_type_from_var || !fn_pba_index || !fn_pba_const_index ||
        !fn_construct_obj || !fn_obj_set_instance || !fn_destroy_obj ||
        !fn_register_class || !fn_register_method || !fn_unregister_class) {
        return 0;
    }

    dtor_string_name = fn_get_destructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME);
    dtor_string = fn_get_destructor(GDEXTENSION_VARIANT_TYPE_STRING);
    dtor_pba = fn_get_destructor(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY);
    ctor_pba_default = fn_get_constructor(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, 0);
    if (!dtor_string_name || !dtor_string || !dtor_pba || !ctor_pba_default) return 0;

    var_from_bool = fn_var_from_type(GDEXTENSION_VARIANT_TYPE_BOOL);
    var_from_int = fn_var_from_type(GDEXTENSION_VARIANT_TYPE_INT);
    var_from_float = fn_var_from_type(GDEXTENSION_VARIANT_TYPE_FLOAT);
    var_from_string = fn_var_from_type(GDEXTENSION_VARIANT_TYPE_STRING);
    var_from_pba = fn_var_from_type(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY);
    bool_from_var = fn_type_from_var(GDEXTENSION_VARIANT_TYPE_BOOL);
    int_from_var = fn_type_from_var(GDEXTENSION_VARIANT_TYPE_INT);
    float_from_var = fn_type_from_var(GDEXTENSION_VARIANT_TYPE_FLOAT);
    string_from_var = fn_type_from_var(GDEXTENSION_VARIANT_TYPE_STRING);
    pba_from_var = fn_type_from_var(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY);

    {
        ScopedStringName sn_size("size");
        ScopedStringName sn_resize("resize");
        pba_size_method = fn_get_builtin_method(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, sn_size.ptr(), 3173160232);
        pba_resize_method = fn_get_builtin_method(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, sn_resize.ptr(), 848867239);
    }

    if (!var_from_bool || !var_from_int || !var_from_float || !var_from_string || !var_from_pba ||
        !bool_from_var || !int_from_var || !float_from_var || !string_from_var || !pba_from_var ||
        !pba_size_method || !pba_resize_method) {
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
