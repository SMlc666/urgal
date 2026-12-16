/* Bounded PulseAudio monitor. No clock or game verdict is produced here. */
#define _POSIX_C_SOURCE 200809L
#include <pulse/context.h>
#include <pulse/mainloop.h>
#include <pulse/stream.h>
#include <signal.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#define PCM_LIMIT (44100u * 4u * 28u)
#define TIMEOUT_SEC 24
#define RECORD_FRAGMENT (44100u * 4u / 40u)

enum result {
    OK, BAD_CONFIG, WRONG_STREAM, CONTEXT_LOST, STREAM_LOST, MOVED,
    SUSPENDED, OVERFLOW, BAD_PEEK, HOLE, BAD_FRAME, LIMIT,
    BAD_DROP, OUTPUT_FAILED, TIMED_OUT, NO_DATA
};

struct monitor {
    const char *source;
    pa_sample_spec wanted;
    size_t bytes;
    int ready;
    enum result failure;
};

static volatile sig_atomic_t stop;
static void request_stop(int sig) {
    (void)sig;
    stop = 1;
}

static void reject(struct monitor *m, enum result why) {
    if (m->failure == OK) m->failure = why;
}

/* Test seam at the peek boundary: a non-null all-zero frame is data,
   a positive length plus NULL is a hole, never synthesized silence. */
static enum result inspect(const struct monitor *m, const void *p, size_t n) {
    if (!n) return OK;
    if (!p) return HOLE;
    if (n % 4) return BAD_FRAME;
    if (n > PCM_LIMIT || m->bytes > PCM_LIMIT - n) return LIMIT;
    return OK;
}

static void stream_state(pa_stream *s, void *userdata) {
    struct monitor *m = userdata;
    pa_stream_state_t state = pa_stream_get_state(s);
    if (state == PA_STREAM_FAILED || state == PA_STREAM_TERMINATED)
        reject(m, STREAM_LOST);
    if (state != PA_STREAM_READY) return;
    const char *name = pa_stream_get_device_name(s);
    const pa_sample_spec *spec = pa_stream_get_sample_spec(s);
    if (!name || strcmp(name, m->source) || !spec ||
        !pa_sample_spec_equal(spec, &m->wanted) ||
        pa_stream_get_device_index(s) == PA_INVALID_INDEX ||
        pa_stream_get_index(s) == PA_INVALID_INDEX ||
        pa_stream_is_corked(s) != 0 || pa_stream_is_suspended(s) != 0)
        reject(m, WRONG_STREAM);
    else
        m->ready = 1;
}

static void stream_moved(pa_stream *s, void *userdata) {
    (void)s;
    reject(userdata, MOVED);
}

static void stream_suspended(pa_stream *s, void *userdata) {
    if (pa_stream_is_suspended(s) != 0) reject(userdata, SUSPENDED);
}

static void stream_overflow(pa_stream *s, void *userdata) {
    (void)s;
    reject(userdata, OVERFLOW);
}

static void stream_read(pa_stream *s, size_t requested, void *userdata) {
    (void)requested;
    struct monitor *m = userdata;
    if (!m->ready || m->failure) return;
    /* Limit each event dispatch so a packet flood cannot starve the outer
       cancel/deadline checks. libpulse schedules further available data. */
    for (int i = 0; i < 64; ++i) {
        const void *data = NULL;
        size_t n = 0;
        if (pa_stream_peek(s, &data, &n) < 0) {
            reject(m, BAD_PEEK);
            break;
        }
        if (!n) break; /* Empty is neither a frame nor a hole. No drop. */
        enum result err = inspect(m, data, n);
        if (err == OK) {
            if (fwrite(data, 1, n, stdout) != n) err = OUTPUT_FAILED;
            else m->bytes += n;
        }
        reject(m, err);
        if (pa_stream_drop(s) < 0) reject(m, BAD_DROP);
        if (m->failure || stop) break;
    }
}

static int self_test(void) {
    const unsigned char zero[4] = {0,0,0,0};
    struct monitor m = { .bytes = PCM_LIMIT - 4 };
    if (inspect(&m, NULL, 0) != OK || inspect(&m, NULL, 4) != HOLE ||
        inspect(&m, zero, 4) != OK || inspect(&m, zero, 3) != BAD_FRAME ||
        inspect(&m, zero, 8) != LIMIT) return 1;
    reject(&m, HOLE);
    reject(&m, OVERFLOW);
    if (m.failure != HOLE) return 1;
    puts("PULSE_MONITOR_SELF_TEST=PASS");
    return 0;
}

