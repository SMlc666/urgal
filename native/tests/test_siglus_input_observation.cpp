/* Generated ordinary files only. No game, original executable or window. */
#include "urgal_core_loader.hpp"

#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <iostream>
#include <limits>
#include <vector>

#define CHECK(value) do { if (!(value)) { std::cerr << "SIGLUS_INPUT_OBSERVATION_REFUSED=" << __LINE__ << '\n'; std::exit(1); } } while (false)

static_assert(offsetof(UrgalCoreInputObservationApiV1, base) == 0);
static_assert(sizeof(UrgalCoreApiV1) ==
              offsetof(UrgalCoreApiV1, last_error) + sizeof(UrgalCoreApiV1::last_error));

namespace {
class Runtime {
public:
    const UrgalCoreApiV1* api;
    UrgalCoreInstance* instance = nullptr;
    uint64_t frame = 0;

    Runtime(const UrgalCoreApiV1* core, const char* game) : api(core) {
        UrgalCreateDescV1 setup{};
        setup.struct_size = sizeof(setup);
        setup.engine_kind = URGAL_ENGINE_SIGLUS;
        setup.nls = URGAL_NLS_SHIFT_JIS;
        setup.render_mode = URGAL_RENDER_MODE_CPU_FRAMEBUFFER;
        setup.viewport_width = 160;
        setup.viewport_height = 120;
        setup.game_root_utf8 = game;
        CHECK(api->create(&setup, &instance) == URGAL_CORE_OK && instance);
    }

    ~Runtime() { api->destroy(instance); }

