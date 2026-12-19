#include "urgal_reader.hpp"
#include <algorithm>
#include "../include/gdextension_interface.h"
#include "../include/urgal_rgba.hpp"
#include "../codecs/kogado_hy/hy_codec.hpp"
#include "../codecs/entis_gls/entis_codec.hpp"
#include "../codecs/mpeg1/mpeg1_decoder.hpp"

#include "../include/urgal_core_api.h"
#include "../include/urgal_core_loader.hpp"
#include "../include/urgal_vfs_api.h"

#include <atomic>
#include <cerrno>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <deque>
#include <filesystem>
#include <limits>
#include <mutex>
#include <new>
#include <string>
#include <string_view>
#include <unordered_set>
#include <utility>
#include <vector>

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
GDExtensionInterfaceStringToUtf8Chars fn_str_to_utf8 = nullptr;
GDExtensionInterfaceVariantGetPtrDestructor fn_get_destructor = nullptr;
GDExtensionInterfaceVariantGetPtrConstructor fn_get_constructor = nullptr;
GDExtensionInterfaceVariantGetPtrBuiltinMethod fn_get_builtin_method = nullptr;
GDExtensionInterfaceGetVariantFromTypeConstructor fn_var_from_type = nullptr;
GDExtensionInterfaceGetVariantToTypeConstructor fn_type_from_var = nullptr;
GDExtensionInterfacePackedByteArrayOperatorIndex fn_pba_index = nullptr;
GDExtensionInterfaceClassdbConstructObject2 fn_construct_obj = nullptr;
GDExtensionInterfaceObjectSetInstance fn_obj_set_instance = nullptr;
GDExtensionInterfaceClassdbRegisterExtensionClass2 fn_register_class = nullptr;
GDExtensionInterfaceClassdbRegisterExtensionClassMethod fn_register_method = nullptr;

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
GDExtensionTypeFromVariantConstructorFunc int_from_var = nullptr;
GDExtensionTypeFromVariantConstructorFunc float_from_var = nullptr;
GDExtensionTypeFromVariantConstructorFunc string_from_var = nullptr;
GDExtensionTypeFromVariantConstructorFunc pba_from_var = nullptr;

struct ScopedStringName {
    OpaqueStringName v{};
    explicit ScopedStringName(const char* s) { fn_sn_new(&v, s); }
    ~ScopedStringName() { if (dtor_string_name) dtor_string_name(&v); }
    GDExtensionStringNamePtr ptr() { return &v; }
};

struct ScopedString {
    OpaqueString v{};
    explicit ScopedString(const char* s) { fn_str_new(&v, s); }
    ~ScopedString() { if (dtor_string) dtor_string(&v); }
    GDExtensionStringPtr ptr() { return &v; }
};

std::string variant_to_std_string(GDExtensionConstVariantPtr v) {
    OpaqueString s{};
    string_from_var(&s, const_cast<GDExtensionVariantPtr>(v));
    GDExtensionInt len = fn_str_to_utf8(&s, nullptr, 0);
    std::string out(static_cast<size_t>(len > 0 ? len : 0), '\0');
    if (len > 0) {
        fn_str_to_utf8(&s, out.data(), len);
    }
    dtor_string(&s);
    return out;
}

int64_t variant_to_int64(GDExtensionConstVariantPtr v) {
    int64_t out = 0;
    int_from_var(&out, const_cast<GDExtensionVariantPtr>(v));
    return out;
}

double variant_to_float(GDExtensionConstVariantPtr v) {
    double out = 0.0;
    float_from_var(&out, const_cast<GDExtensionVariantPtr>(v));
    return out;
}

std::vector<uint8_t> variant_to_bytes(GDExtensionConstVariantPtr v) {
    OpaquePackedByteArray pba{};
    pba_from_var(&pba, const_cast<GDExtensionVariantPtr>(v));
    int64_t sz = 0;
    pba_size_method(&pba, nullptr, &sz, 0);
    std::vector<uint8_t> out(static_cast<size_t>(sz > 0 ? sz : 0));
    if (sz > 0) {
        uint8_t* ptr = fn_pba_index(&pba, 0);
        if (ptr) std::memcpy(out.data(), ptr, static_cast<size_t>(sz));
    }
    dtor_pba(&pba);
    return out;
}

void set_return_bytes(GDExtensionVariantPtr r_ret, const std::vector<uint8_t>& data) {
    OpaquePackedByteArray pba{};
    ctor_pba_default(&pba, nullptr);
    if (!data.empty()) {
        int64_t sz = static_cast<int64_t>(data.size());
        GDExtensionConstTypePtr args[1] = { &sz };
        int64_t err = 0;
        pba_resize_method(&pba, args, &err, 1);
        uint8_t* dst = fn_pba_index(&pba, 0);
        if (dst) std::memcpy(dst, data.data(), data.size());
    }
    var_from_pba(r_ret, &pba);
    dtor_pba(&pba);
}

void set_return_string(GDExtensionVariantPtr r_ret, const std::string& str) {
    OpaqueString s{};
    fn_str_new(&s, str.c_str());
    var_from_string(r_ret, &s);
    dtor_string(&s);
}

void set_return_bool(GDExtensionVariantPtr r_ret, bool val) {
    GDExtensionBool b = val ? 1 : 0;
    var_from_bool(r_ret, &b);
}

void set_return_int(GDExtensionVariantPtr r_ret, int64_t val) {
    var_from_int(r_ret, &val);
}

void set_return_float(GDExtensionVariantPtr r_ret, double val) {
    var_from_float(r_ret, &val);
}

void set_return_raw_bytes(GDExtensionVariantPtr r_ret, const uint8_t* data, size_t len) {
    OpaquePackedByteArray pba{};
    ctor_pba_default(&pba, nullptr);
    if (data && len > 0) {
        int64_t sz = static_cast<int64_t>(len);
        GDExtensionConstTypePtr args[1] = { &sz };
        int64_t err = 0;
        pba_resize_method(&pba, args, &err, 1);
        uint8_t* dst = fn_pba_index(&pba, 0);
        if (dst) std::memcpy(dst, data, len);
    }
    var_from_pba(r_ret, &pba);
    dtor_pba(&pba);
}

// Variant owns the FileAccess RefCounted for the complete decoder lifetime.
// Each decoder/worker opens its own handle; there is no shared seek position.
struct FileVariant {
    alignas(8) uint8_t data[40]{};
    FileVariant() = default;
    FileVariant(const FileVariant&) = delete;
    ~FileVariant() { destroy(data); }
    static inline GDExtensionInterfaceVariantDestroy destroy;
};

struct GodotReader final : urgal::Reader {
    FileVariant file;
    static inline GDExtensionInterfaceVariantCall call;
    static inline GDExtensionInterfaceVariantGetType type;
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
        invoke(bind, nullptr, args, 2, reader->file.data, &error);
        if (error.error || type(reader->file.data) != GDEXTENSION_VARIANT_TYPE_OBJECT) return {};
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
        call(file.data, name.ptr(), nullptr, 0, output.data, &error);
        return !error.error && type(output.data) == GDEXTENSION_VARIANT_TYPE_INT ?
            variant_to_int64(output.data) : -1;
    }

    bool seek(uint64_t offset) override {
        if (offset > length) return false;
        ScopedStringName method("seek");
        FileVariant position, result;
        set_return_int(position.data, static_cast<int64_t>(offset));
        GDExtensionConstVariantPtr args[] = {position.data};
        GDExtensionCallError error{};
        call(file.data, method.ptr(), args, 1, result.data, &error);
        return !error.error && integer_method("get_position") == static_cast<int64_t>(offset);
    }

    size_t read(uint8_t* dst, size_t count) override {
        ScopedStringName method("get_buffer");
        size_t total = 0;
        while (total < count) {
            FileVariant amount, buffer;
            const auto chunk = std::min<size_t>(count - total, 1024 * 1024);
            set_return_int(amount.data, chunk);
            GDExtensionConstVariantPtr args[] = {amount.data};
            GDExtensionCallError error{};
            call(file.data, method.ptr(), args, 1, buffer.data, &error);
            if (error.error || type(buffer.data) != GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY) break;
            auto bytes = variant_to_bytes(buffer.data);
            if (bytes.empty() || bytes.size() > chunk) break;
            std::memcpy(dst + total, bytes.data(), bytes.size());
            total += bytes.size();
        }
        return total;
    }
};

// Dummy instance struct for RefCounted UrgalHyCodec
struct UrgalHyCodecInstance {
    int magic = 0x5552474C;
};

GDExtensionObjectPtr hy_codec_create(void* /*userdata*/) {
    ScopedStringName parent("RefCounted");
    ScopedStringName cls("UrgalHyCodec");
    GDExtensionObjectPtr obj = fn_construct_obj(parent.ptr());
    auto* inst = new UrgalHyCodecInstance();
    fn_obj_set_instance(obj, cls.ptr(), inst);
    return obj;
}

void hy_codec_free(void* /*userdata*/, GDExtensionClassInstancePtr instance) {
    delete static_cast<UrgalHyCodecInstance*>(instance);
}

// Method callbacks
// Uniform seven-bit crossfade between equal-sized immutable RGBA frames.
void call_crossfade_rgba(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 3) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto src = variant_to_bytes(args[0]);
    const auto dst = variant_to_bytes(args[1]);
    const auto weight = variant_to_int64(args[2]);
    if (src.size() != dst.size() || src.size() % 4 || weight < 0 || weight > 128) {
        set_return_bytes(r_ret, {});
        return;
    }
    const int mix = static_cast<int>(weight);
    for (size_t i = 0; i < src.size(); ++i)
        src[i] = (src[i] * (128 - mix) + dst[i] * mix) >> 7;
    set_return_bytes(r_ret, src);
}


// Per-pixel variant of the same Q7 blend. Mask interpretation belongs
// to the caller; the native operation only translates indices to weights.
void call_masked_crossfade_q7_rgba(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 4) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto src = variant_to_bytes(args[0]);
    const auto dst = variant_to_bytes(args[1]);
    const auto mask = variant_to_bytes(args[2]);
    const auto weights = variant_to_bytes(args[3]);
    if (!urgal::rgba::masked_crossfade_q7(src, dst, mask, weights)) {
        set_return_bytes(r_ret, {});
        return;
    }
    set_return_bytes(r_ret, src);
}


