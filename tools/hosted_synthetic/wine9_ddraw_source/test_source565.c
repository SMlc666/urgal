/* Pure generated software control; no Wine, X11 or loaded process required. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "urgal_ddraw_source565.h"

static void require(int ok, const char *what)
{
    if (!ok) {
        fprintf(stderr, "SYNTH_DDRAW_SOURCE565_TEST=FAIL:%s\n", what);
        exit(1);
    }
}

static void test_pointer_provenance(void)
{
    static const struct
    {
        uintptr_t dib, heap, creation;
        const char *expected;
    } cases[] =
    {
        {1, 1, 2, "source_allocation_pointer_current_heap"},
        {2, 1, 2, "source_allocation_pointer_creation_tag"},
        {3, 1, 2, "source_allocation_pointer_neither"},
        {0, 1, 2, "source_allocation_pointer_metadata_unavailable"},
        {2, 0, 2, "source_allocation_pointer_metadata_unavailable"},
        {1, 1, 0, "source_allocation_pointer_metadata_unavailable"},
        {1, 1, 1, "source_allocation_pointer_metadata_unavailable"},
        {3, 1, 1, "source_allocation_pointer_metadata_unavailable"},
    };
    for (size_t i = 0; i < sizeof(cases) / sizeof(*cases); ++i)
        require(!strcmp(urgal_ddraw_refused_pointer_label(cases[i].dib, cases[i].heap, cases[i].creation),
                        cases[i].expected), "pointer_metadata_truth_table");
}

static void expect_lifetime(uintptr_t dib, uintptr_t active, unsigned int birth, enum urgal_ddraw_epoch_state state,
        struct urgal_ddraw_owner_token front, struct urgal_ddraw_owner_token back,
        const char *birth_label, const char *active_label)
{
    struct urgal_ddraw_lifetime r = urgal_ddraw_lifetime_assess(dib, active, birth, state, front, back);
    require(!strcmp(r.birth,birth_label) && !strcmp(r.active,active_label), "lifetime_truth_table");
}

static void test_lifetime_provenance(void)
{
    const struct urgal_ddraw_owner_token a = {1, 1, URGAL_EPOCH_LIVE}, b = {2, 2, URGAL_EPOCH_LIVE};
    const struct urgal_ddraw_owner_token reused = {1, 3, URGAL_EPOCH_LIVE};
    const struct urgal_ddraw_owner_token no = {0};
    const struct urgal_ddraw_owner_token claimed = {2, 2, URGAL_EPOCH_RELEASING};

    /* Marker identities are symbolic integers, never real raster addresses. */
    expect_lifetime(1,2,1,URGAL_EPOCH_LIVE,a,b,"live_retained","back_owner"); /* rotate view, not owner */
    expect_lifetime(1,2,1,URGAL_EPOCH_LIVE,b,a,"live_retained","front_owner");
    expect_lifetime(1,2,1,URGAL_EPOCH_LIVE,no,b,"live_owner_unbound","back_owner");
    expect_lifetime(1,2,1,URGAL_EPOCH_RELEASING,no,b,"release_pending","back_owner");
    expect_lifetime(1,2,1,URGAL_EPOCH_RELEASE_FAILED,no,b,"release_failed","back_owner");
    expect_lifetime(1,2,1,URGAL_EPOCH_RELEASED,no,b,"released","back_owner");
    expect_lifetime(1,2,1,URGAL_EPOCH_RELEASED,reused,b,"released_address_reused","back_owner");
    expect_lifetime(1,2,1,URGAL_EPOCH_RELEASED,a,b,"ambiguous","ambiguous"); /* contradictory old token */
    expect_lifetime(1,2,1,URGAL_EPOCH_RELEASED,reused,a,"ambiguous","ambiguous"); /* two owner records */
    expect_lifetime(1,2,1,URGAL_EPOCH_RELEASED,no,claimed,"released","untracked");
    expect_lifetime(1,2,0,URGAL_EPOCH_UNTRACKED,no,b,"untracked","back_owner"); /* cap or no birth proof */
    expect_lifetime(1,2,0,URGAL_EPOCH_UNTRACKED,no,no,"untracked","untracked"); /* disabled */
    expect_lifetime(1,1,1,URGAL_EPOCH_RELEASED,no,reused,"untracked","untracked"); /* out of this refusal */
    expect_lifetime(1,0,1,URGAL_EPOCH_RELEASED,reused,no,"untracked","untracked");
}

