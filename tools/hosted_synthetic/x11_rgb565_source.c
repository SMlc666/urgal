/* Asset-free harness. Run the display arm only in its disposable Xvfb. */
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { W = 640, H = 480, PITCH = W * 2 + 16 };
enum source_kind { INVALID, BLACK, COLOR };

struct source {
    pthread_mutex_t lock;
    XImage *image;
    unsigned generation, pattern;
};

struct submission {
    unsigned writes, generation, sx, sy, dx, dy, width, height;
    enum source_kind kind;
    Display *writer;
    Drawable target;
    unsigned long first, exclusive_end;
    int completed;
};

struct control {
    Display *writer, *peer, *reader;
    Window root, target;
    Pixmap other;
    GC gc, peer_gc;
    struct source src;
};

static unsigned protocol_error;

static int x_error(Display *display, XErrorEvent *event)
{
    (void)display;
    (void)event;
    protocol_error = 1;
    return 0;
}

static void require(int condition, const char *label)
{
    if (!condition) {
        fprintf(stderr, "RGB565_SOURCE_WITNESS=FAIL %s\n", label);
        exit(EXIT_FAILURE);
    }
}

static uint16_t pattern_pixel(unsigned pattern, unsigned x, unsigned y)
{
    static const uint16_t colors[][4] = {
        {0, 0, 0, 0}, {0xf800, 0x07e0, 0x001f, 0xffff}, {0x07ff, 0xffe0, 0xf81f, 0x4208},
    };
    return colors[pattern][2 * (y >= H / 2) + (x >= W / 2)];
}

static void paint_bytes(XImage *image, unsigned pattern)
{
    /* Poison padding; it is not a pixel and must not make black nonblack. */
    memset(image->data, 0xa5, PITCH * H);
    for (unsigned y = 0; y < H; y++) {
        unsigned char *row = (unsigned char *)image->data + PITCH * y;
        for (unsigned x = 0; x < W; x++) {
            uint16_t pixel = pattern_pixel(pattern, x, y);
            unsigned first = (image->byte_order == MSBFirst) ? 8 : 0;
            row[2 * x] = pixel >> first;
            row[2 * x + 1] = pixel >> (8 - first);
        }
    }
}

/* Locked CPU call-boundary witness. No copy, digest or export of image bytes. */
static enum source_kind classify(const XImage *image, unsigned pattern)
{
    if (!image || !image->data || pattern > 2 || image->format != ZPixmap ||
        image->xoffset || image->width != W || image->height != H || image->depth != 16 ||
        image->bits_per_pixel != 16 || image->bytes_per_line != PITCH ||
        image->red_mask != 0xf800 || image->green_mask != 0x07e0 || image->blue_mask != 0x001f ||
        (image->byte_order != LSBFirst && image->byte_order != MSBFirst))
        return INVALID;
    unsigned nonblack = 0;
    for (unsigned y = 0; y < H; y++) {
        const unsigned char *row = (const unsigned char *)image->data + image->bytes_per_line * y;
        for (unsigned x = 0; x < W; x++) {
            uint16_t pixel = (image->byte_order == LSBFirst)
                ? row[2 * x] | row[2 * x + 1] << 8 : row[2 * x] << 8 | row[2 * x + 1];
            if (pixel != pattern_pixel(pattern, x, y))
                return INVALID;
            nonblack |= pixel;
        }
    }
    return nonblack ? COLOR : BLACK;
}

static void produce(struct source *src, unsigned pattern)
{
    require(!pthread_mutex_lock(&src->lock), "source_lock");
    src->generation++;
    src->pattern = pattern;
    paint_bytes(src->image, pattern);
    require(!pthread_mutex_unlock(&src->lock), "source_unlock");
}