void call_partial_alpha_rgba(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 3) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto dst = variant_to_bytes(args[0]);
    const auto src = variant_to_bytes(args[1]);
    if (!urgal::rgba::partial_alpha(dst, src, variant_to_int64(args[2])))
        dst.clear();
    set_return_bytes(r_ret, dst);
}

void call_actor_alpha_q7_rgba(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 4) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto dst = variant_to_bytes(args[0]);
    const auto src = variant_to_bytes(args[1]);
    if (!urgal::rgba::actor_alpha_q7(dst, src, variant_to_int64(args[2]), variant_to_int64(args[3])))
        dst.clear();
    set_return_bytes(r_ret, dst);
}

// Novel tone: scale channels, quantize to RGB565, then expand back
// to RGBA8. This differs from halving 8-bit bytes. Preserve source alpha.
void call_half_rgb565_rgba(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 3) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto data = variant_to_bytes(args[0]);
    const auto width = variant_to_int64(args[1]);
    const auto height = variant_to_int64(args[2]);
    const auto tone = argc == 4 ? variant_to_int64(args[3]) : 64;
    const size_t pixels = data.size() / 4;
    if (tone < 0 || tone > 128 || width <= 0 || height <= 0 || data.size() % 4 ||
        pixels % static_cast<uint64_t>(width) || pixels / static_cast<uint64_t>(width) != static_cast<uint64_t>(height)) {
        set_return_bytes(r_ret, {});
        return;
    }
    for (size_t i = 0; i < data.size(); i += 4) {
        const int red = (data[i] * tone) >> 10;
        const int green = (data[i + 1] * tone) >> 9;
        const int blue = (data[i + 2] * tone) >> 10;
        data[i] = (red << 3) | (red >> 2);
        data[i + 1] = (green << 2) | (green >> 4);
        data[i + 2] = (blue << 3) | (blue >> 2);
    }
    set_return_bytes(r_ret, data);
}


void call_crc16(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 1) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto data = variant_to_bytes(args[0]);
    uint16_t c = urgal::hy::crc16(data.data(), data.size());
    set_return_int(r_ret, static_cast<int64_t>(c));
}

void call_cocotte_decode(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 2) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto data = variant_to_bytes(args[0]);
    int64_t expected = variant_to_int64(args[1]);
    auto out = urgal::hy::cocotte_decode(data.data(), data.size(), static_cast<size_t>(expected > 0 ? expected : 0));
    set_return_bytes(r_ret, out);
}

void call_mariel_decode(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 2) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto data = variant_to_bytes(args[0]);
    int64_t expected = variant_to_int64(args[1]);
    auto out = urgal::hy::mariel_decode(data.data(), data.size(), static_cast<size_t>(expected > 0 ? expected : 0));
    set_return_bytes(r_ret, out);
}

// RGBA snapshots, one grayscale rule byte per pixel. The brightest part of
// the rule reveals the destination first; never reuse a blended frame as input.
void call_rule_blend_rgba(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 4) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto out = variant_to_bytes(args[0]);
    const auto dst = variant_to_bytes(args[1]);
    const auto rule = variant_to_bytes(args[2]);
    const auto step = variant_to_int64(args[3]);
    if (out.size() != dst.size() || out.size() % 4 || out.size() / 4 != rule.size()
        || step < 0 || step > 255) {
        set_return_bytes(r_ret, {});
        return;
    }
    const int threshold = 240 - static_cast<int>(step);
    for (size_t p = 0; p < rule.size(); ++p) {
        const int level = rule[p] - threshold;
        if (level <= 0 || step == 0) continue;
        if (level >= 15) {
            std::memcpy(&out[p * 4], &dst[p * 4], 4);
            continue;
        }
        // Native scalar 4C5554 uses a seven-bit alpha and arithmetic shift.
        const int weight = (level * 17 + 1) >> 1;
        for (size_t c = p * 4; c < p * 4 + 4; ++c)
            out[c] = (out[c] * (128 - weight) + dst[c] * weight) >> 7;
    }
    set_return_bytes(r_ret, out);
}

void call_mariel_encode(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 1) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto data = variant_to_bytes(args[0]);
    auto out = urgal::hy::mariel_encode(data.data(), data.size());
    set_return_bytes(r_ret, out);
}

void call_not_coding(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 1) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto data = variant_to_bytes(args[0]);
    auto out = urgal::hy::not_coding(data.data(), data.size());
    set_return_bytes(r_ret, out);
}

void call_range_encode(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 1) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto data = variant_to_bytes(args[0]);
    auto out = urgal::hy::range_encode(data.data(), data.size());
    set_return_bytes(r_ret, out);
}

void call_range_decode(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 2) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto data = variant_to_bytes(args[0]);
    int64_t expected = variant_to_int64(args[1]);
    auto out = urgal::hy::range_decode(data.data(), data.size(), static_cast<size_t>(expected > 0 ? expected : 0));
    set_return_bytes(r_ret, out);
}

void call_decode_ms_adpcm_mono(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 2) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    const auto data = variant_to_bytes(args[0]);
    set_return_bytes(r_ret, urgal::hy::decode_ms_adpcm_mono(data.data(), data.size(), variant_to_int64(args[1])));
}

void call_decode_adp1_pcm(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 1) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto data = variant_to_bytes(args[0]);
    auto res = urgal::hy::decode_adp1(data.data(), data.size());
    std::vector<uint8_t> pcm_bytes(res.pcm.size() * 2);
    if (!res.pcm.empty()) {
        std::memcpy(pcm_bytes.data(), res.pcm.data(), pcm_bytes.size());
    }
    set_return_bytes(r_ret, pcm_bytes);
}

void call_hypack_list_tsv(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 1) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto path = variant_to_std_string(args[0]);
    urgal::hy::HyPackArchive pak;
    if (!pak.open(path)) {
        set_return_string(r_ret, "");
        return;
    }
    set_return_string(r_ret, pak.to_tsv_manifest());
}

void call_hypack_has_entry(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 2) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    urgal::hy::HyPackArchive pak;
    set_return_int(r_ret, pak.open(variant_to_std_string(args[0])) && pak.find_entry(variant_to_std_string(args[1])) ? 1 : 0);
}

void call_hypack_read_entry(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 2) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto path = variant_to_std_string(args[0]);
    auto entry = variant_to_std_string(args[1]);
    urgal::hy::HyPackArchive pak;
    if (!pak.open(path)) {
        set_return_bytes(r_ret, {});
        return;
    }
    // Use this open archive's exact lookup result, not a cached TSV
    // manifest: both input allocation and decompression must fit the cap.
    if (argc == 3) {
        const int64_t limit = variant_to_int64(args[2]);
        const auto* item = pak.find_entry(entry);
        if (!item || limit <= 0 || !item->usize || !item->psize ||
            item->usize > limit || item->psize > limit) {
            set_return_bytes(r_ret, {});
            return;
        }
        auto bytes = pak.read_entry(*item, true);
        if (bytes.size() != item->usize) bytes.clear();
        set_return_bytes(r_ret, bytes);
        return;
    }
    auto out = pak.read_file(entry, true);
    set_return_bytes(r_ret, out);
}


struct UrgalEntisCodecInstance { int magic = 0x454E5453; };

GDExtensionObjectPtr entis_codec_create(void*) {
    ScopedStringName parent("RefCounted");
    ScopedStringName cls("UrgalEntisCodec");
    GDExtensionObjectPtr obj = fn_construct_obj(parent.ptr());
    fn_obj_set_instance(obj, cls.ptr(), new UrgalEntisCodecInstance());
    return obj;
}

void entis_codec_free(void*, GDExtensionClassInstancePtr inst) {
    delete static_cast<UrgalEntisCodecInstance*>(inst);
}

void call_entis_is_magic(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 1) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto data = variant_to_bytes(args[0]);
    set_return_int(r_ret, urgal::entis::is_entis_magic(data.data(), data.size()) ? 1 : 0);
}

void call_entis_noa_list_tsv(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 1) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto path = variant_to_std_string(args[0]);
    urgal::entis::NoaArchive noa;
    if (!noa.open(path)) { set_return_string(r_ret, ""); return; }
    set_return_string(r_ret, noa.to_tsv_manifest());
}

void call_entis_eri_info(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 1) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto data = variant_to_bytes(args[0]);
    auto info = urgal::entis::inspect_eri_header(data.data(), data.size());
    std::string out = info.valid
        ? (std::to_string(info.width) + "x" + std::to_string(info.height) + "x" + std::to_string(info.bpp))
        : "";
    set_return_string(r_ret, out);
}


// Native clean-room MPEG-1 PS + Video + MP2 Audio Decoder instance (Google Highway SIMD)
struct UrgalMpeg1DecoderInstance {
    urgal::mpeg1::UrgalMpeg1DecoderCore core;
    std::vector<uint8_t> rgba_buf;
    std::vector<int16_t> pcm_buf;
};

GDExtensionObjectPtr mpeg1_decoder_create(void* /*userdata*/) {
    ScopedStringName parent("RefCounted");
    ScopedStringName cls("UrgalMpeg1Decoder");
    GDExtensionObjectPtr obj = fn_construct_obj(parent.ptr());
    auto* inst = new UrgalMpeg1DecoderInstance();
    fn_obj_set_instance(obj, cls.ptr(), inst);
    return obj;
}

void mpeg1_decoder_free(void* /*userdata*/, GDExtensionClassInstancePtr instance) {
    delete static_cast<UrgalMpeg1DecoderInstance*>(instance);
}

void call_mpeg1_open_file(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 1) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto* inst = static_cast<UrgalMpeg1DecoderInstance*>(instance);
    auto path = variant_to_std_string(args[0]);
    set_return_int(r_ret, inst->core.open(path) ? 1 : 0);
}

void call_mpeg1_close(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    auto* inst = static_cast<UrgalMpeg1DecoderInstance*>(instance);
    inst->core.close();
    set_return_int(r_ret, 1);
}