static void test_release_before_guard(void)
{
    const struct urgal_ddraw_owner_token b = {2, 2, URGAL_EPOCH_LIVE}, no = {0};
    const struct urgal_ddraw_owner_token reused = {1, 3, URGAL_EPOCH_LIVE};
    const struct
    {
        unsigned int pre_epoch;
        enum urgal_ddraw_epoch_state pre, post;
        const char *expected;
    } cases[] =
    {
        {1, URGAL_EPOCH_RELEASED_PRESENT_DISCARD, URGAL_EPOCH_RELEASED_PRESENT_DISCARD,
            "released_before_guard_present_discard"},
        {1, URGAL_EPOCH_RELEASED, URGAL_EPOCH_RELEASED, "released_before_guard_unattributed"},
        {1, URGAL_EPOCH_LIVE, URGAL_EPOCH_RELEASED_PRESENT_DISCARD, "released"},
        {1, URGAL_EPOCH_RELEASING, URGAL_EPOCH_RELEASED_PRESENT_DISCARD, "released"},
        {2, URGAL_EPOCH_RELEASED_PRESENT_DISCARD, URGAL_EPOCH_RELEASED_PRESENT_DISCARD, "released"},
        {0, URGAL_EPOCH_UNTRACKED, URGAL_EPOCH_RELEASED_PRESENT_DISCARD, "released"},
        {1, URGAL_EPOCH_RELEASED, URGAL_EPOCH_RELEASED_PRESENT_DISCARD, "released"},
        {1, URGAL_EPOCH_RELEASE_FAILED, URGAL_EPOCH_RELEASE_FAILED, "release_failed"},
    };
    struct urgal_ddraw_lifetime r;
    size_t i;
    unsigned int count;
    static const enum urgal_ddraw_epoch_state ordinals[] = {
        URGAL_EPOCH_RELEASED_PRESENT_DISCARD_FIRST, URGAL_EPOCH_RELEASED_PRESENT_DISCARD_SECOND,
    };
    static const char *const labels[] = {
        "released_before_guard_present_discard_first", "released_before_guard_present_discard_second",
    };

    for (i = 0; i < sizeof(ordinals) / sizeof(*ordinals); ++i)
        for (count = 0; count < 4; ++count)
        {
            r = urgal_ddraw_lifetime_with_guard(1, 2, 1, ordinals[i], 1, ordinals[i], count, no, b);
            require(!strcmp(r.birth, count == 2 ? labels[i] : "released_before_guard_present_discard"),
                    "exactly_two_prior_attempts_for_ordinal");
        }
    r = urgal_ddraw_lifetime_with_guard(1, 2, 2, ordinals[0], 1, ordinals[0], 2, no, b);
    require(!strcmp(r.birth, "released"), "foreign_epoch_has_no_ordinal");

    for (i = 0; i < sizeof(cases) / sizeof(*cases); ++i)
    {
        r = urgal_ddraw_lifetime_with_guard(1, 2, cases[i].pre_epoch, cases[i].pre, 1, cases[i].post, 2, no, b);
        require(!strcmp(r.birth, cases[i].expected) && !strcmp(r.active, "back_owner"), "before_guard_exact_epoch");
    }

    r = urgal_ddraw_lifetime_with_guard(1, 2, 1, URGAL_EPOCH_RELEASED_PRESENT_DISCARD,
            1, URGAL_EPOCH_RELEASED_PRESENT_DISCARD, 2, reused, b);
    require(!strcmp(r.birth, "released_address_reused"), "reused_must_not_hide_new_owner");
    r = urgal_ddraw_lifetime_with_guard(1, 2, 1, URGAL_EPOCH_RELEASED_PRESENT_DISCARD,
            1, URGAL_EPOCH_RELEASED_PRESENT_DISCARD, 2, b, b);
    require(!strcmp(r.birth, "ambiguous"), "contradiction_must_not_prove_release_order");
}

