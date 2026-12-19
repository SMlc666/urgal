#include "godot_bindings.hpp"
#include "entis_codec.hpp"

namespace urgal::gdext {
namespace {

struct UrgalEntisCodecInstance { int magic = 0x454E5453; };

GDExtensionObjectPtr entis_codec_create(void*) noexcept {
    return create_refcounted<UrgalEntisCodecInstance>("UrgalEntisCodec");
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

} // namespace

void register_entis_codec_bindings() {
    register_refcounted_class("UrgalEntisCodec", entis_codec_create, free_refcounted<UrgalEntisCodecInstance>,
                              [](GDExtensionStringNamePtr cls) {
        register_method(cls, "is_entis_magic", call_entis_is_magic, GDEXTENSION_VARIANT_TYPE_INT,
            {{"data", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}});
        register_method(cls, "noa_list_tsv", call_entis_noa_list_tsv, GDEXTENSION_VARIANT_TYPE_STRING,
            {{"noa_path", GDEXTENSION_VARIANT_TYPE_STRING}});
        register_method(cls, "inspect_eri_dims", call_entis_eri_info, GDEXTENSION_VARIANT_TYPE_STRING,
            {{"data", GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY}});
    });
}

} // namespace urgal::gdext