static int record(const char *server, const char *source) {
    struct monitor m = {.source = source, .wanted = {PA_SAMPLE_S16LE,44100,2}};
    struct sigaction action = { .sa_handler = request_stop };
    sigemptyset(&action.sa_mask);
    if (sigaction(SIGTERM, &action, NULL) || sigaction(SIGINT, &action, NULL))
        return BAD_CONFIG;
    struct timespec begin, now, delay = {.tv_sec = 0, .tv_nsec = 2000000};
    if (clock_gettime(CLOCK_MONOTONIC, &begin) != 0) return BAD_CONFIG;
    pa_mainloop *loop = pa_mainloop_new();
    if (!loop) return BAD_CONFIG;
    pa_context *ctx = pa_context_new(pa_mainloop_get_api(loop), "Urgal bounded audio monitor");
    pa_stream *stream = NULL;
    if (!ctx || pa_context_connect(ctx, server, PA_CONTEXT_NOAUTOSPAWN, NULL) < 0)
        reject(&m, CONTEXT_LOST);

    while (!m.failure) {
        if (pa_mainloop_iterate(loop, 0, NULL) < 0) {
            reject(&m, CONTEXT_LOST);
            break;
        }
        pa_context_state_t state = pa_context_get_state(ctx);
        if (!PA_CONTEXT_IS_GOOD(state)) {
            reject(&m, CONTEXT_LOST);
            break;
        }
        if (stop) break;
        if (state == PA_CONTEXT_READY && !stream) {
            stream = pa_stream_new(ctx, "Urgal bounded PCM", &m.wanted, NULL);
            if (!stream) {
                reject(&m, STREAM_LOST);
                break;
            }
            pa_stream_set_state_callback(stream, stream_state, &m);
            pa_stream_set_moved_callback(stream, stream_moved, &m);
            pa_stream_set_suspended_callback(stream, stream_suspended, &m);
            pa_stream_set_overflow_callback(stream, stream_overflow, &m);
            pa_stream_set_read_callback(stream, stream_read, &m);
            /* Default server-selected batching is unsuitable for a short
               evidence window. Ask for 25 ms end-to-end recording latency. */
            pa_buffer_attr attr = {
                .maxlength = (uint32_t)-1, .tlength = (uint32_t)-1,
                .prebuf = (uint32_t)-1, .minreq = (uint32_t)-1,
                .fragsize = RECORD_FRAGMENT
            };
            if (pa_stream_connect_record(stream, source, &attr,
                                         PA_STREAM_DONT_MOVE | PA_STREAM_ADJUST_LATENCY) < 0)
                reject(&m, STREAM_LOST);
        }
        if (clock_gettime(CLOCK_MONOTONIC, &now) != 0 ||
            now.tv_sec - begin.tv_sec >= TIMEOUT_SEC)
            reject(&m, TIMED_OUT);
        nanosleep(&delay, NULL);
    }

    if (!m.ready || !m.bytes) reject(&m, NO_DATA);
    if (fflush(stdout)) reject(&m, OUTPUT_FAILED);
    if (stream) {
        pa_stream_set_state_callback(stream, NULL, NULL);
        pa_stream_disconnect(stream);
        pa_stream_unref(stream);
    }
    if (ctx) {
        pa_context_disconnect(ctx);
        pa_context_unref(ctx);
    }
    pa_mainloop_free(loop);
    return m.failure;
}

int main(int argc, char **argv) {
    if (argc == 2 && !strcmp(argv[1], "--self-test")) return self_test();
    const char *server = getenv("PULSE_SERVER");
    if (argc != 2 || !server || strncmp(server, "unix:/", 6) ||
        (strcmp(argv[1], "sr_audio_fixture.monitor") && strcmp(argv[1], "sr_probe.monitor")))
        return BAD_CONFIG;
    if (setvbuf(stdout, NULL, _IONBF, 0)) return BAD_CONFIG;
    const char *const reason[] = {
        "ok", "bad_config", "wrong_stream", "context_lost", "stream_lost", "moved",
        "suspended", "overflow", "bad_peek", "hole", "bad_frame", "limit",
        "bad_drop", "output_failed", "timed_out", "no_data"
    };
    int rc = record(server, argv[1]);
    if (rc) fprintf(stderr, "PULSE_MONITOR=NOT_RUN reason=%s\n", reason[rc]);
    return rc;
}