void call_mpeg1_seek_start(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    auto* inst = static_cast<UrgalMpeg1DecoderInstance*>(instance);
    set_return_int(r_ret, inst->core.seek_start() ? 1 : 0);
}

void call_mpeg1_get_width(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    set_return_int(r_ret, static_cast<UrgalMpeg1DecoderInstance*>(instance)->core.width());
}

void call_mpeg1_get_height(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    set_return_int(r_ret, static_cast<UrgalMpeg1DecoderInstance*>(instance)->core.height());
}

void call_mpeg1_get_fps(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    set_return_float(r_ret, static_cast<UrgalMpeg1DecoderInstance*>(instance)->core.fps());
}

void call_mpeg1_get_sample_rate(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    set_return_int(r_ret, static_cast<UrgalMpeg1DecoderInstance*>(instance)->core.sample_rate());
}

void call_mpeg1_get_video_pts(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    set_return_float(r_ret, static_cast<UrgalMpeg1DecoderInstance*>(instance)->core.video_pts());
}

void call_mpeg1_get_simd_target(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    set_return_string(r_ret, static_cast<UrgalMpeg1DecoderInstance*>(instance)->core.simd_target());
}

void call_mpeg1_decode_video_frame_rgba(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    auto* inst = static_cast<UrgalMpeg1DecoderInstance*>(instance);
    if (inst->core.decode_video_frame_rgba(inst->rgba_buf)) {
        set_return_bytes(r_ret, inst->rgba_buf);
    } else {
        set_return_raw_bytes(r_ret, nullptr, 0);
    }
}

void call_mpeg1_decode_audio_pcm(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    auto* inst = static_cast<UrgalMpeg1DecoderInstance*>(instance);
    size_t min_samples = 1152;
    if (argc >= 1) {
        int64_t req = variant_to_int64(args[0]);
        if (req > 0) min_samples = static_cast<size_t>(req);
    }
    size_t got = inst->core.decode_audio_pcm(inst->pcm_buf, min_samples);
    if (got > 0 && !inst->pcm_buf.empty()) {
        set_return_raw_bytes(r_ret, reinterpret_cast<const uint8_t*>(inst->pcm_buf.data()), inst->pcm_buf.size() * sizeof(int16_t));
    } else {
        set_return_raw_bytes(r_ret, nullptr, 0);
    }
}


// ============================================================================
// UrgalCoreHost — Dynamic Layer-2 Engine Core Host Bridge (zero-gdext)
// ============================================================================

namespace core_host {

namespace fs = std::filesystem;

constexpr uint32_t kMaxAudioFramesPerPull = 1048576u;
constexpr uint32_t kMaxFramebufferDim = 16384u;
constexpr size_t kMaxRenderIrBytes = 64u * 1024u * 1024u;
constexpr size_t kMaxMessageBoxes = 1024u;

template <typename Fn>
struct ScopeGuard {
    Fn fn;
    explicit ScopeGuard(Fn f) noexcept : fn(std::move(f)) {}
    ScopeGuard(const ScopeGuard&) = delete;
    ScopeGuard& operator=(const ScopeGuard&) = delete;
    ~ScopeGuard() noexcept { fn(); }
};

bool checked_add_i64(int64_t a, int64_t b, int64_t& out) noexcept {
    if (b > 0 && a > std::numeric_limits<int64_t>::max() - b) return false;
    if (b < 0 && a < std::numeric_limits<int64_t>::min() - b) return false;
    out = a + b;
    return true;
}

bool is_path_within_root(const fs::path& canon_root, const fs::path& canon_target, bool allow_equal) noexcept {
    auto r_it = canon_root.begin();
    auto r_end = canon_root.end();
    auto t_it = canon_target.begin();
    auto t_end = canon_target.end();
    while (r_it != r_end) {
        if (r_it->empty() || *r_it == ".") {
            ++r_it;
            continue;
        }
        while (t_it != t_end && (t_it->empty() || *t_it == ".")) {
            ++t_it;
        }
        if (t_it == t_end || *r_it != *t_it) {
            return false;
        }
        ++r_it;
        ++t_it;
    }
    while (t_it != t_end && (t_it->empty() || *t_it == ".")) {
        ++t_it;
    }
    return allow_equal || (t_it != t_end);
}

struct HostVfsFile {
    std::FILE* fp = nullptr;
    uint64_t size = 0;
    uint64_t pos = 0;
};

bool has_embedded_nul(const std::string& s) noexcept {
    return s.find('\0') != std::string::npos;
}

bool sanitize_relative_path(const char* raw_utf8, std::string& out_rel, bool allow_empty) {
    out_rel.clear();
    if (!raw_utf8) return false;
    std::string_view sv(raw_utf8);
    if (sv.empty()) return allow_empty;
    if (sv.front() == '/' || sv.front() == '\\') return false;

    std::string norm;
    norm.reserve(sv.size());
    for (char c : sv) {
        if (c == '\0' || c == ':') return false;
        norm.push_back(c == '\\' ? '/' : c);
    }
    while (allow_empty && !norm.empty() && norm.back() == '/') {
        norm.pop_back();
    }
    if (norm.empty()) return allow_empty;
    if (norm.back() == '/') return false;

    size_t start = 0;
    while (start <= norm.size()) {
        size_t slash = norm.find('/', start);
        size_t len = (slash == std::string::npos) ? (norm.size() - start) : (slash - start);
        std::string_view seg(norm.data() + start, len);
        if (seg.empty() || seg == "." || seg == "..") {
            return false;
        }
        if (slash == std::string::npos) break;
        start = slash + 1;
    }

    out_rel = std::move(norm);
    return true;
}

int32_t map_fs_error(const std::error_code& ec) noexcept {
    if (!ec) return 0;
    int v = ec.value();
    return v > 0 ? -v : -EIO;
}

int64_t file_time_to_unix_ms(const fs::file_time_type& ft) noexcept {
    using namespace std::chrono;
    auto sctp = time_point_cast<milliseconds>(ft - fs::file_time_type::clock::now() + system_clock::now());
    return static_cast<int64_t>(sctp.time_since_epoch().count());
}

} // namespace core_host

struct UrgalCoreHostInstance {
    const UrgalCoreApiV1* api = nullptr;
    UrgalCoreInstance* core_instance = nullptr;
    std::string last_error;
    std::string game_dir;
    std::string save_dir;
    std::string overlay_dir;
    UrgalVfsV1 vfs{};
    UrgalHostCallbacksV1 host_cb{};
    std::mutex msg_mutex;
    std::deque<std::string> message_boxes;
    uint32_t fb_width = 0;
    uint32_t fb_height = 0;
    uint64_t frame_index = 0;
    std::atomic<uint64_t> virtual_clock_us{0};

    ~UrgalCoreHostInstance() {
        destroy_instance();
    }

    void destroy_instance() {
        if (core_instance && api && api->destroy) {
            api->destroy(core_instance);
        }
        core_instance = nullptr;
        fb_width = 0;
        fb_height = 0;
        frame_index = 0;
        virtual_clock_us.store(0u, std::memory_order_relaxed);
        {
            std::lock_guard<std::mutex> lk(msg_mutex);
            message_boxes.clear();
        }
    }

    bool resolve_read_path(const std::string& rel, std::filesystem::path& out_path, bool& out_from_overlay) const {
        std::error_code ec;
        if (!overlay_dir.empty()) {
            std::filesystem::path cand = rel.empty()
                ? std::filesystem::path(overlay_dir)
                : (std::filesystem::path(overlay_dir) / std::filesystem::path(rel));
            if (std::filesystem::exists(cand, ec) && !ec) {
                out_path = std::move(cand);
                out_from_overlay = true;
                return true;
            }
        }
        if (!game_dir.empty()) {
            ec.clear();
            std::filesystem::path cand = rel.empty()
                ? std::filesystem::path(game_dir)
                : (std::filesystem::path(game_dir) / std::filesystem::path(rel));
            if (std::filesystem::exists(cand, ec) && !ec) {
                out_path = std::move(cand);
                out_from_overlay = false;
                return true;
            }
        }
        return false;
    }

    const std::string& writable_root() const noexcept {
        return save_dir;
    }
};

