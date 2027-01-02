#include "godot_bindings.hpp"
#include "core_host_state.hpp"
#include "core_host_render_textures.hpp"
#include "urgal_core_loader.hpp"
#include "urgal_local_file_io.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <new>
#include <optional>

namespace urgal::gdext {


namespace {

namespace fs = std::filesystem;
using core_host::ActiveFlag;
using core_host::init_host_tables;
using core_host::kNoVirtualClock;
using core_host::kMaxFramebufferDim;
using core_host::ScopeGuard;
using core_host::render_textures::PixelRows;
using core_host::render_textures::StridePolicy;
using urgal::local_vfs::CheckedPath;
using urgal::local_vfs::checked_absolute;
using urgal::local_vfs::checked_child;
using urgal::local_vfs::sanitize_relative_path;

constexpr uint32_t kMaxAudioFramesPerPull = 1048576u;
constexpr size_t kMaxRenderIrBytes = 64u * 1024u * 1024u;

bool ms_to_us(int64_t ms, uint64_t& out) noexcept {
    constexpr uint64_t scale = 1000;
    if (ms < 0 || static_cast<uint64_t>(ms) > std::numeric_limits<uint64_t>::max() / scale)
        return false;
    out = static_cast<uint64_t>(ms) * scale;
    return true;
}

bool has_embedded_nul(const std::string& s) noexcept {
    return s.find('\0') != std::string::npos;
}

bool can_read_owner_state(const UrgalCoreHostInstance* host) {
    return host && host->on_owner_thread();
}

bool can_enter_core(const UrgalCoreHostInstance& host) {
    return host.on_owner_thread() && !host.core_transition && !host.provider_call;
}

bool can_change_core(UrgalCoreHostInstance& host) {
    if (!host.on_owner_thread()) return false; // Do not touch owner state off thread.
    if (!can_enter_core(host)) {
        host.last_error = "Core lifecycle cannot change inside a core/provider callback";
        return false;
    }
    return true;
}

GDExtensionObjectPtr core_host_create(void*) noexcept {
    return create_refcounted<UrgalCoreHostInstance>("UrgalCoreHost", init_host_tables);
}

void complete_core_load(UrgalCoreHostInstance& host, const urgal::CoreLoadResult& loaded,
                        GDExtensionVariantPtr result) {
    if (!loaded.ok()) {
        host.last_error = loaded.error;
        set_return_bool(result, false);
        return;
    }
    if (host.api != loaded.api) {
        host.destroy_instance();
        host.api = loaded.api;
        host.interaction_api = loaded.host_interaction;
        host.bitmap_work_api=loaded.host_bitmap_work;
    }
    host.last_error.clear();
    set_return_bool(result, true);
}

void call_core_host_load_core(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 1) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    if (!can_change_core(*inst)) { set_return_bool(r_ret, false); return; }
    std::string path = variant_to_std_string(args[0]);
    if (path.empty() || has_embedded_nul(path)) {
        inst->last_error = "load_core: invalid library path";
        set_return_bool(r_ret, false);
        return;
    }
    auto res = urgal::UrgalCoreLoader::instance().load(path);
    complete_core_load(*inst, res, r_ret);
}

void call_core_host_load_core_from_dirs(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 2) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    if (!can_change_core(*inst)) { set_return_bool(r_ret, false); return; }
    std::string base_name = variant_to_std_string(args[0]);
    std::string csv = variant_to_std_string(args[1]);
    if (base_name.empty() || has_embedded_nul(base_name) || has_embedded_nul(csv)) {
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
    complete_core_load(*inst, res, r_ret);
}

void call_core_host_load_core_from_paths(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 2) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    if (!can_change_core(*inst)) { set_return_bool(r_ret, false); return; }
    const auto base_name = variant_to_std_string(args[0]);
    // Validate the entire list before attempting any load. Empty lists
    // retain the built-in Android packaged-library fallback.
    auto dirs = variant_to_utf8_string_list(args[1], 64, 32768, 262144);
    if (!dirs) {
        inst->last_error = "load_core_from_paths: invalid search directory list";
        set_return_bool(r_ret, false);
        return;
    }
    complete_core_load(*inst, urgal::UrgalCoreLoader::instance().load_from_search_paths(base_name, *dirs), r_ret);
}

void call_core_host_get_last_error(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    if (!inst->on_owner_thread()) { set_return_string(r_ret, "Core host owner thread required"); return; }
    if (!inst->last_error.empty()) {
        set_return_string(r_ret, inst->last_error);
        return;
    }
    if (can_enter_core(*inst) && inst->core_instance && inst->api && inst->api->last_error) {
        const char* core_err = inst->api->last_error(inst->core_instance);
        if (core_err && core_err[0] != '\0') {
            const std::string snapshot(core_err);
            set_return_string(r_ret, snapshot);
            return;
        }
    }
    set_return_string(r_ret, "");
}

void call_core_host_get_core_name(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    set_return_string(r_ret, (can_read_owner_state(inst) && inst->api && inst->api->core_name_utf8)
        ? inst->api->core_name_utf8 : "");
}

void call_core_host_get_supported_render_modes(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    set_return_int(r_ret, can_read_owner_state(inst) && inst->api
        ? static_cast<int64_t>(inst->api->supported_render_modes) : 0);
}

void call_core_host_set_overlay_dir(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr, GDExtensionCallError* err) {
    if (argc < 1) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    if (!can_change_core(*inst) || inst->read_provider) return;
    std::string dir = variant_to_std_string(args[0]);
    // Keep the requested overlay even if invalid: its filesystem errors
    // must remain visible to the caller, not silently select base content.
    if (has_embedded_nul(dir)) {
        inst->last_error = "set_overlay_dir: path contains embedded NUL";
    }
    inst->overlay_dir = std::move(dir);
}

void call_core_host_exclude_base_resource(void*, GDExtensionClassInstancePtr instance,
    const GDExtensionConstVariantPtr* args, GDExtensionInt argc,
    GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 1) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    if (!can_change_core(*inst) || inst->core_instance || inst->read_provider) {
        set_return_bool(r_ret, false);
        return;
    }
    std::string path;
    if (!sanitize_relative_path(variant_to_std_string(args[0]), path, false) ||
        path == "@save" || path.starts_with("@save/")) {
        set_return_bool(r_ret, false);
        return;
    }
    auto& exclusions = inst->pending_base_exclusions;
    if (std::find(exclusions.begin(), exclusions.end(), path) == exclusions.end()) {
        if (exclusions.size() >= 1024) { set_return_bool(r_ret, false); return; }
        exclusions.push_back(std::move(path));
    }
    set_return_bool(r_ret, true);
}

void call_core_host_validate_local_child(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    const auto root = variant_to_std_string(args[0]);
    const auto raw_relative = variant_to_std_string(args[1]);
    std::string normalized;
    CheckedPath out;
    set_return_bool(r_ret,
        sanitize_relative_path(raw_relative, normalized, true) &&
        checked_child(root, normalized, false, true, out) == 0);
}

