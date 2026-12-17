/* Generated fixture RGB565 only. No bytes, addresses, hashes or samples leave this helper. */
#ifndef URGAL_DDRAW_SOURCE565_H
#define URGAL_DDRAW_SOURCE565_H

#include <stddef.h>
#include <stdint.h>
#include <string.h>

enum urgal_ddraw_source_kind
{
    URGAL_DDRAW_UNVERIFIED,
    URGAL_DDRAW_COLOR_NEXT,
    URGAL_DDRAW_PRIOR_BLACK,
    URGAL_DDRAW_OTHER,
};

/* Address identities only, never read or released by this helper.
 * Called only after the strict same-allocation source guard refused. */
static inline const char *urgal_ddraw_refused_pointer_label(uintptr_t dib, uintptr_t heap, uintptr_t creation)
{
    if (!dib || !heap || !creation || heap == creation)
        return "source_allocation_pointer_metadata_unavailable";
    if (dib == heap)
        return "source_allocation_pointer_current_heap";
    if (dib == creation)
        return "source_allocation_pointer_creation_tag";
    return "source_allocation_pointer_neither";
}

enum urgal_ddraw_epoch_state
{
    URGAL_EPOCH_UNTRACKED,
    URGAL_EPOCH_LIVE,
    URGAL_EPOCH_RELEASING,
    URGAL_EPOCH_RELEASED,
    URGAL_EPOCH_RELEASE_FAILED,
    URGAL_EPOCH_RELEASED_PRESENT_DISCARD,
    URGAL_EPOCH_RELEASED_PRESENT_DISCARD_FIRST,
    URGAL_EPOCH_RELEASED_PRESENT_DISCARD_SECOND,
};

static inline int urgal_ddraw_is_present_release(enum urgal_ddraw_epoch_state state)
{
    return state == URGAL_EPOCH_RELEASED_PRESENT_DISCARD || state == URGAL_EPOCH_RELEASED_PRESENT_DISCARD_FIRST
            || state == URGAL_EPOCH_RELEASED_PRESENT_DISCARD_SECOND;
}

struct urgal_ddraw_owner_token
{
    uintptr_t address;
    unsigned int epoch;
    enum urgal_ddraw_epoch_state state;
};

struct urgal_ddraw_lifetime
{
    const char *birth, *active;
};

/* Address comparisons only. A retained owner record is not a pixel lease. */
static inline struct urgal_ddraw_lifetime urgal_ddraw_lifetime_assess(uintptr_t dib, uintptr_t active,
        unsigned int birth_epoch, enum urgal_ddraw_epoch_state birth_state,
        struct urgal_ddraw_owner_token front, struct urgal_ddraw_owner_token back)
{
    const int fl = front.epoch && front.address && front.state == URGAL_EPOCH_LIVE;
    const int bl = back.epoch && back.address && back.state == URGAL_EPOCH_LIVE;
    const int fa = fl && front.address == active, ba = bl && back.address == active;
    struct urgal_ddraw_lifetime r = {"untracked", "untracked"};

    if (!dib || !active || dib == active)
        return r;

    if ((fl && bl && (front.epoch == back.epoch || front.address == back.address))
            || (!birth_epoch && birth_state != URGAL_EPOCH_UNTRACKED)
            || (fl && front.epoch == birth_epoch && (front.address != dib || birth_state != URGAL_EPOCH_LIVE))
            || (bl && back.epoch == birth_epoch && (back.address != dib || birth_state != URGAL_EPOCH_LIVE)))
        return (struct urgal_ddraw_lifetime){"ambiguous", "ambiguous"};

    r.active = fa ? "front_owner" : ba ? "back_owner" : "untracked";
    if (birth_epoch && birth_state == URGAL_EPOCH_LIVE)
        r.birth = ((fl && front.epoch == birth_epoch) || (bl && back.epoch == birth_epoch))
                ? "live_retained" : "live_owner_unbound";
    else if (birth_epoch && (birth_state == URGAL_EPOCH_RELEASED
            || urgal_ddraw_is_present_release(birth_state)))
        r.birth = ((fl && front.address == dib) || (bl && back.address == dib))
                ? "released_address_reused" : "released";
    else if (birth_epoch && birth_state == URGAL_EPOCH_RELEASING)
        r.birth = "release_pending";
    else if (birth_epoch && birth_state == URGAL_EPOCH_RELEASE_FAILED)
        r.birth = "release_failed";
    return r;
}

/* Two observations must agree on the non-recycled DIB birth epoch.
 * A live or mismatched pre-guard record cannot certify chronology. */
static inline struct urgal_ddraw_lifetime urgal_ddraw_lifetime_with_guard(uintptr_t dib, uintptr_t active,
        unsigned int pre_epoch, enum urgal_ddraw_epoch_state pre_state,
        unsigned int birth_epoch, enum urgal_ddraw_epoch_state birth_state, unsigned int discard_count,
        struct urgal_ddraw_owner_token front, struct urgal_ddraw_owner_token back)
{
    struct urgal_ddraw_lifetime r = urgal_ddraw_lifetime_assess(dib, active, birth_epoch, birth_state, front, back);

    if (pre_epoch && pre_epoch == birth_epoch && pre_state == birth_state && !strcmp(r.birth, "released"))
    {
        if (urgal_ddraw_is_present_release(birth_state))
        {
            if (discard_count == 2 && birth_state == URGAL_EPOCH_RELEASED_PRESENT_DISCARD_FIRST)
                r.birth = "released_before_guard_present_discard_first";
            else if (discard_count == 2 && birth_state == URGAL_EPOCH_RELEASED_PRESENT_DISCARD_SECOND)
                r.birth = "released_before_guard_present_discard_second";
            else
                r.birth = "released_before_guard_present_discard";
        }
        else if (birth_state == URGAL_EPOCH_RELEASED)
            r.birth = "released_before_guard_unattributed";
    }
    return r;
}

static inline const char *urgal_ddraw_ingress_join(const char *birth_label, unsigned int attempts,
        unsigned int written_epoch, unsigned int birth_epoch, uintptr_t active, struct urgal_ddraw_owner_token back)
{
    if (!strcmp(birth_label, "released_before_guard_present_discard_first")
            && attempts == 1 && written_epoch && birth_epoch && written_epoch != birth_epoch
            && active && back.epoch == written_epoch && back.address == active && back.state == URGAL_EPOCH_LIVE)
        return "released_first_ingress_active";
    return birth_label;
}

static inline enum urgal_ddraw_source_kind urgal_ddraw_classify565(const void *bits, size_t size, unsigned int pitch)
{
    static const unsigned int expected[] = {0x07ff, 0xffe0, 0xf81f, 0x001f};
    const volatile unsigned char *row = bits;
    unsigned int x, y, rgb_mask = 0;
    int matches_next = 1;

    if (!row || pitch < 640 * 2 || pitch > 4096 || size < (size_t)pitch * 480)
        return URGAL_DDRAW_UNVERIFIED;

    for (y = 0; y < 480; ++y, row += pitch)
    {
        for (x = 0; x < 640; ++x)
        {
            unsigned int pixel = row[x * 2] | (row[x * 2 + 1] << 8);
            rgb_mask |= pixel;
            if (pixel != expected[(y >= 240) * 2 + (x >= 320)])
                matches_next = 0;
        }
    }

    if (matches_next)
        return URGAL_DDRAW_COLOR_NEXT;
    return rgb_mask ? URGAL_DDRAW_OTHER : URGAL_DDRAW_PRIOR_BLACK;
}

#endif
