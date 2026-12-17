#include "urgal_reader.hpp"
#include <algorithm>
#include "../include/gdextension_interface.h"
#include "../include/urgal_rgba.hpp"
#include "../codecs/kogado_hy/hy_codec.hpp"
#include "../codecs/entis_gls/entis_codec.hpp"
#include "../codecs/mpeg1/mpeg1_decoder.hpp"

#include <cstdint>
#include <cstring>
#include <string>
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

GDExtensionVariantFromTypeConstructorFunc var_from_int = nullptr;
GDExtensionVariantFromTypeConstructorFunc var_from_float = nullptr;
GDExtensionVariantFromTypeConstructorFunc var_from_string = nullptr;
GDExtensionVariantFromTypeConstructorFunc var_from_pba = nullptr;
GDExtensionTypeFromVariantConstructorFunc int_from_var = nullptr;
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
    mi.has_return_value = 1;
    mi.return_value_info = &ret_info;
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

    dtor_string_name = fn_get_destructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME);
    dtor_string = fn_get_destructor(GDEXTENSION_VARIANT_TYPE_STRING);
    dtor_pba = fn_get_destructor(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY);
    ctor_pba_default = fn_get_constructor(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, 0);

    var_from_int = fn_var_from_type(GDEXTENSION_VARIANT_TYPE_INT);
    var_from_float = fn_var_from_type(GDEXTENSION_VARIANT_TYPE_FLOAT);
    var_from_string = fn_var_from_type(GDEXTENSION_VARIANT_TYPE_STRING);
    var_from_pba = fn_var_from_type(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY);
    int_from_var = fn_type_from_var(GDEXTENSION_VARIANT_TYPE_INT);
    string_from_var = fn_type_from_var(GDEXTENSION_VARIANT_TYPE_STRING);
    pba_from_var = fn_type_from_var(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY);

    {
        ScopedStringName sn_size("size");
        ScopedStringName sn_resize("resize");
        pba_size_method = fn_get_builtin_method(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, sn_size.ptr(), 3173160232);
        pba_resize_method = fn_get_builtin_method(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, sn_resize.ptr(), 848867239);
    }

    r_initialization->initialize = initialize_urgal;
    r_initialization->deinitialize = deinitialize_urgal;
    r_initialization->userdata = nullptr;
    r_initialization->minimum_initialization_level = GDEXTENSION_INITIALIZATION_SCENE;
    return 1;
}

} // extern "C"