static void issue(struct source *src, struct submission *s, Display *writer, Drawable target, GC gc,
                  unsigned x, unsigned y, unsigned width, unsigned height)
{
    require(!pthread_mutex_lock(&src->lock), "source_lock");
    s->kind = classify(src->image, src->pattern);
    require(s->kind != INVALID, "source_pixels_or_layout");
    require(width && height && x + width <= W && y + height <= H, "test_rectangle");
    s->writes++;
    s->generation = src->generation;
    s->writer = writer;
    s->target = target;
    s->sx = s->dx = x;
    s->sy = s->dy = y;
    s->width = width;
    s->height = height;
    s->completed = 0;
    s->first = NextRequest(writer);
    XPutImage(writer, target, gc, src->image, x, y, x, y, width, height);
    s->exclusive_end = NextRequest(writer);
    require(s->exclusive_end > s->first, "no_xputimage_requests");
    require(!pthread_mutex_unlock(&src->lock), "source_unlock");
}

static void roundtrip(struct submission *s, Display *connection)
{
    XSync(connection, False);
    s->completed = !protocol_error && s->writes == 1 && s->writer == connection &&
        s->exclusive_end > s->first && LastKnownRequestProcessed(connection) >= s->exclusive_end - 1;
}

static int receipt(const struct submission *s, unsigned generation, Display *writer, Drawable target)
{
    return s->writes == 1 && s->completed && (s->kind == BLACK || s->kind == COLOR) &&
        s->first && s->exclusive_end > s->first &&
        s->generation == generation && s->writer == writer && s->target == target &&
        !s->sx && !s->sy && !s->dx && !s->dy && s->width == W && s->height == H;
}

static int exact_rows(Display *reader, Drawable target, unsigned pattern, unsigned after, unsigned split)
{
    XImage *image = XGetImage(reader, target, 0, 0, W, H, 0xffff, ZPixmap);
    if (!image)
        return 0;
    int exact = image->width == W && image->height == H && image->depth == 16;
    for (unsigned y = 0; exact && y < H; y++)
        for (unsigned x = 0; x < W; x++)
            if (XGetPixel(image, x, y) != pattern_pixel(y < split ? pattern : after, x, y)) {
                exact = 0;
                break;
            }
    XDestroyImage(image);
    return exact && !protocol_error;
}

static int exact_pixels(Display *reader, Drawable target, unsigned pattern)
{
    return exact_rows(reader,target,pattern,pattern,H);
}

static int visible(const struct control *c, unsigned pattern)
{
    return exact_pixels(c->reader, c->root, pattern) &&
        exact_pixels(c->reader, c->target, pattern) &&
        exact_pixels(c->reader, c->root, pattern);
}

static int joined(const struct control *c, const struct submission *s)
{
    /* This serialized fixture owns all drawing; there is no other producer. */
    return receipt(s, c->src.generation, c->writer, c->target) &&
        visible(c, c->src.pattern);
}

static void report(const struct control *c, const struct submission *s, int accepted, const char *label)
{
    int matched = joined(c,s);
    require(!protocol_error && matched == accepted, label);
    printf("RGB565_SOURCE_WITNESS=%s:%s\n", label, accepted ? "JOINED" : "FRAME_NOT_JOINED");
}

static void self_test(void)
{
    char *bytes = malloc(PITCH * H);
    require(bytes != NULL, "fixture_alloc");
    XImage i = {.format=ZPixmap, .data=bytes, .width=W, .height=H, .depth=16,
        .bits_per_pixel=16, .bytes_per_line=PITCH, .red_mask=0xf800, .green_mask=0x07e0, .blue_mask=0x001f};
    for (int order = LSBFirst; order <= MSBFirst; order++) {
        i.byte_order = order;
        paint_bytes(&i, 0);
        require(classify(&i, 0) == BLACK, "black_padding");
        i.data[(H-1)*PITCH + (W-1)*2] = 1;
        require(classify(&i, 0) == INVALID, "last_pixel_not_checked");
        paint_bytes(&i, 2);
        require(classify(&i, 2) == COLOR && classify(&i, 1) == INVALID, "color_layout");
        i.bytes_per_line--;
        require(classify(&i, 2) == INVALID, "wrong_pitch");
        i.bytes_per_line++;
        i.red_mask = 0x7c00;
        require(classify(&i, 2) == INVALID, "wrong_mask");
        i.red_mask = 0xf800;
        i.width--;
        require(classify(&i, 2) == INVALID, "wrong_source_extent");
        i.width++;
    }
    free(bytes);

    Display *writer = (Display *)(uintptr_t)1, *peer = (Display *)(uintptr_t)2;
    const struct submission good = {.writes=1, .generation=2, .width=W, .height=H,
        .kind=COLOR, .writer=writer, .target=123, .first=10, .exclusive_end=13, .completed=1};
    require(receipt(&good, 2, writer, 123), "positive_receipt");
    require(!receipt(&good, 3, writer, 123) && !receipt(&good, 2, peer, 123) &&
            !receipt(&good, 2, writer, 124), "different_epoch_or_target");
    struct submission bad = good;
    bad.completed = 0;
    require(!receipt(&bad, 2, writer, 123), "no_completion");
    bad = good;
    bad.writes++;
    require(!receipt(&bad, 2, writer, 123), "multiple_writes");
    bad = good;
    bad.height--;
    require(!receipt(&bad, 2, writer, 123), "partial_extent");
    bad = good;
    bad.exclusive_end = bad.first;
    require(!receipt(&bad, 2, writer, 123), "empty_request_interval");
    puts("RGB565_SOURCE_WITNESS=layout_and_receipt_controls:PASS");
}

