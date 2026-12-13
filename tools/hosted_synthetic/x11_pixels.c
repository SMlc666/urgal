// Independent, authenticated X11 root-surface sample of an isolated test window.
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>

static unsigned channel(unsigned long pixel, unsigned long mask) {
    while (!(mask & 1)) { mask >>= 1; pixel >>= 1; }
    return (unsigned)(((pixel & mask) * 255 + mask/2) / mask);
}

int main(int argc, char **argv) {
    static const int loc[][2] = {{50,120}, {250,120}, {550,120}, {430,445}};
    if (argc != 2) return 2;
    char *end;
    errno = 0;
    unsigned long id = strtoul(argv[1], &end, 10);
    if (errno || !id || *end) return 2;
    Display *d = XOpenDisplay(NULL);
    if (!d) return 2;
    XWindowAttributes a;
    Window root = DefaultRootWindow(d), child;
    int x, y;
    if (!XGetWindowAttributes(d, id, &a) || a.map_state != IsViewable ||
        a.width != 640 || a.height != 480 ||
        !XTranslateCoordinates(d, id, root, 0, 0, &x, &y, &child) ||
        x != 0 || y != 0) {
        XCloseDisplay(d);
        return 3;
    }
    XImage *image = XGetImage(d, root, x, y, 640, 480, AllPlanes, ZPixmap);
    if (!image || !image->red_mask || !image->green_mask || !image->blue_mask) {
        if (image) XDestroyImage(image);
        XCloseDisplay(d);
        return 3;
    }
    for (unsigned i = 0; i < sizeof loc/sizeof *loc; i++) {
        unsigned long p = XGetPixel(image, loc[i][0], loc[i][1]);
        printf("%u %u %u\n", channel(p,image->red_mask), channel(p,image->green_mask),
               channel(p,image->blue_mask));
    }
    XDestroyImage(image);
    XCloseDisplay(d);
    return 0;
}