void call_core_host_replace_file_same_fs(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    // Godot 4.7 core/error/error_list.h. This extension deliberately does
    // not depend on the Godot C++ SDK.
    constexpr int64_t godot_ok = 0;
    constexpr int64_t godot_err_file_not_found = 7;
    constexpr int64_t godot_err_file_no_permission = 10;
    constexpr int64_t godot_err_file_cant_write = 13;
    constexpr int64_t godot_err_invalid_parameter = 31;

    CheckedPath source, target;
    const int32_t source_rc = checked_absolute(variant_to_std_string(args[0]), false, source);
    const int32_t target_rc = checked_absolute(variant_to_std_string(args[1]), true, target);
    if (source_rc == -ENOENT) {
        set_return_int(r_ret, godot_err_file_not_found);
        return;
    }
    if (source_rc == -EACCES || target_rc == -EACCES) {
        set_return_int(r_ret, godot_err_file_no_permission);
        return;
    }
    if (source_rc != 0 || target_rc != 0 || !fs::is_regular_file(source.status) ||
        (fs::exists(target.status) && !fs::is_regular_file(target.status)) ||
        source.path == target.path || !urgal::local_vfs::valid_save_staging_source(source.path, target.path)) {
        set_return_int(r_ret, godot_err_invalid_parameter);
        return;
    }

    const auto rc = urgal::local_vfs::replace_same_filesystem(source.path, target.path);
    set_return_int(r_ret, rc == 0 ? godot_ok : godot_err_file_cant_write);
}

void create_core_instance(UrgalCoreHostInstance* inst, const GDExtensionConstVariantPtr* args,
                          GDExtensionVariantPtr r_ret, bool with_provider) {
    if (!can_change_core(*inst)) { set_return_bool(r_ret, false); return; }
    const ActiveFlag busy(inst->core_transition);
    if (!inst->api) {
        inst->last_error = "create_instance: no core library loaded";
        set_return_bool(r_ret, false);
        return;
    }

    std::string game_dir = with_provider ? std::string{} : variant_to_std_string(args[0]);
    std::string save_dir = variant_to_std_string(args[1]);
    int64_t render_mode = variant_to_int64(args[2]);
    int64_t logical_w = variant_to_int64(args[3]);
    int64_t logical_h = variant_to_int64(args[4]);

    if (has_embedded_nul(game_dir) || has_embedded_nul(save_dir)) {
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
        logical_w > static_cast<int64_t>(kMaxFramebufferDim) ||
        logical_h > static_cast<int64_t>(kMaxFramebufferDim)) {
        inst->last_error = "create_instance: invalid logical dimensions";
        set_return_bool(r_ret, false);
        return;
    }

    CheckedPath root;
    if ((!game_dir.empty() && (checked_absolute(game_dir, false, root) != 0 ||
                               !fs::is_directory(root.status))) ||
        (!inst->overlay_dir.empty() && (checked_absolute(inst->overlay_dir, false, root) != 0 ||
                                        !fs::is_directory(root.status))) ||
        (!save_dir.empty() && (checked_absolute(save_dir, true, root) != 0 ||
                               (fs::exists(root.status) && !fs::is_directory(root.status))))) {
        inst->last_error = "create_instance: root must be an absolute, non-linked physical directory";
        set_return_bool(r_ret, false);
        return;
    }

    std::unique_ptr<core_host::VfsReadProvider> provider;
    if (with_provider) {
        if (inst->core_instance) {
            inst->last_error = "create_instance_with_read_provider: requires inactive host";
            set_return_bool(r_ret, false);
            return;
        }
        provider = make_godot_read_provider(args[0]);
        if (!provider) {
            inst->last_error = "create_instance_with_read_provider: invalid RefCounted read provider";
            set_return_bool(r_ret, false);
            return;
        }
        game_dir = core_host::kProviderGameRoot;
    }
    inst->destroy_instance();
    inst->game_dir = std::move(game_dir);
    inst->save_dir = std::move(save_dir);
    inst->read_provider = std::move(provider);
    inst->base_exclusions = std::exchange(inst->pending_base_exclusions, {});
    init_host_tables(inst);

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
    desc.vfs = &inst->vfs.owned_read.base;
    desc.host_callbacks = &inst->host_cb;

    UrgalCoreInstance* created = nullptr;
    bool committed = false;
    ScopeGuard release_failed_create([&] {
        if (!committed) inst->reset_vfs_session();
    });
    ScopeGuard destroy_failed_create([&] {
        if (created && inst->api->destroy) inst->api->destroy(created);
    });
    int32_t rc = inst->api->create(&desc, &created);
    if (rc != URGAL_CORE_OK || !created) {
        inst->last_error = "create_instance: core create failed with status " + std::to_string(rc);
        // destroy_instance above cleared the previous session's messages.
        // Preserve the current create callback's bounded error before
        // rollback destroys the partial instance and releases its provider.
        {
            std::lock_guard<std::mutex> lk(inst->msg_mutex);
            if (!inst->message_boxes.empty())
                inst->last_error += ": " + inst->message_boxes.back();
        }
        set_return_bool(r_ret, false);
        return;
    }

    inst->core_instance = std::exchange(created, nullptr);
    committed = true;
    inst->fb_width = static_cast<uint32_t>(logical_w);
    inst->fb_height = static_cast<uint32_t>(logical_h);
    inst->last_error.clear();
    set_return_bool(r_ret, true);
}

void call_core_host_create_instance(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    create_core_instance(static_cast<UrgalCoreHostInstance*>(instance), args, r_ret, false);
}

void call_core_host_create_instance_with_read_provider(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    create_core_instance(static_cast<UrgalCoreHostInstance*>(instance), args, r_ret, true);
}

void call_core_host_destroy_instance(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr, GDExtensionCallError*) {
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    if (can_change_core(*inst)) inst->destroy_instance();
}

void call_core_host_is_instance_active(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    set_return_bool(r_ret, can_read_owner_state(inst) && inst->core_instance != nullptr);
}

void call_core_host_step(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 2) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    if (!can_enter_core(*inst)) { set_return_int(r_ret, URGAL_CORE_ERR_INVALID_ARG); return; }
    if (!inst->core_instance || !inst->api || !inst->api->step) {
        inst->last_error = "step: no active core instance";
        set_return_int(r_ret, URGAL_CORE_ERR_INVALID_ARG);
        return;
    }

    if (inst->interaction_pending) {
        set_return_int(r_ret, URGAL_STEP_FLAG_HOST_INTERACTION_PENDING);
        return;
    }

    int64_t dt_ms = variant_to_int64(args[0]);
    int64_t virtual_clock_ms = variant_to_int64(args[1]);
    uint64_t dt_us = 0, next_clock_us = 0;
    if (!ms_to_us(dt_ms, dt_us) ||
        (virtual_clock_ms >= 0 && !ms_to_us(virtual_clock_ms, next_clock_us))) {
        inst->last_error = "step: invalid or overflowing milliseconds";
        set_return_int(r_ret, URGAL_CORE_ERR_INVALID_ARG);
        return;
    }
    const uint64_t old_clock_us = inst->virtual_clock_us.load(std::memory_order_relaxed);
    bool committed = false;
    ScopeGuard restore_clock([&] {
        if (!committed) inst->virtual_clock_us.store(old_clock_us, std::memory_order_relaxed);
    });
    if (virtual_clock_ms >= 0) inst->virtual_clock_us.store(next_clock_us, std::memory_order_relaxed);

    UrgalStepResultV1 res{};
    res.struct_size = static_cast<uint32_t>(sizeof(UrgalStepResultV1));
    int32_t rc = inst->api->step(inst->core_instance, dt_us, &res);
    if (rc != URGAL_CORE_OK) {
        inst->last_error = "step: core step failed with status " + std::to_string(rc);
        if (inst->api->last_error) {
            if (const auto* reason = inst->api->last_error(inst->core_instance); reason && *reason)
                inst->last_error += ": " + std::string(reason);
        }
        set_return_int(r_ret, rc);
        return;
    }
    if (!std::in_range<int64_t>(res.frame_index)) {
        inst->last_error = "step: core frame index exceeds Godot int range";
        set_return_int(r_ret, URGAL_CORE_ERR_INTERNAL);
        return;
    }
    if ((res.flags & URGAL_STEP_FLAG_HOST_INTERACTION_PENDING) != 0) {
        if (!inst->interactions_enabled) {
            inst->last_error = "step: unnegotiated host interaction";
            set_return_int(r_ret, URGAL_CORE_ERR_UNSUPPORTED);
            return;
        }
        inst->interaction_pending = true;
    }
    inst->frame_index = res.frame_index;
    inst->last_error.clear();
    committed = true;
    set_return_int(r_ret, static_cast<int64_t>(res.flags));
}

