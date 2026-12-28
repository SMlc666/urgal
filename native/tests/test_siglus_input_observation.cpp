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
    CHECK(first.runtime_activity == URGAL_INPUT_ACTIVITY_KEY_WAIT);

    // An actual old V1 caller has only the former prefix allocation, not the
    // newer tail. The exact same successful event must fit without overwrite.
    struct OldInput { uint32_t struct_size, scope, offers, consumed; uint64_t frame_index, wait_sequence, consumed_wait_sequence; };
    struct OldGuard { OldInput row; uint64_t sentinel; };
    static_assert(sizeof(OldInput) == URGAL_INPUT_OBSERVATION_V1_PREFIX_SIZE);
    OldGuard legacy{};
    legacy.row.struct_size = static_cast<uint32_t>(sizeof(legacy.row));
    legacy.sentinel = UINT64_C(0x55aaddccbbaa9911);
    CHECK(ext->observe_input(rt.instance, reinterpret_cast<UrgalInputObservationV1*>(&legacy.row)) == URGAL_CORE_OK);
    CHECK(legacy.sentinel == UINT64_C(0x55aaddccbbaa9911) && legacy.row.struct_size == sizeof(OldInput));
    CHECK(legacy.row.frame_index == first.frame_index && legacy.row.scope == first.scope &&
          legacy.row.offers == first.offers && legacy.row.wait_sequence == first.wait_sequence &&
          legacy.row.consumed == first.consumed && legacy.row.consumed_wait_sequence == first.consumed_wait_sequence);

    rt.tick();  // no input
    same_wait(rt, first);
    CHECK(rt.observation().proc_generation == first.proc_generation);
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
        CHECK(reached.runtime_activity == URGAL_INPUT_ACTIVITY_TIME_WAIT && reached.proc_generation > first.proc_generation);
        return;
    }

    // The next control is obtained from the native mask, not a scripted
    // gesture list. The generated program disabled Enter at this wait.
    CHECK(reached.scope == URGAL_INPUT_SCOPE_HARD_DECIDE &&
          reached.wait_sequence > first.wait_sequence && reached.offers == URGAL_INPUT_OFFER_PRIMARY_POINTER);
    CHECK(reached.runtime_activity == URGAL_INPUT_ACTIVITY_KEY_WAIT && reached.proc_generation >= first.proc_generation);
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
    CHECK(end.runtime_activity == URGAL_INPUT_ACTIVITY_TIME_WAIT && end.proc_generation > reached.proc_generation);
    rt.tick();
    CHECK(!rt.observation().consumed && rt.observation().proc_generation == end.proc_generation);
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

UrgalSelbtnObservationV1 selection(const Runtime& rt) {
    const auto* ext = urgal::selbtn_observation_api(rt.api);
    CHECK(ext);
    UrgalSelbtnObservationV1 row{};
    row.struct_size = sizeof(row);
    CHECK(ext->observe_selbtn(rt.instance, &row) == URGAL_CORE_OK);
    CHECK(row.frame_index == rt.frame);
    return row;
}