namespace core_host {

int32_t vfs_stat(void* ctx, const char* path_utf8, UrgalVfsStat* out_stat) {
    if (!ctx || !path_utf8 || !out_stat) return -EINVAL;
    auto* host = static_cast<UrgalCoreHostInstance*>(ctx);
    std::string rel;
    if (!sanitize_relative_path(path_utf8, rel, true)) return -EINVAL;

    fs::path resolved;
    bool from_overlay = false;
    if (!host->resolve_read_path(rel, resolved, from_overlay)) return -ENOENT;

    std::error_code ec;
    fs::file_status st = fs::status(resolved, ec);
    if (ec) return map_fs_error(ec);

    out_stat->kind = URGAL_VFS_KIND_NONE;
    out_stat->flags = from_overlay ? (URGAL_VFS_FLAG_READONLY | URGAL_VFS_FLAG_FROM_OVERLAY_PATCH) : 0u;
    out_stat->size_bytes = 0u;
    out_stat->mtime_unix_ms = 0;

    if (fs::is_regular_file(st)) {
        out_stat->kind = URGAL_VFS_KIND_FILE;
        uint64_t sz = fs::file_size(resolved, ec);
        if (!ec) out_stat->size_bytes = sz;
    } else if (fs::is_directory(st)) {
        out_stat->kind = URGAL_VFS_KIND_DIR;
    } else {
        return -ENOENT;
    }

    ec.clear();
    auto mtime = fs::last_write_time(resolved, ec);
    if (!ec) out_stat->mtime_unix_ms = file_time_to_unix_ms(mtime);
    return 0;
}

int32_t vfs_read_dir(void* ctx, const char* path_utf8, UrgalVfsDirEntryCb cb, void* cb_user) {
    if (!ctx || !path_utf8 || !cb) return -EINVAL;
    auto* host = static_cast<UrgalCoreHostInstance*>(ctx);
    std::string rel;
    if (!sanitize_relative_path(path_utf8, rel, true)) return -EINVAL;

    std::vector<fs::path> dirs;
    std::error_code ec;
    if (!host->overlay_dir.empty()) {
        fs::path ov = rel.empty() ? fs::path(host->overlay_dir) : (fs::path(host->overlay_dir) / rel);
        if (fs::is_directory(ov, ec) && !ec) dirs.push_back(std::move(ov));
    }
    if (!host->game_dir.empty()) {
        ec.clear();
        fs::path gd = rel.empty() ? fs::path(host->game_dir) : (fs::path(host->game_dir) / rel);
        if (fs::is_directory(gd, ec) && !ec) dirs.push_back(std::move(gd));
    }
    if (dirs.empty()) return -ENOENT;

    std::unordered_set<std::string> seen;
    for (const auto& d : dirs) {
        ec.clear();
        fs::directory_iterator it(d, ec);
        if (ec) return map_fs_error(ec);
        fs::directory_iterator end;
        while (it != end) {
            const auto& entry = *it;
            std::string name = entry.path().filename().string();
            if (!name.empty() && seen.insert(name).second) {
                uint32_t kind = URGAL_VFS_KIND_NONE;
                std::error_code st_ec;
                if (entry.is_regular_file(st_ec) && !st_ec) {
                    kind = URGAL_VFS_KIND_FILE;
                } else if (entry.is_directory(st_ec) && !st_ec) {
                    kind = URGAL_VFS_KIND_DIR;
                }
                if (kind != URGAL_VFS_KIND_NONE) {
                    if (cb(cb_user, name.c_str(), static_cast<uint32_t>(name.size()), kind) != 0) {
                        return 0;
                    }
                }
            }
            it.increment(ec);
            if (ec) return map_fs_error(ec);
        }
    }
    return 0;
}

int32_t vfs_open_read(void* ctx, const char* path_utf8, UrgalVfsFileHandle* out_handle) {
    if (!ctx || !path_utf8 || !out_handle) return -EINVAL;
    out_handle->opaque = nullptr;
    auto* host = static_cast<UrgalCoreHostInstance*>(ctx);
    std::string rel;
    if (!sanitize_relative_path(path_utf8, rel, false)) return -EINVAL;

    fs::path resolved;
    bool from_overlay = false;
    if (!host->resolve_read_path(rel, resolved, from_overlay)) return -ENOENT;

    std::error_code ec;
    if (!fs::is_regular_file(resolved, ec) || ec) return -ENOENT;
    uint64_t fsize = fs::file_size(resolved, ec);
    if (ec) return map_fs_error(ec);

    std::FILE* fp = std::fopen(resolved.string().c_str(), "rb");
    if (!fp) return errno > 0 ? -errno : -EIO;

    out_handle->opaque = new HostVfsFile{fp, fsize, 0};
    return 0;
}

int64_t vfs_file_read(void*, UrgalVfsFileHandle handle, uint8_t* dst, size_t len) {
    auto* f = static_cast<HostVfsFile*>(handle.opaque);
    if (!f || !f->fp) return -EBADF;
    if (len == 0) return 0;
    if (!dst) return -EINVAL;

    constexpr size_t kMaxI64 = static_cast<size_t>(std::numeric_limits<int64_t>::max());
    size_t req = len > kMaxI64 ? kMaxI64 : len;
    size_t got = std::fread(dst, 1, req, f->fp);
    if (got == 0 && std::ferror(f->fp)) {
        return -EIO;
    }
    f->pos += got;
    return static_cast<int64_t>(got);
}

int64_t vfs_file_seek(void*, UrgalVfsFileHandle handle, int64_t offset, uint32_t origin) {
    auto* f = static_cast<HostVfsFile*>(handle.opaque);
    if (!f || !f->fp) return -EBADF;
    constexpr uint64_t kMaxI64 = static_cast<uint64_t>(std::numeric_limits<int64_t>::max());
    if (f->pos > kMaxI64 || f->size > kMaxI64) return -EOVERFLOW;

    int64_t base = 0;
    if (origin == URGAL_VFS_SEEK_SET) base = 0;
    else if (origin == URGAL_VFS_SEEK_CUR) base = static_cast<int64_t>(f->pos);
    else if (origin == URGAL_VFS_SEEK_END) base = static_cast<int64_t>(f->size);
    else return -EINVAL;

    int64_t next = 0;
    if (!checked_add_i64(base, offset, next)) return -EOVERFLOW;
    if (next < 0 || static_cast<uint64_t>(next) > f->size) return -EINVAL;

#if defined(_WIN32)
    if (_fseeki64(f->fp, next, SEEK_SET) != 0) return -EIO;
#else
    if (fseeko(f->fp, static_cast<off_t>(next), SEEK_SET) != 0) return -EIO;
#endif
    f->pos = static_cast<uint64_t>(next);
    return next;
}

void vfs_file_close(void*, UrgalVfsFileHandle handle) {
    auto* f = static_cast<HostVfsFile*>(handle.opaque);
    if (!f) return;
    if (f->fp) std::fclose(f->fp);
    delete f;
}

int32_t vfs_read_all(void* ctx, const char* path_utf8, UrgalVfsAllocCb alloc_cb, void* cb_user) {
    if (!ctx || !path_utf8 || !alloc_cb) return -EINVAL;
    UrgalVfsFileHandle handle{nullptr};
    int32_t rc = vfs_open_read(ctx, path_utf8, &handle);
    if (rc != 0) return rc;

    auto* f = static_cast<HostVfsFile*>(handle.opaque);
    if (f->size > static_cast<uint64_t>(std::numeric_limits<size_t>::max())) {
        vfs_file_close(ctx, handle);
        return -EOVERFLOW;
    }
    const size_t sz = static_cast<size_t>(f->size);
    uint8_t* ptr = nullptr;
    int32_t arc = alloc_cb(cb_user, sz, &ptr);
    if (arc != 0 || (sz > 0 && !ptr)) {
        vfs_file_close(ctx, handle);
        return arc != 0 ? arc : -ENOMEM;
    }
    size_t total = 0;
    while (total < sz) {
        int64_t n = vfs_file_read(ctx, handle, ptr + total, sz - total);
        if (n <= 0) {
            vfs_file_close(ctx, handle);
            return n < 0 ? static_cast<int32_t>(n) : -EIO;
        }
        total += static_cast<size_t>(n);
    }
    vfs_file_close(ctx, handle);
    return 0;
}

int32_t resolve_writable_path(
    const UrgalCoreHostInstance* host,
    const char* path_utf8,
    bool allow_empty,
    fs::path& out_dst
) {
    const std::string& root = host->writable_root();
    if (root.empty()) return -EROFS;

    std::string rel;
    if (!sanitize_relative_path(path_utf8, rel, allow_empty)) return -EINVAL;

    std::error_code ec;
    fs::path root_path(root);
    fs::path canon_root = fs::weakly_canonical(root_path, ec);
    if (ec) return map_fs_error(ec);
    if (canon_root.empty()) return -EINVAL;

    fs::path cand = rel.empty() ? root_path : (root_path / fs::path(rel));
    ec.clear();
    fs::path canon_dst = fs::weakly_canonical(cand, ec);
    if (ec) return map_fs_error(ec);
    if (canon_dst.empty()) return -EINVAL;

    if (!is_path_within_root(canon_root, canon_dst, allow_empty && rel.empty())) {
        return -EACCES;
    }
    out_dst = std::move(canon_dst);
    return 0;
}

int32_t vfs_write_all(void* ctx, const char* path_utf8, const uint8_t* data, size_t len) {
    if (!ctx || !path_utf8) return -EINVAL;
    if (len > 0 && !data) return -EINVAL;
    auto* host = static_cast<UrgalCoreHostInstance*>(ctx);

    fs::path dst;
    int32_t rc = resolve_writable_path(host, path_utf8, false, dst);
    if (rc != 0) return rc;

    std::error_code ec;
    if (dst.has_parent_path()) {
        fs::create_directories(dst.parent_path(), ec);
        if (ec) return map_fs_error(ec);
    }
    std::FILE* fp = std::fopen(dst.string().c_str(), "wb");
    if (!fp) return errno > 0 ? -errno : -EIO;
    size_t written = len > 0 ? std::fwrite(data, 1, len, fp) : 0;
    int close_rc = std::fclose(fp);
    if (written != len || close_rc != 0) return -EIO;
    return 0;
}

int32_t vfs_create_dir_all(void* ctx, const char* path_utf8) {
    if (!ctx || !path_utf8) return -EINVAL;
    auto* host = static_cast<UrgalCoreHostInstance*>(ctx);

    fs::path dst;
    int32_t rc = resolve_writable_path(host, path_utf8, true, dst);
    if (rc != 0) return rc;

    std::error_code ec;
    fs::create_directories(dst, ec);
    return map_fs_error(ec);
}

int32_t vfs_remove_file(void* ctx, const char* path_utf8) {
    if (!ctx || !path_utf8) return -EINVAL;
    auto* host = static_cast<UrgalCoreHostInstance*>(ctx);

    fs::path dst;
    int32_t rc = resolve_writable_path(host, path_utf8, false, dst);
    if (rc != 0) return rc;

    std::error_code ec;
    bool removed = fs::remove(dst, ec);
    if (ec) return map_fs_error(ec);
    return removed ? 0 : -ENOENT;
}

int32_t vfs_remove_dir_all(void* ctx, const char* path_utf8) {
    if (!ctx || !path_utf8) return -EINVAL;
    auto* host = static_cast<UrgalCoreHostInstance*>(ctx);

    fs::path dst;
    int32_t rc = resolve_writable_path(host, path_utf8, false, dst);
    if (rc != 0) return rc;

    std::error_code ec;
    auto count = fs::remove_all(dst, ec);
    if (ec) return map_fs_error(ec);
    return count > 0 ? 0 : -ENOENT;
}

int32_t vfs_canonicalize(void*, const char* path_utf8, char* out_buf, size_t out_cap, size_t* out_len) {
    if (!path_utf8) return -EINVAL;
    std::string rel;
    if (!sanitize_relative_path(path_utf8, rel, true)) return -EINVAL;
    if (out_len) *out_len = rel.size();
    if (!out_buf || out_cap == 0) return 0;
    if (rel.size() + 1 > out_cap) return -ERANGE;
    if (!rel.empty()) std::memcpy(out_buf, rel.data(), rel.size());
    out_buf[rel.size()] = '\0';
    return 0;
}

void host_log(void* user_data, uint32_t level, const char* msg_utf8, size_t msg_len) {
    if (!user_data || !msg_utf8 || msg_len == 0) return;
    auto* host = static_cast<UrgalCoreHostInstance*>(user_data);
    if (level >= static_cast<uint32_t>(URGAL_LOG_ERROR)) {
        std::lock_guard<std::mutex> lk(host->msg_mutex);
        if (host->message_boxes.size() >= kMaxMessageBoxes) {
            host->message_boxes.pop_front();
        }
        host->message_boxes.emplace_back(msg_utf8, msg_len);
    }
}

uint64_t host_monotonic_time_us(void* user_data) {
    auto* host = static_cast<UrgalCoreHostInstance*>(user_data);
    if (host) {
        const uint64_t vclk = host->virtual_clock_us.load(std::memory_order_relaxed);
        if (vclk > 0u) {
            return vclk;
        }
    }
    using namespace std::chrono;
    return static_cast<uint64_t>(duration_cast<microseconds>(steady_clock::now().time_since_epoch()).count());
}

void init_host_tables(UrgalCoreHostInstance* host) {
    host->vfs = UrgalVfsV1{};
    host->vfs.abi_version = URGAL_VFS_ABI_VERSION_1;
    host->vfs.struct_size = static_cast<uint32_t>(sizeof(UrgalVfsV1));
    host->vfs.ctx = host;
    host->vfs.stat = vfs_stat;
    host->vfs.read_dir = vfs_read_dir;
    host->vfs.open_read = vfs_open_read;
    host->vfs.file_read = vfs_file_read;
    host->vfs.file_seek = vfs_file_seek;
    host->vfs.file_close = vfs_file_close;
    host->vfs.read_all = vfs_read_all;
    host->vfs.read_archive_entry = nullptr;
    host->vfs.write_all = vfs_write_all;
    host->vfs.create_dir_all = vfs_create_dir_all;
    host->vfs.remove_file = vfs_remove_file;
    host->vfs.remove_dir_all = vfs_remove_dir_all;
    host->vfs.canonicalize = vfs_canonicalize;

    host->host_cb = UrgalHostCallbacksV1{};
    host->host_cb.struct_size = static_cast<uint32_t>(sizeof(UrgalHostCallbacksV1));
    host->host_cb.reserved = 0u;
    host->host_cb.user_data = host;
    host->host_cb.log = host_log;
    host->host_cb.set_window_title = nullptr;
    host->host_cb.request_quit = nullptr;
    host->host_cb.monotonic_time_us = host_monotonic_time_us;
}

} // namespace core_host