static void test_ingress_witness(void)
{
    static const char first[] = "released_before_guard_present_discard_first";
    static const char other[] = "released_before_guard_present_discard_second";
    static const char joined[] = "released_first_ingress_active";
    const struct urgal_ddraw_owner_token live = {16, 7, URGAL_EPOCH_LIVE};
    const struct urgal_ddraw_owner_token reused = {16, 8, URGAL_EPOCH_LIVE};
    const struct urgal_ddraw_owner_token released = {16, 7, URGAL_EPOCH_RELEASED};
    const struct urgal_ddraw_owner_token no = {0};

    require(!strcmp(urgal_ddraw_ingress_join(first, 1, 7, 5, 16, live), joined), "live_ingress_exact_epoch");
    require(!strcmp(urgal_ddraw_ingress_join(first, 0, 7, 5, 16, live), first), "missing_ingress");
    require(!strcmp(urgal_ddraw_ingress_join(first, 2, 7, 5, 16, live), first), "duplicate_or_partial_ingress");
    require(!strcmp(urgal_ddraw_ingress_join(first, 1, 0, 5, 16, live), first), "untracked_ingress");
    require(!strcmp(urgal_ddraw_ingress_join(first, 1, 7, 0, 16, live), first), "untracked_birth");
    require(!strcmp(urgal_ddraw_ingress_join(first, 1, 7, 7, 16, live), first), "same_birth");
    require(!strcmp(urgal_ddraw_ingress_join(first, 1, 7, 5, 24, live), first), "different_active_view");
    require(!strcmp(urgal_ddraw_ingress_join(first, 1, 7, 5, 16, released), first), "released_ingress");
    require(!strcmp(urgal_ddraw_ingress_join(first, 1, 7, 5, 16, reused), first), "reused_ingress_address");
    require(!strcmp(urgal_ddraw_ingress_join(first, 1, 7, 5, 16, no), first), "unknown_owner");
    require(!strcmp(urgal_ddraw_ingress_join(other, 1, 7, 5, 16, live), other), "different_discard");
}

int main(void)
{
    const unsigned int pattern[] = {0x07ff, 0xffe0, 0xf81f, 0x001f};
    const unsigned int pitch = 640 * 2 + 16;
    const size_t total = pitch * 480;
    unsigned char *data = malloc(total);
    require(data != NULL, "allocation");

    /* Actual per-row pixels are black; nonzero pitch padding is not. */
    memset(data, 0xa5, total);
    for (unsigned int y = 0; y < 480; ++y)
        memset(data + pitch * y, 0, 640 * 2);
    require(urgal_ddraw_classify565(data, total, pitch) == URGAL_DDRAW_PRIOR_BLACK, "black_padding");
    data[479 * pitch + 639 * 2] = 1;
    require(urgal_ddraw_classify565(data, total, pitch) == URGAL_DDRAW_OTHER, "last_pixel_not_black");

    for (unsigned int y = 0; y < 480; ++y)
        for (unsigned int x = 0; x < 640; ++x) {
            unsigned int pixel = pattern[(y >= 240) * 2 + (x >= 320)];
            data[y * pitch + x * 2] = pixel;
            data[y * pitch + x * 2 + 1] = pixel >> 8;
        }
    require(urgal_ddraw_classify565(data, total, pitch) == URGAL_DDRAW_COLOR_NEXT, "next_color");
    require(urgal_ddraw_classify565(data, total - 1, pitch) == URGAL_DDRAW_UNVERIFIED, "short_span");
    require(urgal_ddraw_classify565(data, total, 1279) == URGAL_DDRAW_UNVERIFIED, "short_pitch");
    require(urgal_ddraw_classify565(data, total, 4097) == URGAL_DDRAW_UNVERIFIED, "large_pitch");
    require(urgal_ddraw_classify565(NULL, total, pitch) == URGAL_DDRAW_UNVERIFIED, "null");
    require(urgal_ddraw_classify565(data, total, 1280) == URGAL_DDRAW_OTHER, "cannot_guess_pitch");
    data[479 * pitch + 639 * 2] ^= 1;
    require(urgal_ddraw_classify565(data, total, pitch) == URGAL_DDRAW_OTHER, "last_pixel_not_color");

    free(data);
    test_pointer_provenance();
    test_lifetime_provenance();
    test_release_before_guard();
    test_ingress_witness();
    puts("SYNTH_DDRAW_SOURCE565_TEST=PASS");
    return 0;
}