void selection_controls(const UrgalCoreApiV1* api, const char* game,
                        bool late, bool wrong_index) {
    for (const std::size_t choice_index : {0U, 1U}) {
        if (wrong_index && choice_index == 0U) continue;
        Runtime rt(api, game);
        const auto* ext = urgal::selbtn_observation_api(api);
        CHECK(ext);
        UrgalSelbtnObservationV1 row{};
        row.struct_size = sizeof(row);
        CHECK(ext->observe_selbtn(rt.instance, &row) == URGAL_CORE_ERR_NOT_FOUND);
        rt.tick();
        row.struct_size = sizeof(row) - 1;
        CHECK(ext->observe_selbtn(rt.instance, &row) == URGAL_CORE_ERR_ABI_MISMATCH);
        CHECK(row.frame_index == 0);
        const auto first = selection(rt);
        CHECK(first.scope == URGAL_SELBTN_SCOPE_OFFERS && first.wait_sequence &&
              first.choice_count == 2 && first.choices[0].slot == 0 &&
              first.choices[1].slot == 2 && !first.delivered_sequence && !first.consumed_sequence);
        const auto& target = first.choices[choice_index];
        const auto& other = first.choices[1U - choice_index];
        auto center_x = [](const UrgalSelbtnChoiceV1& v) {
            return static_cast<float>(v.left + (v.right - v.left) / 2);
        };
        auto center_y = [](const UrgalSelbtnChoiceV1& v) {
            return static_cast<float>(v.top + (v.bottom - v.top) / 2);
        };
        const auto x = center_x(target);
        const auto y = center_y(target);

        // A release without down and a native hit of another row do not
        // deliver an action, and the original offer remains live.
        rt.pointer(URGAL_POINTER_UP, x, y);
        rt.tick();
        CHECK(selection(rt).wait_sequence == first.wait_sequence);
        CHECK(!selection(rt).delivered_sequence);
        rt.pointer(URGAL_POINTER_DOWN, x, y);
        row.struct_size = sizeof(row);
        CHECK(ext->observe_selbtn(rt.instance, &row) == URGAL_CORE_ERR_NOT_FOUND);
        rt.tick();
        const auto held = selection(rt);
        CHECK(held.scope == URGAL_SELBTN_SCOPE_HELD && !held.choice_count &&
              held.wait_sequence == first.wait_sequence && held.held_slot == target.slot &&
              !held.delivered_sequence && !held.consumed_sequence);
        rt.pointer(URGAL_POINTER_UP, center_x(other), center_y(other));
        rt.tick();
        CHECK(selection(rt).wait_sequence == first.wait_sequence && !selection(rt).delivered_sequence);

        rt.pointer(URGAL_POINTER_DOWN, x, y);
        rt.tick();
        CHECK(selection(rt).scope == URGAL_SELBTN_SCOPE_HELD &&
              selection(rt).held_slot == target.slot);
        rt.pointer(URGAL_POINTER_UP, x, y);
        rt.tick();
        const auto returned = selection(rt);
        CHECK(returned.delivered_sequence == first.wait_sequence && returned.delivered_slot == target.slot);
        if (late) {
            CHECK(!returned.consumed_sequence);
            for (int i = 0; i < 60; ++i) {
                rt.tick();
                CHECK(!selection(rt).consumed_sequence && !selection(rt).delivered_sequence);
            }
        } else {
            CHECK(returned.consumed_sequence == first.wait_sequence && returned.consumed_slot == target.slot);
        }
        const auto successor = rt.observation();
        CHECK(successor.offers == (wrong_index ? 0U : target.slot == 0U ? 3U : 2U));
        rt.tick();
        CHECK(!selection(rt).consumed_sequence && !selection(rt).delivered_sequence);
    }

    if (!late && !wrong_index) {
        Runtime rt(api, game);
        rt.tick();
        const auto first = selection(rt);
        const auto& row = first.choices[1];
        const float x = static_cast<float>(row.left + (row.right - row.left) / 2);
        const float y = static_cast<float>(row.top + (row.bottom - row.top) / 2);
        rt.pointer(URGAL_POINTER_DOWN, x, y);
        rt.tick();
        rt.pointer(URGAL_POINTER_DOWN, x, y);
        rt.tick();
        CHECK(selection(rt).scope == URGAL_SELBTN_SCOPE_UNOBSERVED);
        rt.pointer(URGAL_POINTER_UP, x, y);
        rt.tick();
        CHECK(!selection(rt).delivered_sequence && !selection(rt).consumed_sequence);
        CHECK(rt.observation().offers == 2U); // gameplay still works
    }
}

void continuous_selection_controls(const UrgalCoreApiV1* api, const char* game) {
    for (const bool second : {false, true}) {
        Runtime rt(api, game);
        rt.tick();
        uint64_t prior_selection = 0;
        uint64_t prior_hard = 0;
        auto advance_selection = [&](uint32_t first_slot, uint32_t last_slot) {
            const auto offered = selection(rt);
            CHECK(offered.scope == URGAL_SELBTN_SCOPE_OFFERS && offered.choice_count == 2 &&
                  offered.wait_sequence > prior_selection && offered.choices[0].slot == first_slot &&
                  offered.choices[1].slot == last_slot && !offered.delivered_sequence &&
                  !offered.consumed_sequence);
            const auto& target = offered.choices[second ? 1U : 0U];
            const float x = static_cast<float>(target.left + (target.right - target.left) / 2);
            const float y = static_cast<float>(target.top + (target.bottom - target.top) / 2);
            rt.pointer(URGAL_POINTER_DOWN, x, y);
            rt.tick();
            const auto held = selection(rt);
            CHECK(held.scope == URGAL_SELBTN_SCOPE_HELD &&
                  held.wait_sequence == offered.wait_sequence && held.held_slot == target.slot);
            rt.pointer(URGAL_POINTER_UP, x, y);
            rt.tick();
            const auto consumed = selection(rt);
            CHECK(consumed.delivered_sequence == offered.wait_sequence &&
                  consumed.consumed_sequence == offered.wait_sequence &&
                  consumed.delivered_slot == target.slot && consumed.consumed_slot == target.slot);
            prior_selection = offered.wait_sequence;
            // If the ordinary successor is another menu, an old-generation
            // duplicate UP cannot consume its same physical point.
            if (consumed.scope == URGAL_SELBTN_SCOPE_OFFERS) {
                CHECK(consumed.wait_sequence > prior_selection);
                rt.pointer(URGAL_POINTER_UP, x, y);
                rt.tick();
                const auto reopened = selection(rt);
                CHECK(reopened.scope == URGAL_SELBTN_SCOPE_OFFERS &&
                      reopened.wait_sequence == consumed.wait_sequence &&
                      !reopened.delivered_sequence && !reopened.consumed_sequence);
            } else {
                rt.tick();
                CHECK(!selection(rt).delivered_sequence && !selection(rt).consumed_sequence);
            }
        };
        auto advance_hard = [&]() {
            const auto offered = rt.observation();
            CHECK(offered.scope == URGAL_INPUT_SCOPE_HARD_DECIDE &&
                  offered.wait_sequence > prior_hard && offered.offers == 3U);
            CHECK(selection(rt).scope == URGAL_SELBTN_SCOPE_UNOBSERVED);
            if (second) {
                rt.pointer(URGAL_POINTER_DOWN);
                rt.tick();
                rt.pointer(URGAL_POINTER_UP);
            } else {
                rt.key(0x0d, URGAL_KEY_DOWN);
                rt.tick();
                rt.key(0x0d, URGAL_KEY_UP);
            }
            rt.tick();
            const auto consumed = rt.observation();
            CHECK(consumed.consumed_wait_sequence == offered.wait_sequence &&
                  consumed.consumed == (second ? URGAL_INPUT_OFFER_PRIMARY_POINTER : URGAL_INPUT_OFFER_ENTER));
            const auto next = selection(rt);
            CHECK(!next.delivered_sequence && !next.consumed_sequence);
            prior_hard = offered.wait_sequence;
        };
        advance_selection(0, 2);
        advance_selection(1, 3);
        advance_hard();
        // Hard generation and selection generation are different domains.
        CHECK(selection(rt).scope == URGAL_SELBTN_SCOPE_OFFERS &&
              selection(rt).wait_sequence > prior_selection);
        advance_selection(0, 3);
        advance_hard();
        CHECK(selection(rt).scope == URGAL_SELBTN_SCOPE_UNOBSERVED &&
              rt.observation().scope == URGAL_INPUT_SCOPE_UNOBSERVED);
        rt.tick();
        CHECK(!selection(rt).delivered_sequence && !selection(rt).consumed_sequence);
    }
}
}  // namespace

