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
    puts("SYNTH_DDRAW_SOURCE565_TEST=PASS");
    return 0;
}