void call_core_host_enable_interactions(void*, GDExtensionClassInstancePtr instance,
        const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    const bool enabled = can_enter_core(*inst) && inst->core_instance && inst->interaction_api &&
        inst->frame_index == 0 && inst->interaction_api->enable(inst->core_instance) == URGAL_CORE_OK;
    if (enabled) inst->interactions_enabled = true;
    set_return_bool(r_ret, enabled);
}

bool read_interaction(UrgalCoreHostInstance& inst, UrgalHostInteractionViewV1& v) {
    if (!can_enter_core(inst) || !inst.core_instance || !inst.interactions_enabled || !inst.interaction_api) return false;
    v = {};
    v.struct_size = static_cast<uint32_t>(sizeof(v));
    if (inst.interaction_api->peek(inst.core_instance, &v) != URGAL_CORE_OK ||
        v.struct_size < sizeof(v) || v.reserved || v.default_first > 1) return false;
    if (v.kind == URGAL_HOST_INTERACTION_NONE)
        return v.request_id == 0 && v.generation == 0 && v.default_first == 0 && v.text_len == 0 && v.caption_len == 0;
    return v.kind >= URGAL_HOST_INTERACTION_ACK && v.kind <= URGAL_HOST_INTERACTION_OK_CANCEL &&
        (v.kind != URGAL_HOST_INTERACTION_ACK || v.default_first == 1) &&
        v.request_id > 0 && v.generation > 0 && std::in_range<int64_t>(v.request_id) && std::in_range<int64_t>(v.generation) &&
        v.text_len <= URGAL_HOST_INTERACTION_TEXT_MAX && v.caption_len <= URGAL_HOST_INTERACTION_TEXT_MAX &&
        (v.text_len == 0 || v.text_utf8) && (v.caption_len == 0 || v.caption_utf8);
}
std::string quote_interaction_text(const char* raw, size_t len) {
    std::string text = "\"";
    constexpr char hex[] = "0123456789abcdef";
    for (size_t i = 0; i < len; ++i) {
        const auto c = static_cast<unsigned char>(raw[i]);
        if (c == '"' || c == '\\') {
            text += '\\';
            text += static_cast<char>(c);
        } else if (c < 32) {
            text += "\\u00";
            text += hex[c >> 4];
            text += hex[c & 15];
        } else {
            text += static_cast<char>(c);
        }
    }
    text += '"';
    return text;
}
int32_t host_bitmap_work_execute(void* opaque,const UrgalHostBitmapWorkRequestV1* request) noexcept{
    auto* host=static_cast<UrgalCoreHostInstance*>(opaque);
    if(!host||!request||!host->on_owner_thread()||host->provider_call||host->core_transition||!host->bitmap_work_provider||
       host->frame_index==std::numeric_limits<uint64_t>::max()||request->frame_index!=host->frame_index+1)return URGAL_CORE_ERR_INVALID_ARG;
    const ActiveFlag busy(host->provider_call);
    try{return host->bitmap_work_provider->execute(*request);}catch(...){return URGAL_CORE_ERR_INTERNAL;}
}

void call_core_host_enable_bitmap_work(void*,GDExtensionClassInstancePtr instance,const GDExtensionConstVariantPtr* args,
        GDExtensionInt argc,GDExtensionVariantPtr ret,GDExtensionCallError* err){
    if(argc!=1){err->error=GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS;return;}
    auto* host=static_cast<UrgalCoreHostInstance*>(instance);
    if(!can_enter_core(*host)||!host->core_instance||!host->bitmap_work_api||host->frame_index!=0||host->bitmap_work_provider){
        set_return_bool(ret,false);return;
    }
    auto provider=make_godot_bitmap_work_provider(args[0]);
    if(!provider){set_return_bool(ret,false);return;}
    host->bitmap_work_provider=std::move(provider);
    const UrgalHostBitmapWorkCallbacksV1 callbacks{sizeof(UrgalHostBitmapWorkCallbacksV1),0,host,host_bitmap_work_execute};
    const auto status=host->bitmap_work_api->enable(host->core_instance,&callbacks);
    if(status!=URGAL_CORE_OK)host->bitmap_work_provider.reset();
    set_return_bool(ret,status==URGAL_CORE_OK);
}

void call_core_host_interaction(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*,
        GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    UrgalHostInteractionViewV1 v{};
    if (!read_interaction(*inst,v) || v.kind == URGAL_HOST_INTERACTION_NONE) {
        set_return_string(r_ret, "");
        return;
    }
    // Message bytes are only shown to the owning player UI, never logged.
    const auto json = std::string("{\"request_id\":\"") + std::to_string(v.request_id) +
        "\",\"generation\":\"" + std::to_string(v.generation) + "\",\"kind\":" + std::to_string(v.kind) +
        ",\"default_first\":" + (v.default_first ? "true" : "false") +
        ",\"text\":" + quote_interaction_text(v.text_utf8,v.text_len) +
        ",\"caption\":" + quote_interaction_text(v.caption_utf8,v.caption_len) + "}";
    set_return_string(r_ret,json);
}
void call_core_host_respond_interaction(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args,
        GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 3) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    if (!can_enter_core(*inst) || !inst->core_instance || !inst->interaction_api ||
        !inst->interactions_enabled || !inst->interaction_pending) {
        set_return_int(r_ret, URGAL_CORE_ERR_INVALID_ARG);
        return;
    }
    const auto id = variant_to_int64(args[0]), generation = variant_to_int64(args[1]), action = variant_to_int64(args[2]);
    if (id <= 0 || generation <= 0 || action < 0 || action > 1) {
        set_return_int(r_ret, URGAL_CORE_ERR_INVALID_ARG);
        return;
    }
    const auto rc = inst->interaction_api->respond(inst->core_instance,static_cast<uint64_t>(id),
        static_cast<uint64_t>(generation),static_cast<int32_t>(action));
    if (rc == URGAL_CORE_OK) {
        UrgalHostInteractionViewV1 next{};
        if (!read_interaction(*inst,next)) {
            set_return_int(r_ret, URGAL_CORE_ERR_INTERNAL);
            return;
        }
        inst->interaction_pending = next.kind != URGAL_HOST_INTERACTION_NONE;
    }
    set_return_int(r_ret,rc);
}