GDExtensionObjectPtr core_host_create(void* /*userdata*/) {
    if (!fn_construct_obj || !fn_obj_set_instance || !fn_sn_new) {
        return nullptr;
    }
    ScopedStringName parent("RefCounted");
    ScopedStringName cls("UrgalCoreHost");
    GDExtensionObjectPtr obj = fn_construct_obj(parent.ptr());
    if (!obj) {
        return nullptr;
    }
    auto* inst = new (std::nothrow) UrgalCoreHostInstance();
    if (!inst) {
        return nullptr;
    }
    core_host::init_host_tables(inst);
    fn_obj_set_instance(obj, cls.ptr(), inst);
    return obj;
}

void core_host_free(void* /*userdata*/, GDExtensionClassInstancePtr instance) {
    delete static_cast<UrgalCoreHostInstance*>(instance);
}

void call_core_host_load_core(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 1) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    std::string path = variant_to_std_string(args[0]);
    if (path.empty() || core_host::has_embedded_nul(path)) {
        inst->last_error = "load_core: invalid library path";
        set_return_bool(r_ret, false);
        return;
    }
    auto res = urgal::UrgalCoreLoader::instance().load(path);
    if (!res.ok()) {
        inst->last_error = res.error;
        set_return_bool(r_ret, false);
        return;
    }
    if (inst->api != res.api) {
        inst->destroy_instance();
        inst->api = res.api;
    }
    inst->last_error.clear();
    set_return_bool(r_ret, true);
}

void call_core_host_load_core_from_dirs(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 2) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    std::string base_name = variant_to_std_string(args[0]);
    std::string csv = variant_to_std_string(args[1]);
    if (base_name.empty() || core_host::has_embedded_nul(base_name) || core_host::has_embedded_nul(csv)) {
        inst->last_error = "load_core_from_dirs: invalid base_name or search_dirs_csv";
        set_return_bool(r_ret, false);
        return;
    }
    std::vector<std::string> dirs;
    size_t pos = 0;
    while (pos <= csv.size()) {
        size_t comma = csv.find(',', pos);
        std::string item = (comma == std::string::npos) ? csv.substr(pos) : csv.substr(pos, comma - pos);
        size_t b = item.find_first_not_of(" \t\r\n");
        size_t e = item.find_last_not_of(" \t\r\n");
        if (b != std::string::npos && e != std::string::npos) {
            dirs.push_back(item.substr(b, e - b + 1));
        }
        if (comma == std::string::npos) break;
        pos = comma + 1;
    }
    auto res = urgal::UrgalCoreLoader::instance().load_from_search_paths(base_name, dirs);
    if (!res.ok()) {
        inst->last_error = res.error;
        set_return_bool(r_ret, false);
        return;
    }
    if (inst->api != res.api) {
        inst->destroy_instance();
        inst->api = res.api;
    }
    inst->last_error.clear();
    set_return_bool(r_ret, true);
}

void call_core_host_get_last_error(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    if (!inst->last_error.empty()) {
        set_return_string(r_ret, inst->last_error);
        return;
    }
    if (inst->core_instance && inst->api && inst->api->last_error) {
        const char* core_err = inst->api->last_error(inst->core_instance);
        if (core_err && core_err[0] != '\0') {
            set_return_string(r_ret, core_err);
            return;
        }
    }
    set_return_string(r_ret, "");
}

void call_core_host_get_core_name(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    set_return_string(r_ret, (inst->api && inst->api->core_name_utf8) ? inst->api->core_name_utf8 : "");
}

void call_core_host_get_supported_render_modes(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    set_return_int(r_ret, inst->api ? static_cast<int64_t>(inst->api->supported_render_modes) : 0);
}

void call_core_host_set_overlay_dir(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr, GDExtensionCallError* err) {
    if (argc < 1) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    std::string dir = variant_to_std_string(args[0]);
    if (core_host::has_embedded_nul(dir)) {
        inst->last_error = "set_overlay_dir: path contains embedded NUL";
        return;
    }
    inst->overlay_dir = std::move(dir);
}

void call_core_host_create_instance(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 5) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    if (!inst->api) {
        inst->last_error = "create_instance: no core library loaded";
        set_return_bool(r_ret, false);
        return;
    }

    std::string game_dir = variant_to_std_string(args[0]);
    std::string save_dir = variant_to_std_string(args[1]);
    int64_t render_mode = variant_to_int64(args[2]);
    int64_t logical_w = variant_to_int64(args[3]);
    int64_t logical_h = variant_to_int64(args[4]);

    if (core_host::has_embedded_nul(game_dir) || core_host::has_embedded_nul(save_dir)) {
        inst->last_error = "create_instance: path contains embedded NUL";
        set_return_bool(r_ret, false);
        return;
    }
    if (render_mode < 0 || render_mode > 2) {
        inst->last_error = "create_instance: invalid render_mode";
        set_return_bool(r_ret, false);
        return;
    }
    if (logical_w <= 0 || logical_h <= 0 ||
        logical_w > static_cast<int64_t>(core_host::kMaxFramebufferDim) ||
        logical_h > static_cast<int64_t>(core_host::kMaxFramebufferDim)) {
        inst->last_error = "create_instance: invalid logical dimensions";
        set_return_bool(r_ret, false);
        return;
    }

    inst->destroy_instance();
    inst->game_dir = std::move(game_dir);
    inst->save_dir = std::move(save_dir);
    core_host::init_host_tables(inst);

    UrgalCreateDescV1 desc{};
    desc.struct_size = static_cast<uint32_t>(sizeof(UrgalCreateDescV1));
    desc.engine_kind = inst->api->engine_kind;
    desc.nls = static_cast<uint32_t>(URGAL_NLS_SHIFT_JIS);
    desc.render_mode = static_cast<uint32_t>(render_mode);
    desc.viewport_width = static_cast<uint32_t>(logical_w);
    desc.viewport_height = static_cast<uint32_t>(logical_h);
    desc.audio_sample_rate = 48000u;
    desc.audio_channels = 2u;
    desc.game_root_utf8 = inst->game_dir.empty() ? nullptr : inst->game_dir.c_str();
    desc.save_root_utf8 = inst->save_dir.empty() ? nullptr : inst->save_dir.c_str();
    desc.vfs = &inst->vfs;
    desc.host_callbacks = &inst->host_cb;

    UrgalCoreInstance* created = nullptr;
    int32_t rc = inst->api->create(&desc, &created);
    if (rc != URGAL_CORE_OK || !created) {
        inst->last_error = "create_instance: core create failed with status " + std::to_string(rc);
        set_return_bool(r_ret, false);
        return;
    }

    inst->core_instance = created;
    inst->fb_width = static_cast<uint32_t>(logical_w);
    inst->fb_height = static_cast<uint32_t>(logical_h);
    inst->last_error.clear();
    set_return_bool(r_ret, true);
}

void call_core_host_destroy_instance(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr, GDExtensionCallError*) {
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    inst->destroy_instance();
}

void call_core_host_is_instance_active(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    set_return_bool(r_ret, inst->core_instance != nullptr);
}

