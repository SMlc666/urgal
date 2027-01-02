#include "core_host_state.hpp"

namespace urgal::gdext {

UrgalCoreHostInstance::~UrgalCoreHostInstance() {
    try { destroy_instance(); } catch (...) {}
}

void UrgalCoreHostInstance::destroy_instance() {
    const core_host::ActiveFlag busy(core_transition);
    core_host::ScopeGuard close_vfs([&] { reset_vfs_session(); });
    auto* old = std::exchange(core_instance, nullptr);
    fb_width = 0;
    fb_height = 0;
    frame_index = 0;
    interactions_enabled = false;
    interaction_pending = false;
    cached_ir_frame_index = 0;
    if (texture_instance_epoch != 0) {
        texture_instance_epoch = texture_instance_epoch == std::numeric_limits<uint64_t>::max()
            ? 0 : texture_instance_epoch + 1;
    }
    cached_ir_textures.clear();
    virtual_clock_us.store(core_host::kNoVirtualClock, std::memory_order_relaxed);
    core_host::ScopeGuard clear_messages([&] {
        std::lock_guard<std::mutex> lk(msg_mutex);
        message_boxes.clear();
    });
    if (old && api && api->destroy) api->destroy(old);
    bitmap_work_provider.reset();
}

} // namespace urgal::gdext
