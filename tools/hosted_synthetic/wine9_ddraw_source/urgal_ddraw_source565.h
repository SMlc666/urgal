/* Generated fixture RGB565 only. No bytes, addresses, hashes or samples leave this helper. */
#ifndef URGAL_DDRAW_SOURCE565_H
#define URGAL_DDRAW_SOURCE565_H

#include <stddef.h>
#include <stdint.h>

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