void call_core_host_get_frame_index(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    const auto* inst = static_cast<const UrgalCoreHostInstance*>(instance);
    set_return_int(r_ret, can_read_owner_state(inst) ? static_cast<int64_t>(inst->frame_index) : 0);
}

void call_core_host_observe_input(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*,
                                  GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    const auto* inst = static_cast<const UrgalCoreHostInstance*>(instance);
    // Never read the API/instance or call a native observer from inside
    // its provider callback, or from a thread that does not own the host.
    const auto* ext = (inst && can_enter_core(*inst)) ? input_observation_api(inst->api) : nullptr;
    if (!ext || !inst->core_instance) {
        set_return_string(r_ret, "");
        return;
    }
    UrgalInputObservationV1 observation{};
    observation.struct_size = static_cast<uint32_t>(sizeof(observation));
    constexpr uint32_t offers = URGAL_INPUT_OFFER_ENTER | URGAL_INPUT_OFFER_PRIMARY_POINTER;
    // Godot's JSON representation uses floating-point numeric values.
    constexpr uint64_t max_exact_json = (uint64_t{1} << 53) - 1;
    if (ext->observe_input(inst->core_instance, &observation) != URGAL_CORE_OK ||
        (observation.struct_size != sizeof(observation) &&
         observation.struct_size != URGAL_INPUT_OBSERVATION_V1_PREFIX_SIZE) || observation.frame_index == 0 ||
        observation.frame_index != inst->frame_index || observation.scope > URGAL_INPUT_SCOPE_MESSAGE_KEY ||
        (observation.offers & ~offers) ||
        (observation.scope == URGAL_INPUT_SCOPE_UNOBSERVED && (observation.offers || observation.wait_sequence)) ||
        (observation.scope != URGAL_INPUT_SCOPE_UNOBSERVED && !observation.wait_sequence) ||
        (observation.scope == URGAL_INPUT_SCOPE_MESSAGE_KEY &&
         (observation.offers & URGAL_INPUT_OFFER_PRIMARY_POINTER)) ||
        (observation.consumed != 0 && observation.consumed != URGAL_INPUT_OFFER_ENTER &&
         observation.consumed != URGAL_INPUT_OFFER_PRIMARY_POINTER) ||
        bool(observation.consumed) != bool(observation.consumed_wait_sequence) ||
        observation.frame_index > max_exact_json || observation.wait_sequence > max_exact_json ||
        observation.consumed_wait_sequence > max_exact_json) {
        set_return_string(r_ret, "");
        return;
    }
    std::string value = "{\"schema\":1,\"frame\":" + std::to_string(observation.frame_index) +
        ",\"scope\":" + std::to_string(observation.scope) + ",\"offers\":" + std::to_string(observation.offers) +
        ",\"wait_sequence\":" + std::to_string(observation.wait_sequence) +
        ",\"consumed\":" + std::to_string(observation.consumed) +
        ",\"consumed_wait_sequence\":" + std::to_string(observation.consumed_wait_sequence);
    // Old cores return the exact V1 prefix. An invalid/absent optional tail
    // is unknown and must not invalidate the qualified V1 input observation.
    if (observation.struct_size == sizeof(observation) && observation.runtime_reserved == 0 &&
        observation.runtime_activity <= URGAL_INPUT_ACTIVITY_MAX && observation.proc_generation <= max_exact_json) {
        value += ",\"runtime_activity\":" + std::to_string(observation.runtime_activity) +
                 ",\"proc_generation\":" + std::to_string(observation.proc_generation);
    }
    value += "}";
    set_return_string(r_ret, value);
}

void call_core_host_observe_selbtn(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*,
                                   GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    const auto* inst = static_cast<const UrgalCoreHostInstance*>(instance);
    const auto* ext = (inst && can_enter_core(*inst)) ? selbtn_observation_api(inst->api) : nullptr;
    if (!ext || !inst->core_instance) {
        set_return_string(r_ret, "");
        return;
    }
    UrgalSelbtnObservationV1 row{};
    row.struct_size = static_cast<uint32_t>(sizeof(row));
    constexpr auto exact = (uint64_t{1} << 53) - 1;
    if (ext->observe_selbtn(inst->core_instance, &row) != URGAL_CORE_OK ||
        row.struct_size != sizeof(row) || !row.frame_index ||
        row.frame_index != inst->frame_index || row.frame_index > exact ||
        row.wait_sequence > exact || row.delivered_sequence > exact || row.consumed_sequence > exact ||
        row.scope > URGAL_SELBTN_SCOPE_HELD || row.choice_count > URGAL_SELBTN_MAX_CHOICES ||
        bool(row.scope) != bool(row.wait_sequence) ||
        (row.scope != URGAL_SELBTN_SCOPE_OFFERS && row.choice_count) ||
        (row.scope == URGAL_SELBTN_SCOPE_HELD ? row.held_slot >= URGAL_SELBTN_MAX_CHOICES : row.held_slot != 0) ||
        (row.delivered_sequence ? row.delivered_slot >= URGAL_SELBTN_MAX_CHOICES : row.delivered_slot != 0) ||
        (row.consumed_sequence ? (row.consumed_sequence != row.delivered_sequence ||
                                row.consumed_slot != row.delivered_slot) : row.consumed_slot != 0)) {
        set_return_string(r_ret, "");
        return;
    }
    bool seen[URGAL_SELBTN_MAX_CHOICES]{};
    std::string choices = "[";
    for (uint32_t i = 0; i < row.choice_count; ++i) {
        const auto& choice = row.choices[i];
        if (choice.slot >= URGAL_SELBTN_MAX_CHOICES || seen[choice.slot] ||
            choice.left < 0 || choice.top < 0 || choice.right <= choice.left || choice.bottom <= choice.top ||
            choice.right > int32_t(kMaxFramebufferDim) || choice.bottom > int32_t(kMaxFramebufferDim)) {
            set_return_string(r_ret, "");
            return;
        }
        seen[choice.slot] = true;
        if (i) choices += ",";
        choices += "[" + std::to_string(choice.slot) + "," + std::to_string(choice.left) +
            "," + std::to_string(choice.top) + "," + std::to_string(choice.right) +
            "," + std::to_string(choice.bottom) + "]";
    }
    choices += "]";
    const std::string value = "{\"schema\":1,\"frame\":" + std::to_string(row.frame_index) +
        ",\"scope\":" + std::to_string(row.scope) + ",\"wait_sequence\":" + std::to_string(row.wait_sequence) +
        ",\"held_slot\":" + std::to_string(row.held_slot) + ",\"delivered_sequence\":" + std::to_string(row.delivered_sequence) +
        ",\"delivered_slot\":" + std::to_string(row.delivered_slot) + ",\"consumed_sequence\":" + std::to_string(row.consumed_sequence) +
        ",\"consumed_slot\":" + std::to_string(row.consumed_slot) + ",\"choices\":" + choices + "}";
    set_return_string(r_ret, value);
}