int main(int argc, char** argv) {
    CHECK(argc == 5 || argc == 8 || argc == 9);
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
    wrong.base.struct_size = sizeof(wrong) - 1;
    CHECK(urgal::input_observation_api(&wrong.base) == nullptr);
    wrong.base.struct_size = sizeof(wrong);
    wrong.observe_input = nullptr;
    CHECK(urgal::input_observation_api(&wrong.base) == nullptr);

    CHECK(urgal::mwnd_observation_api(old.api) == nullptr);
    const auto* mwnd = urgal::mwnd_observation_api(current.api);
    CHECK(mwnd);
    auto group_prefix = mwnd->group;
    group_prefix.selbtn.input.base.struct_size = sizeof(group_prefix);
    CHECK(urgal::group_observation_api(&group_prefix.selbtn.input.base) &&
          !urgal::mwnd_observation_api(&group_prefix.selbtn.input.base));
    auto invalid_mwnd = *mwnd;
    ++invalid_mwnd.mwnd_version;
    CHECK(urgal::group_observation_api(&invalid_mwnd.group.selbtn.input.base) &&
          !urgal::mwnd_observation_api(&invalid_mwnd.group.selbtn.input.base));
    invalid_mwnd = *mwnd;
    invalid_mwnd.observe_mwnd = nullptr;
    CHECK(!urgal::mwnd_observation_api(&invalid_mwnd.group.selbtn.input.base));
    invalid_mwnd = *mwnd;
    invalid_mwnd.group.selbtn.input.base.struct_size = sizeof(invalid_mwnd) - 1;
    CHECK(!urgal::mwnd_observation_api(&invalid_mwnd.group.selbtn.input.base));

    CHECK(urgal::selbtn_observation_api(old.api) == nullptr);
    auto only_v1 = *known;
    only_v1.base.struct_size = sizeof(only_v1);
    CHECK(urgal::selbtn_observation_api(&only_v1.base) == nullptr &&
          urgal::input_observation_api(&only_v1.base));
    if (argc >= 8) {
        const auto* tail = urgal::selbtn_observation_api(current.api);
        CHECK(tail);
        auto bad = *tail;
        bad.selbtn_version += 1;
        CHECK(!urgal::selbtn_observation_api(&bad.input.base) &&
              urgal::input_observation_api(&bad.input.base));
        bad = *tail;
        bad.input.base.struct_size = sizeof(bad) - 1;
        CHECK(!urgal::selbtn_observation_api(&bad.input.base) &&
              urgal::input_observation_api(&bad.input.base));
        bad = *tail;
        bad.observe_selbtn = nullptr;
        CHECK(!urgal::selbtn_observation_api(&bad.input.base));
        selection_controls(current.api, argv[5], false, false);
        selection_controls(current.api, argv[6], true, false);
        selection_controls(current.api, argv[7], false, true);
        if (argc == 9) {
            continuous_selection_controls(current.api, argv[8]);
            std::cout << "SIGLUS_SELBTN_CONTINUOUS=GENERATED_NATIVE_PASS\n";
        }
        std::cout << "SIGLUS_SELBTN_OBSERVATION=GENERATED_NATIVE_PASS\n";
    }
    controls(current.api, argv[3], false);
    controls(current.api, argv[4], true);
    refused_gestures_keep_gameplay(current.api, argv[3]);
    std::cout << "SIGLUS_INPUT_OBSERVATION=GENERATED_NATIVE_PASS\n";
}