void call_core_host_step(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 2) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    if (!inst->core_instance || !inst->api || !inst->api->step) {
        inst->last_error = "step: no active core instance";
        set_return_int(r_ret, URGAL_CORE_ERR_INVALID_ARG);
        return;
    }

    int64_t dt_ms = variant_to_int64(args[0]);
    int64_t virtual_clock_ms = variant_to_int64(args[1]);
    if (virtual_clock_ms >= 0) {
        inst->virtual_clock_us.store(static_cast<uint64_t>(virtual_clock_ms) * 1000u, std::memory_order_relaxed);
    }
    uint64_t dt_us = dt_ms > 0 ? static_cast<uint64_t>(dt_ms) * 1000u : 0u;

    UrgalStepResultV1 res{};
    res.struct_size = static_cast<uint32_t>(sizeof(UrgalStepResultV1));
    int32_t rc = inst->api->step(inst->core_instance, dt_us, &res);
    if (rc != URGAL_CORE_OK) {
        inst->last_error = "step: core step failed with status " + std::to_string(rc);
        set_return_int(r_ret, rc);
        return;
    }
    inst->frame_index = res.frame_index;
    set_return_int(r_ret, static_cast<int64_t>(res.flags));
}

void call_core_host_get_frame_index(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    const auto* inst = static_cast<const UrgalCoreHostInstance*>(instance);
    set_return_int(r_ret, static_cast<int64_t>(inst->frame_index));
}

// push_input_event(kind, code, x, y, pressed):
//   kind 0: pointer move   (x, y, button=code)
//   kind 1: pointer button (pressed ? DOWN : UP, x, y, button=code)
//   kind 2: pointer wheel  (wheel_dx=x, wheel_dy=y)
//   kind 3: key event      (pressed > 1 ? REPEAT : (pressed ? DOWN : UP), keycode=code)
void call_core_host_push_input_event(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 5) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    if (!inst->core_instance || !inst->api) {
        inst->last_error = "push_input_event: no active core instance";
        set_return_bool(r_ret, false);
        return;
    }

    int64_t kind = variant_to_int64(args[0]);
    int64_t code = variant_to_int64(args[1]);
    float x = static_cast<float>(variant_to_float(args[2]));
    float y = static_cast<float>(variant_to_float(args[3]));
    int64_t pressed = variant_to_int64(args[4]);

    int32_t rc = URGAL_CORE_ERR_UNSUPPORTED;
    if (kind == 0 || kind == 1 || kind == 2) {
        if (!inst->api->on_pointer) {
            inst->last_error = "push_input_event: core does not implement on_pointer";
            set_return_bool(r_ret, false);
            return;
        }
        if (kind == 0) {
            rc = inst->api->on_pointer(inst->core_instance, URGAL_POINTER_MOVE, x, y, static_cast<uint32_t>(code >= 0 ? code : 0), 0.0f, 0.0f, 0u);
        } else if (kind == 1) {
            uint32_t pkind = pressed != 0 ? URGAL_POINTER_DOWN : URGAL_POINTER_UP;
            rc = inst->api->on_pointer(inst->core_instance, pkind, x, y, static_cast<uint32_t>(code >= 0 ? code : 0), 0.0f, 0.0f, 0u);
        } else {
            rc = inst->api->on_pointer(inst->core_instance, URGAL_POINTER_WHEEL, 0.0f, 0.0f, URGAL_MOUSE_BUTTON_NONE, x, y, 0u);
        }
    } else if (kind == 3) {
        if (!inst->api->on_key) {
            inst->last_error = "push_input_event: core does not implement on_key";
            set_return_bool(r_ret, false);
            return;
        }
        uint32_t kkind = pressed > 1 ? URGAL_KEY_REPEAT : (pressed != 0 ? URGAL_KEY_DOWN : URGAL_KEY_UP);
        rc = inst->api->on_key(inst->core_instance, kkind, static_cast<uint32_t>(code >= 0 ? code : 0), 0u, 0u, 0u);
    } else {
        inst->last_error = "push_input_event: unknown input kind " + std::to_string(kind);
        set_return_bool(r_ret, false);
        return;
    }

    if (rc != URGAL_CORE_OK) {
        inst->last_error = "push_input_event: core returned status " + std::to_string(rc);
        set_return_bool(r_ret, false);
        return;
    }
    set_return_bool(r_ret, true);
}

void call_core_host_pull_audio_f32_bytes(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 1) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    int64_t frame_count = variant_to_int64(args[0]);
    if (!inst->core_instance || !inst->api || !inst->api->audio_pull_f32 || frame_count <= 0) {
        set_return_raw_bytes(r_ret, nullptr, 0);
        return;
    }
    uint32_t clamped = frame_count > static_cast<int64_t>(core_host::kMaxAudioFramesPerPull)
        ? core_host::kMaxAudioFramesPerPull
        : static_cast<uint32_t>(frame_count);

    std::vector<float> pcm(static_cast<size_t>(clamped) * 2u, 0.0f);
    int32_t got = inst->api->audio_pull_f32(inst->core_instance, pcm.data(), clamped, 2u);
    if (got <= 0) {
        set_return_raw_bytes(r_ret, nullptr, 0);
        return;
    }
    uint32_t out_frames = static_cast<uint32_t>(got) > clamped ? clamped : static_cast<uint32_t>(got);
    set_return_raw_bytes(r_ret, reinterpret_cast<const uint8_t*>(pcm.data()), static_cast<size_t>(out_frames) * 2u * sizeof(float));
}

void call_core_host_acquire_framebuffer_rgba8(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    if (!inst || !inst->core_instance || !inst->api || !inst->api->acquire_framebuffer || !inst->api->release_framebuffer) {
        set_return_raw_bytes(r_ret, nullptr, 0);
        return;
    }
    UrgalFramebufferViewV1 view{};
    view.struct_size = static_cast<uint32_t>(sizeof(UrgalFramebufferViewV1));
    int32_t rc = inst->api->acquire_framebuffer(inst->core_instance, &view);
    if (rc != URGAL_CORE_OK) {
        set_return_raw_bytes(r_ret, nullptr, 0);
        return;
    }

    std::vector<uint8_t> out;
    try {
        core_host::ScopeGuard release_guard([&]() noexcept {
            inst->api->release_framebuffer(inst->core_instance, &view);
        });

        if (view.pixels && view.width > 0u && view.height > 0u &&
            view.width <= core_host::kMaxFramebufferDim && view.height <= core_host::kMaxFramebufferDim &&
            (view.pixel_format == URGAL_PIXEL_FORMAT_RGBA8888 || view.pixel_format == URGAL_PIXEL_FORMAT_BGRA8888)) {
            const uint64_t row_bytes64 = static_cast<uint64_t>(view.width) * 4u;
            const bool valid_stride = (view.stride_bytes == 0u) || (static_cast<uint64_t>(view.stride_bytes) >= row_bytes64);
            if (valid_stride) {
                const uint64_t stride64 = (view.stride_bytes == 0u) ? row_bytes64 : static_cast<uint64_t>(view.stride_bytes);
                const uint64_t rows_minus_one = static_cast<uint64_t>(view.height - 1u);
                const uint64_t max_u64 = std::numeric_limits<uint64_t>::max();
                bool overflow = false;
                uint64_t prefix = 0u;
                if (rows_minus_one > 0u && stride64 > max_u64 / rows_minus_one) {
                    overflow = true;
                } else {
                    prefix = stride64 * rows_minus_one;
                }
                uint64_t needed64 = 0u;
                if (!overflow) {
                    if (prefix > max_u64 - row_bytes64) {
                        overflow = true;
                    } else {
                        needed64 = prefix + row_bytes64;
                    }
                }
                const uint64_t total_out64 = row_bytes64 * static_cast<uint64_t>(view.height);
                if (!overflow &&
                    needed64 <= static_cast<uint64_t>(view.byte_len) &&
                    total_out64 <= static_cast<uint64_t>(std::numeric_limits<size_t>::max())) {
                    const size_t row_bytes = static_cast<size_t>(row_bytes64);
                    const size_t stride = static_cast<size_t>(stride64);
                    out.resize(static_cast<size_t>(total_out64));
                    for (uint32_t y = 0u; y < view.height; ++y) {
                        const uint8_t* src_row = view.pixels + static_cast<size_t>(y) * stride;
                        uint8_t* dst_row = out.data() + static_cast<size_t>(y) * row_bytes;
                        if (view.pixel_format == URGAL_PIXEL_FORMAT_RGBA8888) {
                            std::memcpy(dst_row, src_row, row_bytes);
                        } else {
                            for (uint32_t x = 0u; x < view.width; ++x) {
                                dst_row[x * 4u + 0u] = src_row[x * 4u + 2u];
                                dst_row[x * 4u + 1u] = src_row[x * 4u + 1u];
                                dst_row[x * 4u + 2u] = src_row[x * 4u + 0u];
                                dst_row[x * 4u + 3u] = src_row[x * 4u + 3u];
                            }
                        }
                    }
                    inst->fb_width = view.width;
                    inst->fb_height = view.height;
                }
            }
        }
    } catch (const std::bad_alloc&) {
        out.clear();
        inst->last_error = "acquire_framebuffer_rgba8: out of memory";
    }
    set_return_bytes(r_ret, out);
}

void call_core_host_get_framebuffer_width(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    set_return_int(r_ret, static_cast<int64_t>(static_cast<UrgalCoreHostInstance*>(instance)->fb_width));
}

void call_core_host_get_framebuffer_height(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    set_return_int(r_ret, static_cast<int64_t>(static_cast<UrgalCoreHostInstance*>(instance)->fb_height));
}

void call_core_host_acquire_render_ir_json(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    if (!inst || !inst->core_instance || !inst->api || !inst->api->acquire_render_ir || !inst->api->release_render_ir) {
        set_return_string(r_ret, "");
        return;
    }
    UrgalRenderIrViewV1 view{};
    view.struct_size = static_cast<uint32_t>(sizeof(UrgalRenderIrViewV1));
    int32_t rc = inst->api->acquire_render_ir(inst->core_instance, &view);
    if (rc != URGAL_CORE_OK) {
        set_return_string(r_ret, "");
        return;
    }
    std::string out;
    try {
        core_host::ScopeGuard release_guard([&]() noexcept {
            inst->api->release_render_ir(inst->core_instance, &view);
        });
        if (view.command_bytes && view.command_byte_len > 0u) {
            if (view.command_byte_len > core_host::kMaxRenderIrBytes) {
                inst->last_error = "acquire_render_ir_json: payload exceeds 64 MiB limit";
            } else {
                out.assign(reinterpret_cast<const char*>(view.command_bytes), view.command_byte_len);
            }
        }
    } catch (const std::bad_alloc&) {
        out.clear();
        inst->last_error = "acquire_render_ir_json: out of memory";
    }
    set_return_string(r_ret, out);
}