void call_core_host_observe_group(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args,
                                  GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    const auto* inst = static_cast<const UrgalCoreHostInstance*>(instance);
    const auto* ext = (inst && can_enter_core(*inst)) ? group_observation_api(inst->api) : nullptr;
    if (!ext || !inst->core_instance) {
        set_return_string(r_ret, "");
        return;
    }
    UrgalGroupObservationV1 row{};
    row.struct_size = static_cast<uint32_t>(sizeof(row));
    constexpr auto exact = (uint64_t{1} << 53) - 1;
    const auto include_choices = variant_to_int64(args[0]);
    if (include_choices < 0 || include_choices > 1 ||
        ext->observe_group(inst->core_instance, static_cast<uint32_t>(include_choices), &row) != URGAL_CORE_OK ||
        row.struct_size != sizeof(row) || row.frame_index == 0 || row.frame_index != inst->frame_index ||
        row.frame_index > exact || row.wait_sequence > exact ||
        row.delivered_sequence > exact || row.consumed_sequence > exact ||
        row.scope > URGAL_GROUP_SCOPE_UNADMITTED_WAIT || row.choice_count > URGAL_GROUP_MAX_CHOICES ||
        (row.scope == URGAL_GROUP_SCOPE_OFFERS || row.scope == URGAL_GROUP_SCOPE_HELD ||
         row.scope == URGAL_GROUP_SCOPE_UNADMITTED_WAIT) != bool(row.wait_sequence) ||
        (row.scope != URGAL_GROUP_SCOPE_OFFERS && (row.choice_count || row.hovered_valid)) ||
        row.hovered_valid > 1 || (row.hovered_valid ? row.hovered_number < 0 : row.hovered_number != 0) ||
        (row.scope == URGAL_GROUP_SCOPE_HELD ? row.held_number < 0 : row.held_number != 0) ||
        (row.delivered_sequence ? row.delivered_number < 0 : row.delivered_number != 0) ||
        (row.consumed_sequence ? (row.consumed_sequence != row.delivered_sequence ||
                                 row.consumed_number != row.delivered_number) : row.consumed_number != 0)) {
        set_return_string(r_ret, "");
        return;
    }
    int32_t previous = -1;
    bool hovered = false;
    std::string choices = "[";
    for (uint32_t i = 0; i < row.choice_count; ++i) {
        const auto& choice = row.choices[i];
        if (choice.number <= previous || choice.x < 0 || choice.y < 0 ||
            choice.x >= int32_t(kMaxFramebufferDim) || choice.y >= int32_t(kMaxFramebufferDim)) {
            set_return_string(r_ret, "");
            return;
        }
        previous = choice.number;
        hovered |= choice.number == row.hovered_number;
        if (i) choices += ",";
        choices += "[" + std::to_string(choice.number) + "," + std::to_string(choice.x) +
            "," + std::to_string(choice.y) + "]";
    }
    if (row.hovered_valid && !hovered) {
        set_return_string(r_ret, "");
        return;
    }
    set_return_string(r_ret, "{\"schema\":1,\"frame\":" + std::to_string(row.frame_index) +
        ",\"scope\":" + std::to_string(row.scope) + ",\"wait_sequence\":" + std::to_string(row.wait_sequence) +
        ",\"hovered_valid\":" + std::to_string(row.hovered_valid) + ",\"hovered_number\":" + std::to_string(row.hovered_number) +
        ",\"held_number\":" + std::to_string(row.held_number) + ",\"delivered_sequence\":" + std::to_string(row.delivered_sequence) +
        ",\"delivered_number\":" + std::to_string(row.delivered_number) + ",\"consumed_sequence\":" + std::to_string(row.consumed_sequence) +
        ",\"consumed_number\":" + std::to_string(row.consumed_number) + ",\"choices\":" + choices + "]}");
}

void call_core_host_observe_mwnd(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args,
                                 GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    const auto* inst = static_cast<const UrgalCoreHostInstance*>(instance);
    const auto* ext = (inst && can_enter_core(*inst)) ? mwnd_observation_api(inst->api) : nullptr;
    if (!ext || !inst->core_instance) {
        set_return_string(r_ret, "");
        return;
    }
    UrgalMwndObservationV1 row{};
    row.struct_size = static_cast<uint32_t>(sizeof(row));
    constexpr auto exact = (uint64_t{1} << 53) - 1;
    const auto include_choices = variant_to_int64(args[0]);
    if (include_choices < 0 || include_choices > 1 ||
        ext->observe_mwnd(inst->core_instance, static_cast<uint32_t>(include_choices), &row) != URGAL_CORE_OK ||
        row.struct_size != sizeof(row) || row.frame_index == 0 || row.frame_index != inst->frame_index ||
        row.frame_index > exact || row.wait_sequence > exact ||
        row.delivered_sequence > exact || row.consumed_sequence > exact ||
        row.scope > URGAL_MWND_SCOPE_UNADMITTED_WAIT || row.choice_count > URGAL_MWND_MAX_CHOICES ||
        (row.scope != URGAL_MWND_SCOPE_UNOBSERVED) != bool(row.wait_sequence) ||
        (!include_choices && (row.scope == URGAL_MWND_SCOPE_OFFERS || row.scope == URGAL_MWND_SCOPE_HELD)) ||
        (row.scope != URGAL_MWND_SCOPE_OFFERS && (row.choice_count || row.hovered_valid)) ||
        row.hovered_valid > 1 || (row.hovered_valid ? row.hovered_slot >= URGAL_MWND_MAX_CHOICES : row.hovered_slot != 0) ||
        (row.scope == URGAL_MWND_SCOPE_HELD ? row.held_slot >= URGAL_MWND_MAX_CHOICES : row.held_slot != 0) ||
        (row.delivered_sequence ? row.delivered_slot >= URGAL_MWND_MAX_CHOICES : row.delivered_slot != 0) ||
        (row.consumed_sequence ? (row.consumed_sequence != row.delivered_sequence ||
                                 row.consumed_slot != row.delivered_slot) : row.consumed_slot != 0)) {
        set_return_string(r_ret, "");
        return;
    }
    int32_t previous = -1;
    bool hovered = false;
    std::string choices = "[";
    for (uint32_t i = 0; i < row.choice_count; ++i) {
        const auto& choice = row.choices[i];
        if (choice.slot >= URGAL_MWND_MAX_CHOICES || static_cast<int32_t>(choice.slot) <= previous ||
            choice.x < 0 || choice.y < 0 || choice.x >= int32_t(kMaxFramebufferDim) || choice.y >= int32_t(kMaxFramebufferDim)) {
            set_return_string(r_ret, "");
            return;
        }
        previous = static_cast<int32_t>(choice.slot);
        hovered |= choice.slot == row.hovered_slot;
        if (i) choices += ",";
        choices += "[" + std::to_string(choice.slot) + "," + std::to_string(choice.x) +
            "," + std::to_string(choice.y) + "]";
    }
    if (row.hovered_valid && !hovered) {
        set_return_string(r_ret, "");
        return;
    }
    set_return_string(r_ret, "{\"schema\":1,\"frame\":" + std::to_string(row.frame_index) +
        ",\"scope\":" + std::to_string(row.scope) + ",\"wait_sequence\":" + std::to_string(row.wait_sequence) +
        ",\"hovered_valid\":" + std::to_string(row.hovered_valid) + ",\"hovered_slot\":" + std::to_string(row.hovered_slot) +
        ",\"held_slot\":" + std::to_string(row.held_slot) + ",\"delivered_sequence\":" + std::to_string(row.delivered_sequence) +
        ",\"delivered_slot\":" + std::to_string(row.delivered_slot) + ",\"consumed_sequence\":" + std::to_string(row.consumed_sequence) +
        ",\"consumed_slot\":" + std::to_string(row.consumed_slot) + ",\"choices\":" + choices + "]}");
}

