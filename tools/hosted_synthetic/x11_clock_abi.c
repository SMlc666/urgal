/* Generated-only stack smoke test: use the distro's actual Xlib headers. */
#define _POSIX_C_SOURCE 200809L
#include <X11/Xlib.h>
#include <X11/extensions/sync.h>
#include <stddef.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

static int abi(void)
{
    printf("%zu %zu %zu %zu %zu %zu %zu %zu %zu\n",
           sizeof(XSyncValue), _Alignof(XSyncValue),
           offsetof(XSyncValue, hi), offsetof(XSyncValue, lo),
           sizeof(XSyncSystemCounter), _Alignof(XSyncSystemCounter),
           offsetof(XSyncSystemCounter, name), offsetof(XSyncSystemCounter, counter),
           offsetof(XSyncSystemCounter, resolution));
    return 0;
}

static int smoke(void)
{
    Display *display = XOpenDisplay(NULL);
    if (!display) return 2;
    int result = 3, major, minor, n = 0;
    XSyncSystemCounter *counters = NULL;
    if (!XSyncInitialize(display, &major, &minor) || major < 3) goto done;
    counters = XSyncListSystemCounters(display, &n);
    if (!counters || n <= 0 || n > 32) goto done;
    XSyncCounter counter = None;
    for (int i = 0; i < n; i++)
    {
        if (!counters[i].name || strcmp(counters[i].name, "SERVERTIME")) continue;
        if (counter || counters[i].resolution.hi || counters[i].resolution.lo < 1 ||
                counters[i].resolution.lo > 4) goto done;
        counter = counters[i].counter;
    }
    if (!counter) goto done;
    const struct timespec pause = {.tv_nsec = 16000000L};
    XSyncValue first, second;
    if (!XSyncQueryCounter(display, counter, &first) ||
            nanosleep(&pause, NULL) || !XSyncQueryCounter(display, counter, &second))
        goto done;
    if (second.hi < first.hi || (second.hi == first.hi && second.lo <= first.lo)) goto done;
    puts("SYNTH_XSYNC_NATIVE_COUNTER=VERIFIED");
    result = 0;
done:
    if (counters) XSyncFreeSystemCounterList(counters);
    XCloseDisplay(display);
    return result;
}

int main(int argc, char **argv)
{
    if (argc == 2 && !strcmp(argv[1], "--layout")) return abi();
    if (argc == 2 && !strcmp(argv[1], "--smoke")) return smoke();
    return 1;
}