void call_core_host_pop_message_box(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    if (!inst) {
        set_return_string(r_ret, "");
        return;
    }
    std::lock_guard<std::mutex> lk(inst->msg_mutex);
    if (inst->message_boxes.empty()) {
        set_return_string(r_ret, "");
        return;
    }
    std::string msg = std::move(inst->message_boxes.front());
    inst->message_boxes.pop_front();
    set_return_string(r_ret, msg);
}

void register_method(
    GDExtensionStringNamePtr cls_name,
    const char* method_name,
    GDExtensionClassMethodCall call_fn,
    GDExtensionVariantType ret_type,
    const std::vector<std::pair<const char*, GDExtensionVariantType>>& params
) {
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

    std::vector<ScopedStringName*> arg_names;
    std::vector<GDExtensionPropertyInfo> arg_infos(params.size());
    std::vector<GDExtensionClassMethodArgumentMetadata> arg_meta(params.size(), GDEXTENSION_METHOD_ARGUMENT_METADATA_NONE);

    for (size_t i = 0; i < params.size(); ++i) {
        auto* sn = new ScopedStringName(params[i].first);
        arg_names.push_back(sn);
        arg_infos[i].type = params[i].second;
        arg_infos[i].name = sn->ptr();
        arg_infos[i].class_name = empty_sn.ptr();
        arg_infos[i].hint = 0;
        arg_infos[i].hint_string = empty_str.ptr();
        arg_infos[i].usage = 6;
    }

    GDExtensionClassMethodInfo mi{};
    mi.name = mname.ptr();
    mi.method_userdata = nullptr;
    mi.call_func = call_fn;
    mi.ptrcall_func = nullptr;
    mi.method_flags = GDEXTENSION_METHOD_FLAG_NORMAL;
    mi.has_return_value = (ret_type != GDEXTENSION_VARIANT_TYPE_NIL) ? 1 : 0;
    mi.return_value_info = (ret_type != GDEXTENSION_VARIANT_TYPE_NIL) ? &ret_info : nullptr;
    mi.return_value_metadata = GDEXTENSION_METHOD_ARGUMENT_METADATA_NONE;
    mi.argument_count = static_cast<uint32_t>(params.size());
    mi.arguments_info = arg_infos.empty() ? nullptr : arg_infos.data();
    mi.arguments_metadata = arg_meta.empty() ? nullptr : arg_meta.data();
    mi.default_argument_count = 0;
    mi.default_arguments = nullptr;

    fn_register_method(g_library, cls_name, &mi);

    for (auto* sn : arg_names) delete sn;
}

void initialize_urgal(void* /*userdata*/, GDExtensionInitializationLevel level) {
    if (level != GDEXTENSION_INITIALIZATION_SCENE) return;

    ScopedStringName cls_name("UrgalHyCodec");
    ScopedStringName parent_name("RefCounted");

    GDExtensionClassCreationInfo2 ci{};
    ci.is_virtual = 0;
    ci.is_abstract = 0;
    ci.is_exposed = 1;
    ci.create_instance_func = hy_codec_create;
    ci.free_instance_func = hy_codec_free;
    fn_register_class(g_library, cls_name.ptr(), parent_name.ptr(), &ci);

    register_method(cls_name.ptr(), "crossfade_rgba", call_crossfade_rgba, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
        {{"src", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}, {"dst", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY},
         {"weight", GDEXTENSION_VARIANT_TYPE_INT}});
    register_method(cls_name.ptr(), "masked_crossfade_q7_rgba", call_masked_crossfade_q7_rgba,
        GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
        {{"src", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}, {"dst", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY},
         {"mask", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}, {"weights", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}});
    register_method(cls_name.ptr(), "partial_alpha_rgba", call_partial_alpha_rgba, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
        {{"dst", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}, {"src", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY},
         {"opacity", GDEXTENSION_VARIANT_TYPE_INT}});
    register_method(cls_name.ptr(), "actor_alpha_q7_rgba", call_actor_alpha_q7_rgba, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
        {{"dst", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}, {"src", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY},
         {"opacity", GDEXTENSION_VARIANT_TYPE_INT}, {"opaque", GDEXTENSION_VARIANT_TYPE_INT}});
    register_method(cls_name.ptr(), "half_rgb565_rgba", call_half_rgb565_rgba, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
        {{"rgba", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}, {"width", GDEXTENSION_VARIANT_TYPE_INT}, {"height", GDEXTENSION_VARIANT_TYPE_INT}});
    register_method(cls_name.ptr(), "tone_rgb565_rgba", call_half_rgb565_rgba, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
        {{"rgba", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}, {"width", GDEXTENSION_VARIANT_TYPE_INT},
         {"height", GDEXTENSION_VARIANT_TYPE_INT}, {"tone", GDEXTENSION_VARIANT_TYPE_INT}});
    register_method(cls_name.ptr(), "crc16", call_crc16, GDEXTENSION_VARIANT_TYPE_INT,
        {{"data", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}});
    register_method(cls_name.ptr(), "cocotte_decode", call_cocotte_decode, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
        {{"data", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}, {"expected_size", GDEXTENSION_VARIANT_TYPE_INT}});
    register_method(cls_name.ptr(), "mariel_decode", call_mariel_decode, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
        {{"data", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}, {"expected_size", GDEXTENSION_VARIANT_TYPE_INT}});
    register_method(cls_name.ptr(), "rule_blend_rgba", call_rule_blend_rgba, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
        {{"src", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}, {"dst", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY},
         {"rule", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}, {"step", GDEXTENSION_VARIANT_TYPE_INT}});
    register_method(cls_name.ptr(), "mariel_encode", call_mariel_encode, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
        {{"data", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}});
    register_method(cls_name.ptr(), "not_coding", call_not_coding, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
        {{"data", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}});
    register_method(cls_name.ptr(), "range_encode", call_range_encode, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
        {{"data", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}});
    register_method(cls_name.ptr(), "range_decode", call_range_decode, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
        {{"data", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}, {"expected_size", GDEXTENSION_VARIANT_TYPE_INT}});
    register_method(cls_name.ptr(), "decode_ms_adpcm_mono", call_decode_ms_adpcm_mono, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
        {{"data", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}, {"block_align", GDEXTENSION_VARIANT_TYPE_INT}});
    register_method(cls_name.ptr(), "decode_adp1_pcm", call_decode_adp1_pcm, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
        {{"data", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}});
    register_method(cls_name.ptr(), "hypack_list_tsv", call_hypack_list_tsv, GDEXTENSION_VARIANT_TYPE_STRING,
        {{"pak_path", GDEXTENSION_VARIANT_TYPE_STRING}});
    register_method(cls_name.ptr(), "hypack_has_entry", call_hypack_has_entry, GDEXTENSION_VARIANT_TYPE_INT,
        {{"pak_path", GDEXTENSION_VARIANT_TYPE_STRING}, {"entry_name", GDEXTENSION_VARIANT_TYPE_STRING}});
    register_method(cls_name.ptr(), "hypack_read_entry", call_hypack_read_entry, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
        {{"pak_path", GDEXTENSION_VARIANT_TYPE_STRING}, {"entry_name", GDEXTENSION_VARIANT_TYPE_STRING}});

    register_method(cls_name.ptr(), "hypack_read_entry_bounded", call_hypack_read_entry, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
        {{"pak_path", GDEXTENSION_VARIANT_TYPE_STRING}, {"entry_name", GDEXTENSION_VARIANT_TYPE_STRING},
         {"limit", GDEXTENSION_VARIANT_TYPE_INT}});

    {
        ScopedStringName ecls("UrgalEntisCodec");
        GDExtensionClassCreationInfo2 eci{};
        eci.is_exposed = 1;
        eci.create_instance_func = entis_codec_create;
        eci.free_instance_func = entis_codec_free;
        fn_register_class(g_library, ecls.ptr(), parent_name.ptr(), &eci);
        register_method(ecls.ptr(), "is_entis_magic", call_entis_is_magic, GDEXTENSION_VARIANT_TYPE_INT,
            {{"data", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}});
        register_method(ecls.ptr(), "noa_list_tsv", call_entis_noa_list_tsv, GDEXTENSION_VARIANT_TYPE_STRING,
            {{"noa_path", GDEXTENSION_VARIANT_TYPE_STRING}});
        register_method(ecls.ptr(), "inspect_eri_dims", call_entis_eri_info, GDEXTENSION_VARIANT_TYPE_STRING,
            {{"data", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}});
    }

    {
        ScopedStringName mcls("UrgalMpeg1Decoder");
        GDExtensionClassCreationInfo2 mci{};
        mci.is_exposed = 1;
        mci.create_instance_func = mpeg1_decoder_create;
        mci.free_instance_func = mpeg1_decoder_free;
        fn_register_class(g_library, mcls.ptr(), parent_name.ptr(), &mci);
        register_method(mcls.ptr(), "open_file", call_mpeg1_open_file, GDEXTENSION_VARIANT_TYPE_INT,
            {{"path", GDEXTENSION_VARIANT_TYPE_STRING}});
        register_method(mcls.ptr(), "close", call_mpeg1_close, GDEXTENSION_VARIANT_TYPE_INT, {});
        register_method(mcls.ptr(), "seek_start", call_mpeg1_seek_start, GDEXTENSION_VARIANT_TYPE_INT, {});
        register_method(mcls.ptr(), "get_width", call_mpeg1_get_width, GDEXTENSION_VARIANT_TYPE_INT, {});
        register_method(mcls.ptr(), "get_height", call_mpeg1_get_height, GDEXTENSION_VARIANT_TYPE_INT, {});
        register_method(mcls.ptr(), "get_fps", call_mpeg1_get_fps, GDEXTENSION_VARIANT_TYPE_FLOAT, {});
        register_method(mcls.ptr(), "get_sample_rate", call_mpeg1_get_sample_rate, GDEXTENSION_VARIANT_TYPE_INT, {});
        register_method(mcls.ptr(), "get_video_pts", call_mpeg1_get_video_pts, GDEXTENSION_VARIANT_TYPE_FLOAT, {});
        register_method(mcls.ptr(), "get_simd_target", call_mpeg1_get_simd_target, GDEXTENSION_VARIANT_TYPE_STRING, {});
        register_method(mcls.ptr(), "decode_video_frame_rgba", call_mpeg1_decode_video_frame_rgba, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, {});
        register_method(mcls.ptr(), "decode_audio_pcm", call_mpeg1_decode_audio_pcm, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
            {{"min_samples", GDEXTENSION_VARIANT_TYPE_INT}});
    }

    {
        ScopedStringName hcls("UrgalCoreHost");
        GDExtensionClassCreationInfo2 hci{};
        hci.is_exposed = 1;
        hci.create_instance_func = core_host_create;
        hci.free_instance_func = core_host_free;
        fn_register_class(g_library, hcls.ptr(), parent_name.ptr(), &hci);

        register_method(hcls.ptr(), "load_core", call_core_host_load_core, GDEXTENSION_VARIANT_TYPE_BOOL,
            {{"path_or_soname", GDEXTENSION_VARIANT_TYPE_STRING}});
        register_method(hcls.ptr(), "load_core_from_dirs", call_core_host_load_core_from_dirs, GDEXTENSION_VARIANT_TYPE_BOOL,
            {{"base_name", GDEXTENSION_VARIANT_TYPE_STRING}, {"search_dirs_csv", GDEXTENSION_VARIANT_TYPE_STRING}});
        register_method(hcls.ptr(), "get_last_error", call_core_host_get_last_error, GDEXTENSION_VARIANT_TYPE_STRING, {});
        register_method(hcls.ptr(), "get_core_name", call_core_host_get_core_name, GDEXTENSION_VARIANT_TYPE_STRING, {});
        register_method(hcls.ptr(), "get_supported_render_modes", call_core_host_get_supported_render_modes, GDEXTENSION_VARIANT_TYPE_INT, {});
        register_method(hcls.ptr(), "set_overlay_dir", call_core_host_set_overlay_dir, GDEXTENSION_VARIANT_TYPE_NIL,
            {{"overlay_dir", GDEXTENSION_VARIANT_TYPE_STRING}});
        register_method(hcls.ptr(), "create_instance", call_core_host_create_instance, GDEXTENSION_VARIANT_TYPE_BOOL,
            {{"game_dir", GDEXTENSION_VARIANT_TYPE_STRING}, {"save_dir", GDEXTENSION_VARIANT_TYPE_STRING},
             {"render_mode", GDEXTENSION_VARIANT_TYPE_INT}, {"logical_w", GDEXTENSION_VARIANT_TYPE_INT},
             {"logical_h", GDEXTENSION_VARIANT_TYPE_INT}});
        register_method(hcls.ptr(), "destroy_instance", call_core_host_destroy_instance, GDEXTENSION_VARIANT_TYPE_NIL, {});
        register_method(hcls.ptr(), "is_instance_active", call_core_host_is_instance_active, GDEXTENSION_VARIANT_TYPE_BOOL, {});
        register_method(hcls.ptr(), "step", call_core_host_step, GDEXTENSION_VARIANT_TYPE_INT,
            {{"dt_ms", GDEXTENSION_VARIANT_TYPE_INT}, {"virtual_clock_ms", GDEXTENSION_VARIANT_TYPE_INT}});
        register_method(hcls.ptr(), "get_frame_index", call_core_host_get_frame_index, GDEXTENSION_VARIANT_TYPE_INT, {});
        register_method(hcls.ptr(), "push_input_event", call_core_host_push_input_event, GDEXTENSION_VARIANT_TYPE_BOOL,
            {{"kind", GDEXTENSION_VARIANT_TYPE_INT}, {"code", GDEXTENSION_VARIANT_TYPE_INT},
             {"x", GDEXTENSION_VARIANT_TYPE_FLOAT}, {"y", GDEXTENSION_VARIANT_TYPE_FLOAT},
             {"pressed", GDEXTENSION_VARIANT_TYPE_INT}});
        register_method(hcls.ptr(), "pull_audio_f32_bytes", call_core_host_pull_audio_f32_bytes, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
            {{"frame_count", GDEXTENSION_VARIANT_TYPE_INT}});
        register_method(hcls.ptr(), "acquire_framebuffer_rgba8", call_core_host_acquire_framebuffer_rgba8, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, {});
        register_method(hcls.ptr(), "get_framebuffer_width", call_core_host_get_framebuffer_width, GDEXTENSION_VARIANT_TYPE_INT, {});
        register_method(hcls.ptr(), "get_framebuffer_height", call_core_host_get_framebuffer_height, GDEXTENSION_VARIANT_TYPE_INT, {});
        register_method(hcls.ptr(), "acquire_render_ir_json", call_core_host_acquire_render_ir_json, GDEXTENSION_VARIANT_TYPE_STRING, {});
        register_method(hcls.ptr(), "pop_message_box", call_core_host_pop_message_box, GDEXTENSION_VARIANT_TYPE_STRING, {});
    }
}