// push_input_event(kind, code, x, y, pressed):
//   kind 0: pointer move   (x, y, button=code)
//   kind 1: pointer button (pressed ? DOWN : UP, x, y, button=code)
//   kind 2: pointer wheel  (wheel_dx=x, wheel_dy=y)
//   kind 3: key event      (pressed > 1 ? REPEAT : (pressed ? DOWN : UP), keycode=code)
void call_core_host_push_input_event(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 5) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    if (!can_enter_core(*inst)) { set_return_bool(r_ret, false); return; }
    if (!inst->core_instance || !inst->api) {
        inst->last_error = "push_input_event: no active core instance";
        set_return_bool(r_ret, false);
        return;
    }

    const int64_t kind = variant_to_int64(args[0]);
    const int64_t raw_code = std::max<int64_t>(0, variant_to_int64(args[1]));
    const double raw_x = variant_to_float(args[2]);
    const double raw_y = variant_to_float(args[3]);
    const int64_t pressed = variant_to_int64(args[4]);
    constexpr double max_coord = std::numeric_limits<float>::max();
    if (!std::in_range<uint32_t>(raw_code) || !std::isfinite(raw_x) || !std::isfinite(raw_y) ||
        std::abs(raw_x) > max_coord || std::abs(raw_y) > max_coord) {
        inst->last_error = "push_input_event: input is outside the native range";
        set_return_bool(r_ret, false);
        return;
    }
    const auto code = static_cast<uint32_t>(raw_code);
    const auto x = static_cast<float>(raw_x);
    const auto y = static_cast<float>(raw_y);

    int32_t rc = URGAL_CORE_ERR_UNSUPPORTED;
    if (kind == 0 || kind == 1 || kind == 2) {
        if (!inst->api->on_pointer) {
            inst->last_error = "push_input_event: core does not implement on_pointer";
            set_return_bool(r_ret, false);
            return;
        }
        if (kind == 0) {
            rc = inst->api->on_pointer(inst->core_instance, URGAL_POINTER_MOVE, x, y, code, 0.0f, 0.0f, 0u);
        } else if (kind == 1) {
            uint32_t pkind = pressed != 0 ? URGAL_POINTER_DOWN : URGAL_POINTER_UP;
            rc = inst->api->on_pointer(inst->core_instance, pkind, x, y, code, 0.0f, 0.0f, 0u);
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
        rc = inst->api->on_key(inst->core_instance, kkind, code, 0u, 0u, 0u);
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
    inst->last_error.clear();
    set_return_bool(r_ret, true);
}

void call_core_host_pull_audio_f32_bytes(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError* err) {
    if (argc < 1) { err->error = GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS; return; }
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    int64_t frame_count = variant_to_int64(args[0]);
    if (!can_enter_core(*inst) || !inst->core_instance || !inst->api || !inst->api->audio_pull_f32 || frame_count <= 0) {
        set_return_raw_bytes(r_ret, nullptr, 0);
        return;
    }
    uint32_t clamped = frame_count > static_cast<int64_t>(kMaxAudioFramesPerPull)
        ? kMaxAudioFramesPerPull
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
    if (!inst || !can_enter_core(*inst) || !inst->core_instance || !inst->api || !inst->api->acquire_framebuffer || !inst->api->release_framebuffer) {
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
        ScopeGuard release_guard([&] {
            inst->api->release_framebuffer(inst->core_instance, &view);
        });

        if (auto rows = PixelRows::checked(view, StridePolicy::ZeroMeansTight)) {
            inst->fb_width = view.width;
            inst->fb_height = view.height;
            // The return helper synchronously copies into Godot-owned bytes.
            // A tightly packed RGBA lease needs no intermediate C++ vector.
            if (!rows->bgra && rows->stride == rows->row_bytes) {
                set_return_raw_bytes(r_ret, rows->pixels, rows->packed_bytes);
                return;
            }
            rows->copy_rgba(out);
        }
    } catch (const std::bad_alloc&) {
        out.clear();
        inst->last_error = "acquire_framebuffer_rgba8: out of memory";
    }
    set_return_bytes(r_ret, out);
}

void call_core_host_get_framebuffer_width(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    const auto* inst = static_cast<const UrgalCoreHostInstance*>(instance);
    set_return_int(r_ret, can_read_owner_state(inst) ? static_cast<int64_t>(inst->fb_width) : 0);
}

void call_core_host_get_framebuffer_height(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    const auto* inst = static_cast<const UrgalCoreHostInstance*>(instance);
    set_return_int(r_ret, can_read_owner_state(inst) ? static_cast<int64_t>(inst->fb_height) : 0);
}

void call_core_host_acquire_render_ir_json(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    if (!inst || !can_enter_core(*inst)) {
        // A refused lookup must not retire the owner's previously returned
        // texture snapshot, including while a provider callback is active.
        set_return_string(r_ret, "");
        return;
    }
    // Keep the last owned snapshot locally during this acquisition. ABI
    // generations identify leases, not immutable texture contents.
    auto previous = std::exchange(inst->cached_ir_textures, {});
    inst->cached_ir_frame_index = 0;
    if (!inst->core_instance || !inst->api || !inst->api->acquire_render_ir || !inst->api->release_render_ir) {
        set_return_string(r_ret, "");
        return;
    }

    UrgalRenderIrWithProvenanceV1 extended{};
    auto& view = extended.base;
    view.struct_size = static_cast<uint32_t>(sizeof(extended));
    int32_t rc = inst->api->acquire_render_ir(inst->core_instance, &view);
    if (rc != URGAL_CORE_OK) {
        set_return_string(r_ret, "");
        return;
    }
    std::string out;
    try {
        ScopeGuard release_guard([&] {
            inst->api->release_render_ir(inst->core_instance, &view);
        });
        const char* error = nullptr;
        if (view.struct_size < sizeof(UrgalRenderIrViewV1) || !view.command_bytes || view.command_byte_len == 0u) {
            error = "acquire_render_ir_json: invalid frame descriptor";
        } else if (view.command_byte_len > kMaxRenderIrBytes) {
            error = "acquire_render_ir_json: payload exceeds 64 MiB limit";
        } else {
            error = core_host::render_textures::snapshot(extended, previous, inst->cached_ir_textures);
        }
        // A leased IR frame is one complete snapshot. Never publish a
        // command plan with a truncated/partially rejected texture table.
        if (error) {
            inst->cached_ir_textures.clear();
            inst->last_error = error;
        } else {
            out.assign(reinterpret_cast<const char*>(view.command_bytes), view.command_byte_len);
            inst->cached_ir_frame_index = inst->frame_index;
        }
    } catch (const std::bad_alloc&) {
        out.clear();
        inst->cached_ir_textures.clear();
        inst->last_error = "acquire_render_ir_json: out of memory";
    }
    set_return_string(r_ret, out);
}

void call_core_host_get_render_ir_texture_count(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    set_return_int(r_ret, can_read_owner_state(inst) ? static_cast<int64_t>(inst->cached_ir_textures.size()) : 0);
}

void call_core_host_get_render_ir_texture_id(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    const int64_t idx = (argc >= 1) ? variant_to_int64(args[0]) : -1;
    if (!can_read_owner_state(inst) || idx < 0 || static_cast<size_t>(idx) >= inst->cached_ir_textures.size()) {
        set_return_int(r_ret, 0);
        return;
    }
    set_return_int(r_ret, static_cast<int64_t>(inst->cached_ir_textures[static_cast<size_t>(idx)].texture_id));
}

void call_core_host_get_render_ir_texture_key(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    const int64_t idx = (argc >= 1) ? variant_to_int64(args[0]) : -1;
    if (!can_read_owner_state(inst) || idx < 0 || static_cast<size_t>(idx) >= inst->cached_ir_textures.size()) {
        set_return_string(r_ret, "");
        return;
    }
    set_return_string(r_ret, inst->cached_ir_textures[static_cast<size_t>(idx)].key);
}

void call_core_host_get_render_ir_texture_hash(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    const int64_t idx = (argc >= 1) ? variant_to_int64(args[0]) : -1;
    if (!can_read_owner_state(inst) || idx < 0 || static_cast<size_t>(idx) >= inst->cached_ir_textures.size()) {
        set_return_string(r_ret, "");
        return;
    }
    set_return_string(r_ret, inst->cached_ir_textures[static_cast<size_t>(idx)].hash_hex);
}

void call_core_host_get_render_ir_texture_width(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    const int64_t idx = (argc >= 1) ? variant_to_int64(args[0]) : -1;
    if (!can_read_owner_state(inst) || idx < 0 || static_cast<size_t>(idx) >= inst->cached_ir_textures.size()) {
        set_return_int(r_ret, 0);
        return;
    }
    set_return_int(r_ret, static_cast<int64_t>(inst->cached_ir_textures[static_cast<size_t>(idx)].width));
}

void call_core_host_get_render_ir_texture_height(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    const int64_t idx = (argc >= 1) ? variant_to_int64(args[0]) : -1;
    if (!can_read_owner_state(inst) || idx < 0 || static_cast<size_t>(idx) >= inst->cached_ir_textures.size()) {
        set_return_int(r_ret, 0);
        return;
    }
    set_return_int(r_ret, static_cast<int64_t>(inst->cached_ir_textures[static_cast<size_t>(idx)].height));
}

void call_core_host_get_render_ir_texture_provenance(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    const int64_t idx = (argc >= 1) ? variant_to_int64(args[0]) : -1;
    if (!can_read_owner_state(inst) || inst->cached_ir_frame_index != inst->frame_index ||
        idx < 0 || static_cast<size_t>(idx) >= inst->cached_ir_textures.size()) {
        set_return_string(r_ret, "unavailable");
        return;
    }
    const uint64_t token = inst->cached_ir_textures[static_cast<size_t>(idx)].immutable_token;
    if (token == 0 || inst->texture_instance_epoch == 0) {
        set_return_string(r_ret, "");
        return;
    }
    // No native addresses or lease pointers cross into Godot.
    set_return_string(r_ret, std::to_string(inst->texture_instance_epoch) + ":" + std::to_string(token));
}

void call_core_host_get_render_ir_texture_descriptor_receipt(void*, GDExtensionClassInstancePtr instance,
    const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    const auto* inst = static_cast<const UrgalCoreHostInstance*>(instance);
    const int64_t expected = argc == 1 ? variant_to_int64(args[0]) : -1;
    if (!can_read_owner_state(inst) || !can_enter_core(*inst) || !inst->core_instance ||
        expected <= 0 || uint64_t(expected) != inst->frame_index ||
        inst->cached_ir_frame_index != inst->frame_index) {
        set_return_raw_bytes(r_ret, nullptr, 0);
        return;
    }
    std::array<uint8_t, core_host::render_textures::kMaxDescriptorReceiptBytes> bytes;
    const size_t size = core_host::render_textures::ordered_descriptor_receipt(
        inst->texture_instance_epoch, inst->cached_ir_textures, bytes);
    set_return_raw_bytes(r_ret, size ? bytes.data() : nullptr, size);
}

void call_core_host_get_render_ir_texture_rgba8(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args, GDExtensionInt argc, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    const int64_t idx = (argc >= 1) ? variant_to_int64(args[0]) : -1;
    if (!can_read_owner_state(inst) || idx < 0 || static_cast<size_t>(idx) >= inst->cached_ir_textures.size()) {
        set_return_raw_bytes(r_ret, nullptr, 0);
        return;
    }
    set_return_bytes(r_ret, inst->cached_ir_textures[static_cast<size_t>(idx)].rgba8);
}

void call_core_host_pop_message_box(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr*, GDExtensionInt, GDExtensionVariantPtr r_ret, GDExtensionCallError*) {
    auto* inst = static_cast<UrgalCoreHostInstance*>(instance);
    if (!inst) {
        set_return_string(r_ret, "");
        return;
    }
    std::string msg;
    {
        std::lock_guard<std::mutex> lk(inst->msg_mutex);
        if (!inst->message_boxes.empty()) {
            msg = std::move(inst->message_boxes.front());
            inst->message_boxes.pop_front();
        }
    }
    set_return_string(r_ret, msg);
}

} // namespace