    void tick() {
        UrgalStepResultV1 result{};
        result.struct_size = sizeof(result);
        CHECK(api->step(instance, 16000, &result) == URGAL_CORE_OK);
        CHECK(result.frame_index == ++frame);
    }
    UrgalInputObservationV1 observation() const {
        const auto* ext = urgal::input_observation_api(api);
        CHECK(ext);
        UrgalInputObservationV1 record{};
        record.struct_size = sizeof(record);
        CHECK(ext->observe_input(instance, &record) == URGAL_CORE_OK);
        CHECK(record.frame_index == frame);
        return record;
    }
    void key(uint32_t code, uint32_t kind) {
        CHECK(api->on_key(instance, kind, code, 0, 0, 0) == URGAL_CORE_OK);
    }
    void pointer(uint32_t kind, float x = 80.0f, float y = 60.0f) {
        CHECK(api->on_pointer(instance, kind, x, y, URGAL_MOUSE_BUTTON_LEFT,
                              0.0f, 0.0f, 0) == URGAL_CORE_OK);
    }
    std::vector<uint8_t> frame_bytes() const {
        UrgalFramebufferViewV1 view{};
        view.struct_size = sizeof(view);
        CHECK(api->acquire_framebuffer(instance, &view) == URGAL_CORE_OK);
        CHECK(view.width == 160 && view.height == 120 && view.byte_len == 160U * 120U * 4U);
        const std::vector<uint8_t> bytes(view.pixels, view.pixels + view.byte_len);
        api->release_framebuffer(instance, &view);
        return bytes;
    }
};

void same_wait(const Runtime& rt, const UrgalInputObservationV1& wait) {
    const auto current = rt.observation();
    CHECK(current.scope == URGAL_INPUT_SCOPE_HARD_DECIDE && current.wait_sequence == wait.wait_sequence &&
          current.offers == wait.offers && !current.consumed && !current.consumed_wait_sequence);
}

void controls(const UrgalCoreApiV1* api, const char* game, bool short_route) {
    Runtime rt(api, game);
    const auto* ext = urgal::input_observation_api(api);
    CHECK(ext);
    UrgalInputObservationV1 receipt{};
    receipt.struct_size = sizeof(receipt);
    CHECK(ext->observe_input(rt.instance, &receipt) == URGAL_CORE_ERR_NOT_FOUND);
    rt.tick();

    receipt.struct_size -= 1;
    CHECK(ext->observe_input(rt.instance, &receipt) == URGAL_CORE_ERR_ABI_MISMATCH);
    CHECK(receipt.frame_index == 0);
    receipt.struct_size = sizeof(receipt);
    const auto first = rt.observation();
    const auto canvas = rt.frame_bytes();
    CHECK(first.scope == URGAL_INPUT_SCOPE_HARD_DECIDE && first.wait_sequence &&
          first.offers == (URGAL_INPUT_OFFER_ENTER | URGAL_INPUT_OFFER_PRIMARY_POINTER) && !first.consumed);

    rt.tick();  // no input
    same_wait(rt, first);
    rt.key(0x0d, URGAL_KEY_UP);  // no down to consume
    CHECK(ext->observe_input(rt.instance, &receipt) == URGAL_CORE_ERR_NOT_FOUND);  // queued != consumed
    rt.tick();
    same_wait(rt, first);
    rt.key(0x41, URGAL_KEY_DOWN);
    rt.tick();
    rt.key(0x41, URGAL_KEY_UP);
    rt.tick();
    same_wait(rt, first);
    rt.key(0x0d, URGAL_KEY_DOWN);
    rt.tick();  // accepted by queue, not by the waiting VM
    same_wait(rt, first);
    rt.key(0x0d, URGAL_KEY_REPEAT);
    rt.tick();  // an ordinary repeat may preserve, but not create, a held proof
    same_wait(rt, first);
    rt.key(0x0d, URGAL_KEY_UP);
    rt.tick();
    const auto reached = rt.observation();
    CHECK(reached.consumed == URGAL_INPUT_OFFER_ENTER &&
          reached.consumed_wait_sequence == first.wait_sequence);
    CHECK(rt.frame_bytes() == canvas);  // actual frames, never used to choose actions
    if (short_route) {
        CHECK(reached.scope == URGAL_INPUT_SCOPE_UNOBSERVED && !reached.offers && !reached.wait_sequence);
        return;
    }

    // The next control is obtained from the native mask, not a scripted
    // gesture list. The generated program disabled Enter at this wait.
    CHECK(reached.scope == URGAL_INPUT_SCOPE_HARD_DECIDE &&
          reached.wait_sequence > first.wait_sequence && reached.offers == URGAL_INPUT_OFFER_PRIMARY_POINTER);
    rt.key(0x0d, URGAL_KEY_DOWN);
    rt.tick();
    rt.key(0x0d, URGAL_KEY_UP);
    rt.tick();  // the native disabled key cannot consume (or replay old evidence)
    same_wait(rt, reached);
    rt.pointer(URGAL_POINTER_DOWN);
    rt.tick();
    same_wait(rt, reached);
    rt.pointer(URGAL_POINTER_UP);
    rt.tick();
    const auto end = rt.observation();
    CHECK(end.scope == URGAL_INPUT_SCOPE_UNOBSERVED && !end.offers && !end.wait_sequence &&
          end.consumed == URGAL_INPUT_OFFER_PRIMARY_POINTER &&
          end.consumed_wait_sequence == reached.wait_sequence);
    rt.tick();
    CHECK(!rt.observation().consumed);
}
void no_receipt(const UrgalInputObservationV1& value) {
    CHECK(!value.consumed && !value.consumed_wait_sequence);
}

void refused_gestures_keep_gameplay(const UrgalCoreApiV1* api, const char* game) {
    for (const bool extra_down : {false, true}) {
        Runtime rt(api, game);
        rt.tick();
        const auto first = rt.observation();
        rt.key(0x0d, URGAL_KEY_REPEAT);
        rt.tick();
        same_wait(rt, first);
        if (extra_down) {
            rt.key(0x0d, URGAL_KEY_DOWN);  // still held from the repeat-only input
        }
        rt.key(0x0d, URGAL_KEY_UP);
        rt.tick();
        const auto next = rt.observation();
        no_receipt(next);
        CHECK(next.wait_sequence > first.wait_sequence &&
              next.offers == URGAL_INPUT_OFFER_PRIMARY_POINTER);
    }
    for (const bool duplicate : {false, true}) {
        Runtime rt(api, game);
        rt.tick();
        const auto first = rt.observation();
        rt.pointer(URGAL_POINTER_DOWN);
        rt.tick();
        same_wait(rt, first);
        rt.key(0x0d, URGAL_KEY_DOWN);
        rt.key(0x0d, URGAL_KEY_UP);
        rt.tick();
        const auto next = rt.observation();
        CHECK(next.consumed == URGAL_INPUT_OFFER_ENTER && next.consumed_wait_sequence == first.wait_sequence &&
              next.wait_sequence > first.wait_sequence &&
              next.offers == URGAL_INPUT_OFFER_PRIMARY_POINTER);
        if (duplicate) {
            rt.pointer(URGAL_POINTER_DOWN);  // still physical down, despite the new wait
        }
        rt.pointer(URGAL_POINTER_UP);
        rt.tick();
        const auto end = rt.observation();
        no_receipt(end);
        CHECK(end.scope == URGAL_INPUT_SCOPE_UNOBSERVED && !end.offers);
    }
    for (const float invalid : {-1.0f, -0.25f, 159.75f, 160.0f, std::numeric_limits<float>::quiet_NaN()}) {
        for (const bool invalid_down : {false, true}) {
            Runtime rt(api, game);
            rt.tick();
            const auto first = rt.observation();
            rt.pointer(URGAL_POINTER_DOWN, invalid_down ? invalid : 80.0f);
            rt.tick();
            same_wait(rt, first);
            rt.pointer(URGAL_POINTER_UP, invalid_down ? 80.0f : invalid);
            rt.tick();
            const auto next = rt.observation();
            no_receipt(next);
            CHECK(next.wait_sequence > first.wait_sequence &&
                  next.offers == URGAL_INPUT_OFFER_PRIMARY_POINTER);
        }
    }
    for (const bool resize : {false, true}) {
        Runtime rt(api, game);
        rt.tick();
        const auto first = rt.observation();
        rt.pointer(URGAL_POINTER_DOWN);
        if (resize) {
            CHECK(rt.api->on_resize(rt.instance, 160, 120) == URGAL_CORE_OK);
        } else {
            rt.pointer(URGAL_POINTER_MOVE, -0.25f);
        }
        rt.pointer(URGAL_POINTER_UP);
        rt.tick();
        const auto next = rt.observation();
        no_receipt(next);
        CHECK(next.wait_sequence > first.wait_sequence &&
              next.offers == URGAL_INPUT_OFFER_PRIMARY_POINTER);
    }
}
}  // namespace

