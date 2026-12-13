// A normal PE import. This application, not the game, loads sr_probe.dll.
#include "sr_probe.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>

static int number(const char *s, DWORD lo, DWORD hi, DWORD *dst) {
    char *end;
    if (!s || *s < '0' || *s > '9') return 0;
    errno = 0;
    unsigned long n = strtoul(s, &end, 10);
    if (errno || *end || n < lo || n > hi) return 0;
    *dst = n;
    return 1;
}

int main(int argc, char **argv) {
    DWORD seconds, period, pid = 0;
    if (argc == 2 && !strcmp(argv[1], "--self-test"))
        return sr_observe(0, 0, 0, 1);
    if ((argc == 4 || argc == 5) && !strcmp(argv[1], "--observe")
        && number(argv[2], 1, 300, &seconds) && number(argv[3], 16, 2000, &period)
        && (argc == 4 || number(argv[4], 1, 0xffffffffUL, &pid)))
        return sr_observe(seconds * 1000, period, pid, 0);
    fputs("usage: sr_observer.exe --self-test | --observe SECONDS(1..300) PERIOD_MS(16..2000) [SR_WINDOWS_PID]\n", stderr);
    return 64;
}