void register_core_host_bindings() {
    register_refcounted_class("UrgalCoreHost", core_host_create, free_refcounted<UrgalCoreHostInstance>,
                              [](GDExtensionStringNamePtr cls) {
        register_method(cls, "load_core", call_core_host_load_core, GDEXTENSION_VARIANT_TYPE_BOOL,
            {{"path_or_soname", GDEXTENSION_VARIANT_TYPE_STRING}});
        register_method(cls, "load_core_from_dirs", call_core_host_load_core_from_dirs, GDEXTENSION_VARIANT_TYPE_BOOL,
            {{"base_name", GDEXTENSION_VARIANT_TYPE_STRING}, {"search_dirs_csv", GDEXTENSION_VARIANT_TYPE_STRING}});
        register_method(cls, "load_core_from_paths", call_core_host_load_core_from_paths, GDEXTENSION_VARIANT_TYPE_BOOL,
            {{"base_name", GDEXTENSION_VARIANT_TYPE_STRING}, {"search_dirs", GDEXTENSION_VARIANT_TYPE_PACKED_STRING_ARRAY}});
        register_method(cls, "get_last_error", call_core_host_get_last_error, GDEXTENSION_VARIANT_TYPE_STRING, {});
        register_method(cls, "get_core_name", call_core_host_get_core_name, GDEXTENSION_VARIANT_TYPE_STRING, {});
        register_method(cls, "get_supported_render_modes", call_core_host_get_supported_render_modes, GDEXTENSION_VARIANT_TYPE_INT, {});
        register_method(cls, "set_overlay_dir", call_core_host_set_overlay_dir, GDEXTENSION_VARIANT_TYPE_NIL,
            {{"overlay_dir", GDEXTENSION_VARIANT_TYPE_STRING}});
        register_method(cls, "exclude_base_resource", call_core_host_exclude_base_resource, GDEXTENSION_VARIANT_TYPE_BOOL,
            {{"relative_path", GDEXTENSION_VARIANT_TYPE_STRING}});
        register_method(cls, "validate_local_child", call_core_host_validate_local_child, GDEXTENSION_VARIANT_TYPE_BOOL,
            {{"root", GDEXTENSION_VARIANT_TYPE_STRING}, {"relative", GDEXTENSION_VARIANT_TYPE_STRING}}, true);
        register_method(cls, "replace_file_same_fs", call_core_host_replace_file_same_fs, GDEXTENSION_VARIANT_TYPE_INT,
            {{"from_absolute", GDEXTENSION_VARIANT_TYPE_STRING}, {"to_absolute", GDEXTENSION_VARIANT_TYPE_STRING}}, true);
        register_method(cls, "create_instance", call_core_host_create_instance, GDEXTENSION_VARIANT_TYPE_BOOL,
            {{"game_dir", GDEXTENSION_VARIANT_TYPE_STRING}, {"save_dir", GDEXTENSION_VARIANT_TYPE_STRING},
             {"render_mode", GDEXTENSION_VARIANT_TYPE_INT}, {"logical_w", GDEXTENSION_VARIANT_TYPE_INT},
             {"logical_h", GDEXTENSION_VARIANT_TYPE_INT}});
        register_method(cls, "create_instance_with_read_provider", call_core_host_create_instance_with_read_provider, GDEXTENSION_VARIANT_TYPE_BOOL,
            {{"provider", GDEXTENSION_VARIANT_TYPE_OBJECT}, {"save_dir", GDEXTENSION_VARIANT_TYPE_STRING},
             {"render_mode", GDEXTENSION_VARIANT_TYPE_INT}, {"logical_w", GDEXTENSION_VARIANT_TYPE_INT}, {"logical_h", GDEXTENSION_VARIANT_TYPE_INT}});
        register_method(cls, "destroy_instance", call_core_host_destroy_instance, GDEXTENSION_VARIANT_TYPE_NIL, {});
        register_method(cls, "is_instance_active", call_core_host_is_instance_active, GDEXTENSION_VARIANT_TYPE_BOOL, {});
        register_method(cls, "step", call_core_host_step, GDEXTENSION_VARIANT_TYPE_INT,
            {{"dt_ms", GDEXTENSION_VARIANT_TYPE_INT}, {"virtual_clock_ms", GDEXTENSION_VARIANT_TYPE_INT}});
        register_method(cls, "enable_host_interactions", call_core_host_enable_interactions, GDEXTENSION_VARIANT_TYPE_BOOL, {});
        register_method(cls,"enable_host_bitmap_work",call_core_host_enable_bitmap_work,GDEXTENSION_VARIANT_TYPE_BOOL,
            {{"provider",GDEXTENSION_VARIANT_TYPE_OBJECT}});
        register_method(cls, "host_interaction_json", call_core_host_interaction, GDEXTENSION_VARIANT_TYPE_STRING, {});
        register_method(cls, "respond_host_interaction", call_core_host_respond_interaction, GDEXTENSION_VARIANT_TYPE_INT,
            {{"request_id", GDEXTENSION_VARIANT_TYPE_INT}, {"generation", GDEXTENSION_VARIANT_TYPE_INT}, {"action", GDEXTENSION_VARIANT_TYPE_INT}});
        register_method(cls, "get_frame_index", call_core_host_get_frame_index, GDEXTENSION_VARIANT_TYPE_INT, {});
        register_method(cls, "observe_input_json", call_core_host_observe_input, GDEXTENSION_VARIANT_TYPE_STRING, {});
        register_method(cls, "observe_selbtn_json", call_core_host_observe_selbtn, GDEXTENSION_VARIANT_TYPE_STRING, {});
        register_method(cls, "observe_group_json", call_core_host_observe_group, GDEXTENSION_VARIANT_TYPE_STRING,
            {{"include_choices", GDEXTENSION_VARIANT_TYPE_INT}});
        register_method(cls, "observe_mwnd_json", call_core_host_observe_mwnd, GDEXTENSION_VARIANT_TYPE_STRING,
            {{"include_choices", GDEXTENSION_VARIANT_TYPE_INT}});
        register_method(cls, "push_input_event", call_core_host_push_input_event, GDEXTENSION_VARIANT_TYPE_BOOL,
            {{"kind", GDEXTENSION_VARIANT_TYPE_INT}, {"code", GDEXTENSION_VARIANT_TYPE_INT},
             {"x", GDEXTENSION_VARIANT_TYPE_FLOAT}, {"y", GDEXTENSION_VARIANT_TYPE_FLOAT},
             {"pressed", GDEXTENSION_VARIANT_TYPE_INT}});
        register_method(cls, "pull_audio_f32_bytes", call_core_host_pull_audio_f32_bytes, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
            {{"frame_count", GDEXTENSION_VARIANT_TYPE_INT}});
        register_method(cls, "acquire_framebuffer_rgba8", call_core_host_acquire_framebuffer_rgba8, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, {});
        register_method(cls, "get_framebuffer_width", call_core_host_get_framebuffer_width, GDEXTENSION_VARIANT_TYPE_INT, {});
        register_method(cls, "get_framebuffer_height", call_core_host_get_framebuffer_height, GDEXTENSION_VARIANT_TYPE_INT, {});
        register_method(cls, "acquire_render_ir_json", call_core_host_acquire_render_ir_json, GDEXTENSION_VARIANT_TYPE_STRING, {});
        register_method(cls, "get_render_ir_texture_count", call_core_host_get_render_ir_texture_count, GDEXTENSION_VARIANT_TYPE_INT, {});
        register_method(cls, "get_render_ir_texture_id", call_core_host_get_render_ir_texture_id, GDEXTENSION_VARIANT_TYPE_INT,
            {{"index", GDEXTENSION_VARIANT_TYPE_INT}});
        register_method(cls, "get_render_ir_texture_key", call_core_host_get_render_ir_texture_key, GDEXTENSION_VARIANT_TYPE_STRING,
            {{"index", GDEXTENSION_VARIANT_TYPE_INT}});
        register_method(cls, "get_render_ir_texture_hash", call_core_host_get_render_ir_texture_hash, GDEXTENSION_VARIANT_TYPE_STRING,
            {{"index", GDEXTENSION_VARIANT_TYPE_INT}});
        register_method(cls, "get_render_ir_texture_width", call_core_host_get_render_ir_texture_width, GDEXTENSION_VARIANT_TYPE_INT,
            {{"index", GDEXTENSION_VARIANT_TYPE_INT}});
        register_method(cls, "get_render_ir_texture_height", call_core_host_get_render_ir_texture_height, GDEXTENSION_VARIANT_TYPE_INT,
            {{"index", GDEXTENSION_VARIANT_TYPE_INT}});
        register_method(cls, "get_render_ir_texture_provenance", call_core_host_get_render_ir_texture_provenance, GDEXTENSION_VARIANT_TYPE_STRING,
            {{"index", GDEXTENSION_VARIANT_TYPE_INT}});
        register_method(cls, "get_render_ir_texture_descriptor_receipt", call_core_host_get_render_ir_texture_descriptor_receipt,
            GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, {{"expected_frame", GDEXTENSION_VARIANT_TYPE_INT}});
        register_method(cls, "get_render_ir_texture_rgba8", call_core_host_get_render_ir_texture_rgba8, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
            {{"index", GDEXTENSION_VARIANT_TYPE_INT}});
        register_method(cls, "pop_message_box", call_core_host_pop_message_box, GDEXTENSION_VARIANT_TYPE_STRING, {});
    });
}

} // namespace urgal::gdext