int main(int argc, char** argv) {
    CHECK(argc == 5);
    auto current = urgal::UrgalCoreLoader::instance().load(argv[1]);
    auto old = urgal::UrgalCoreLoader::instance().load(argv[2]);
    CHECK(current.ok() && old.ok());
    CHECK(urgal::input_observation_api(nullptr) == nullptr &&
          urgal::input_observation_api(old.api) == nullptr);
    {
        Runtime old_caller(old.api, argv[3]);
        old_caller.tick();
        CHECK(!old_caller.frame_bytes().empty());
    }
    const auto* known = urgal::input_observation_api(current.api);
    CHECK(known);
    auto wrong = *known;
    wrong.observation_version += 1;
    CHECK(urgal::input_observation_api(&wrong.base) == nullptr);
    wrong.observation_version = URGAL_CORE_INPUT_OBSERVATION_VERSION_1;
    wrong.base.struct_size -= 1;
    CHECK(urgal::input_observation_api(&wrong.base) == nullptr);
    wrong.base.struct_size = sizeof(wrong);
    wrong.observe_input = nullptr;
    CHECK(urgal::input_observation_api(&wrong.base) == nullptr);

    controls(current.api, argv[3], false);
    controls(current.api, argv[4], true);
    refused_gestures_keep_gameplay(current.api, argv[3]);
    std::cout << "SIGLUS_INPUT_OBSERVATION=GENERATED_NATIVE_PASS\n";
}
