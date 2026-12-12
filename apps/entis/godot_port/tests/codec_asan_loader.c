// SPDX-License-Identifier: GPL-3.0-or-later
// Test process only: official Linux Godot 4.7 passes RTLD_DEEPBIND when
// loading GDExtensions. ASan requires normal symbol lookup for the one
// instrumented codec under test. Send all loads to ASan's own interceptor,
// clearing DEEPBIND only for that exact artifact.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

void *dlopen(const char *filename, int mode) {
    void *symbol = dlsym(RTLD_NEXT, "dlopen");
    if (!symbol) {
        fputs("Cannot resolve process loader in codec sanitizer smoke.\n", stderr);
        abort();
    }
    typedef void *(*Dlopen)(const char *, int);
    Dlopen real_dlopen = (Dlopen)symbol;
    const char *codec = getenv("YZK_TEST_ASAN_CODEC_PATH");
    const int instrumented_codec = filename && codec && strcmp(filename, codec) == 0;
    if (instrumented_codec) {
        Dl_info info;
        if (!dladdr(symbol, &info) || !info.dli_fname ||
            strstr(info.dli_fname, "/libasan.so") == NULL) {
            fputs("Codec sanitizer loader must forward through GCC ASan.\n", stderr);
            abort();
        }
        mode &= ~RTLD_DEEPBIND;
    }
    void *handle = real_dlopen(filename, mode);
    if (handle && instrumented_codec)
        fputs("YZK_CODEC_ASAN_LOAD\n", stderr);
    return handle;
}