static void exercise(void)
{
    struct control c = {.src.lock=PTHREAD_MUTEX_INITIALIZER};
    int event, error, opcode;
    const char *name = getenv("DISPLAY");
    require(name && name[0] == ':' && name[1] && strspn(name + 1, "0123456789") == strlen(name + 1)
            && getenv("XAUTHORITY"), "private_xvfb_required");
    XSetErrorHandler(x_error);
    c.writer = XOpenDisplay(NULL);
    c.peer = XOpenDisplay(NULL);
    c.reader = XOpenDisplay(NULL);
    require(c.writer && c.peer && c.reader && c.writer != c.peer && c.peer != c.reader &&
            c.writer != c.reader, "three_connections");
    int screen = DefaultScreen(c.writer);
    Visual *visual = DefaultVisual(c.writer, screen);
    c.root = RootWindow(c.writer, screen);
    require(c.root == DefaultRootWindow(c.peer) && c.root == DefaultRootWindow(c.reader) &&
            DisplayWidth(c.writer, screen) == W && DisplayHeight(c.writer, screen) == H &&
            DefaultDepth(c.writer, screen) == 16 && visual->class == TrueColor &&
            visual->red_mask == 0xf800 && visual->green_mask == 0x07e0 && visual->blue_mask == 0x001f &&
            !XQueryExtension(c.writer, "MIT-SHM", &opcode, &event, &error), "verified_rgb565_without_shm");
    c.target = XCreateSimpleWindow(c.writer, c.root, 0, 0, W, H, 0, 0, 0);
    c.other = XCreatePixmap(c.writer, c.root, W, H, 16);
    c.gc = XCreateGC(c.writer, c.target, 0, NULL);
    require(c.target && c.other && c.gc, "target_creation");
    XMapWindow(c.writer, c.target);
    XSync(c.writer, False);
    XWindowAttributes attributes;
    require(!protocol_error && XGetWindowAttributes(c.reader, c.target, &attributes) &&
            attributes.root == c.root && attributes.x == 0 && attributes.y == 0 &&
            attributes.width == W && attributes.height == H && attributes.map_state == IsViewable,
            "owned_mapped_target");
    c.peer_gc = XCreateGC(c.peer, c.target, 0, NULL);
    char *bytes = malloc(PITCH * H);
    require(c.peer_gc && bytes, "fixture_alloc");
    c.src.image = XCreateImage(c.writer, visual, 16, ZPixmap, 0, bytes, W, H, 32, PITCH);
    require(c.src.image && visible(&c, 0), "initial_target");

    struct submission s = {0};
    produce(&c.src, 1);
    issue(&c.src, &s, c.writer, c.target, c.gc, 0, 0, W, H);
    roundtrip(&s, c.writer);
    require(s.kind == COLOR, "color_class");
    report(&c, &s, 1, "color");

    s = (struct submission){0};
    produce(&c.src, 0);
    issue(&c.src, &s, c.writer, c.target, c.gc, 0, 0, W, H);
    roundtrip(&s, c.writer);
    require(s.kind == BLACK, "black_class");
    report(&c, &s, 1, "black");

    produce(&c.src, 2);
    require(!pthread_mutex_lock(&c.src.lock), "source_lock");
    require(classify(c.src.image,c.src.pattern) == COLOR, "withheld_current_source");
    require(!pthread_mutex_unlock(&c.src.lock), "source_unlock");
    s = (struct submission){0};
    roundtrip(&s, c.writer);
    require(visible(&c, 0), "withheld_target");
    report(&c, &s, 0, "withheld");

    issue(&c.src, &s, c.writer, c.other, c.gc, 0, 0, W, H);
    roundtrip(&s, c.writer);
    require(visible(&c, 0) && exact_pixels(c.reader, c.other, 2), "other_target");
    report(&c, &s, 0, "wrong_target");

    s = (struct submission){0};
    issue(&c.src, &s, c.writer, c.target, c.gc, 0, 0, W, H - 1);
    roundtrip(&s, c.writer);
    require(exact_rows(c.reader,c.root,2,0,H-1) &&
            exact_rows(c.reader,c.target,2,0,H-1) && !visible(&c,2), "partial_rows_exact");
    report(&c, &s, 0, "wrong_extent");

    s = (struct submission){0};
    issue(&c.src, &s, c.writer, c.target, c.gc, 0, 0, W, H);
    roundtrip(&s, c.writer);
    produce(&c.src, 2); /* Same colors, different live source generation. */
    require(visible(&c, 2), "stale_same_pixels");
    report(&c, &s, 0, "stale_generation");

    s = (struct submission){0};
    produce(&c.src, 1);
    issue(&c.src, &s, c.writer, c.target, c.gc, 0, 0, W, H / 2);
    XSync(c.writer, False);
    produce(&c.src, 1);
    issue(&c.src, &s, c.peer, c.target, c.peer_gc, 0, H / 2, W, H / 2);
    roundtrip(&s, c.peer);
    require(visible(&c, 1), "mixed_same_pixels");
    report(&c, &s, 0, "mixed_generation_and_writer");

    s = (struct submission){0};
    produce(&c.src, 2);
    issue(&c.src, &s, c.peer, c.target, c.peer_gc, 0, 0, W, H);
    roundtrip(&s, c.peer);
    require(visible(&c, 2), "wrong_writer_matching_pixels");
    report(&c, &s, 0, "wrong_writer");

    s = (struct submission){0};
    produce(&c.src, 0);
    issue(&c.src, &s, c.writer, c.target, c.gc, 0, 0, W, H);
    XFlush(c.writer);
    roundtrip(&s, c.peer);
    report(&c, &s, 0, "returned_without_writer_receipt");
    XSync(c.writer, False); /* Dispose after the negative has been recorded. */
    require(visible(&c,0) && !protocol_error, "late_disposal");

    s = (struct submission){0};
    produce(&c.src, 1);
    issue(&c.src, &s, c.writer, c.target, c.gc, 0, 0, W, H);
    roundtrip(&s, c.writer);
    require(joined(&c,&s), "uncovered_before_control");
    Window cover = XCreateSimpleWindow(c.peer, c.root, 0, 0, W, H, 0, 0, 0);
    require(cover != None, "cover_creation");
    XMapRaised(c.peer, cover);
    XSync(c.peer, False);
    require(receipt(&s,c.src.generation,c.writer,c.target) && exact_pixels(c.reader,c.root,0),
            "complete_request_but_covered");
    report(&c, &s, 0, "target_not_visible");
    XDestroyWindow(c.peer,cover);

    XDestroyImage(c.src.image);
    XFreeGC(c.peer, c.peer_gc);
    XFreeGC(c.writer, c.gc);
    XFreePixmap(c.writer, c.other);
    XDestroyWindow(c.writer,c.target);
    XCloseDisplay(c.reader);
    XCloseDisplay(c.peer);
    XCloseDisplay(c.writer);
    require(!protocol_error && !pthread_mutex_destroy(&c.src.lock), "fixture_cleanup");
}

int main(int argc, char **argv)
{
    require(argc == 2, "explicit_fixture_mode");
    if (!strcmp(argv[1], "--self-test"))
        self_test();
    else if (!strcmp(argv[1], "--generated-xvfb"))
        exercise();
    else
        require(0, "explicit_fixture_mode");
    return 0;
}