void deinitialize_urgal(void* /*userdata*/, GDExtensionInitializationLevel /*level*/) {}

} // namespace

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
) {
    if (!p_get_proc_address || !p_library || !r_initialization) {
        return 0;
    }
    g_get_proc = p_get_proc_address;
    g_library = p_library;
    FileVariant::destroy = reinterpret_cast<GDExtensionInterfaceVariantDestroy>(g_get_proc("variant_destroy"));
    GodotReader::call = reinterpret_cast<GDExtensionInterfaceVariantCall>(g_get_proc("variant_call"));
    GodotReader::type = reinterpret_cast<GDExtensionInterfaceVariantGetType>(g_get_proc("variant_get_type"));
    GodotReader::lookup = reinterpret_cast<GDExtensionInterfaceClassdbGetMethodBind>(g_get_proc("classdb_get_method_bind"));
    GodotReader::invoke = reinterpret_cast<GDExtensionInterfaceObjectMethodBindCall>(g_get_proc("object_method_bind_call"));
    urgal::Reader::open_virtual = GodotReader::open_file;

    fn_sn_new = reinterpret_cast<GDExtensionInterfaceStringNameNewWithUtf8Chars>(g_get_proc("string_name_new_with_utf8_chars"));
    fn_str_new = reinterpret_cast<GDExtensionInterfaceStringNewWithUtf8Chars>(g_get_proc("string_new_with_utf8_chars"));
    fn_str_to_utf8 = reinterpret_cast<GDExtensionInterfaceStringToUtf8Chars>(g_get_proc("string_to_utf8_chars"));
    fn_get_destructor = reinterpret_cast<GDExtensionInterfaceVariantGetPtrDestructor>(g_get_proc("variant_get_ptr_destructor"));
    fn_get_constructor = reinterpret_cast<GDExtensionInterfaceVariantGetPtrConstructor>(g_get_proc("variant_get_ptr_constructor"));
    fn_get_builtin_method = reinterpret_cast<GDExtensionInterfaceVariantGetPtrBuiltinMethod>(g_get_proc("variant_get_ptr_builtin_method"));
    fn_var_from_type = reinterpret_cast<GDExtensionInterfaceGetVariantFromTypeConstructor>(g_get_proc("get_variant_from_type_constructor"));
    fn_type_from_var = reinterpret_cast<GDExtensionInterfaceGetVariantToTypeConstructor>(g_get_proc("get_variant_to_type_constructor"));
    fn_pba_index = reinterpret_cast<GDExtensionInterfacePackedByteArrayOperatorIndex>(g_get_proc("packed_byte_array_operator_index"));
    fn_construct_obj = reinterpret_cast<GDExtensionInterfaceClassdbConstructObject2>(g_get_proc("classdb_construct_object2"));
    fn_obj_set_instance = reinterpret_cast<GDExtensionInterfaceObjectSetInstance>(g_get_proc("object_set_instance"));
    fn_register_class = reinterpret_cast<GDExtensionInterfaceClassdbRegisterExtensionClass2>(g_get_proc("classdb_register_extension_class2"));
    fn_register_method = reinterpret_cast<GDExtensionInterfaceClassdbRegisterExtensionClassMethod>(g_get_proc("classdb_register_extension_class_method"));

    if (!fn_sn_new || !fn_str_new || !fn_str_to_utf8 || !fn_get_destructor || !fn_get_constructor ||
        !fn_get_builtin_method || !fn_var_from_type || !fn_type_from_var || !fn_pba_index ||
        !fn_construct_obj || !fn_obj_set_instance || !fn_register_class || !fn_register_method) {
        return 0;
    }

    dtor_string_name = fn_get_destructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME);
    dtor_string = fn_get_destructor(GDEXTENSION_VARIANT_TYPE_STRING);
    dtor_pba = fn_get_destructor(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY);
    ctor_pba_default = fn_get_constructor(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, 0);

    var_from_bool = fn_var_from_type(GDEXTENSION_VARIANT_TYPE_BOOL);
    var_from_int = fn_var_from_type(GDEXTENSION_VARIANT_TYPE_INT);
    var_from_float = fn_var_from_type(GDEXTENSION_VARIANT_TYPE_FLOAT);
    var_from_string = fn_var_from_type(GDEXTENSION_VARIANT_TYPE_STRING);
    var_from_pba = fn_var_from_type(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY);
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

    if (!dtor_string_name || !dtor_string || !dtor_pba || !ctor_pba_default ||
        !var_from_bool || !var_from_int || !var_from_float || !var_from_string || !var_from_pba ||
        !int_from_var || !float_from_var || !string_from_var || !pba_from_var ||
        !pba_size_method || !pba_resize_method) {
        return 0;
    }

    r_initialization->initialize = initialize_urgal;
    r_initialization->deinitialize = deinitialize_urgal;
    r_initialization->userdata = nullptr;
    r_initialization->minimum_initialization_level = GDEXTENSION_INITIALIZATION_SCENE;
    return 1;
}

} // extern "C"
