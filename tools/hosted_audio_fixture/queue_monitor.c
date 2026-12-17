/* Generated Pulse record-queue witness, separate from the game recorder. */
#define main ordinary_monitor_main
#include "monitor.c"
#undef main
#include <inttypes.h>

#define SOURCE_NAME "sr_audio_fixture.monitor"
#define QUERY_NS UINT64_C(30000000)
#define PERIOD_NS UINT64_C(40000000)
#define ROW_LIMIT 256u

struct queue_monitor {
    struct monitor m;
    unsigned char *pcm;
    uint32_t index, device;
    uint64_t sent, next;
    size_t before;
    unsigned int rows;
    int pending;
};

static uint64_t mono(void) {
    struct timespec t;
    if (clock_gettime(CLOCK_MONOTONIC, &t) != 0) return 0;
    return (uint64_t)t.tv_sec * UINT64_C(1000000000) + (uint64_t)t.tv_nsec;
}

static int bound(pa_stream *s, const struct queue_monitor *q) {
    const char *source = pa_stream_get_device_name(s);
    const pa_sample_spec *spec = pa_stream_get_sample_spec(s);
    return q->m.ready && source && !strcmp(source, SOURCE_NAME) && spec &&
           pa_sample_spec_equal(spec, &q->m.wanted) && q->index != PA_INVALID_INDEX &&
           q->device != PA_INVALID_INDEX && pa_stream_get_index(s) == q->index &&
           pa_stream_get_device_index(s) == q->device && pa_stream_is_corked(s) == 0 &&
           pa_stream_is_suspended(s) == 0;
}

static void retain(pa_stream *s, size_t requested, void *userdata) {
    (void)requested;
    struct queue_monitor *q = userdata;
    if (!q->m.ready || q->m.failure) return;
    for (int i = 0; i < 64; ++i) {
        const void *data = NULL;
        size_t n = 0;
        if (pa_stream_peek(s, &data, &n) < 0) {
            reject(&q->m, BAD_PEEK);
            return;
        }
        if (n == 0) return;
        enum result rc = inspect(&q->m, data, n);
        if (rc == OK) {
            memcpy(q->pcm + q->m.bytes, data, n);
            q->m.bytes += n;
        }
        reject(&q->m, rc);
        if (pa_stream_drop(s) < 0) reject(&q->m, BAD_DROP);
        if (q->m.failure || stop) return;
    }
}

static void timing(pa_stream *s, int success, void *userdata) {
    struct queue_monitor *q = userdata;
    uint64_t end = mono();
    const pa_timing_info *info = success ? pa_stream_get_timing_info(s) : NULL;
    if (q->m.failure) return;
    if (!q->pending || !bound(s, q) || !info || !end || end <= q->sent ||
        end - q->sent > QUERY_NS || info->read_index_corrupt || info->write_index_corrupt ||
        info->read_index < 0 || info->write_index < info->read_index ||
        (uint64_t)info->read_index < q->before || (uint64_t)info->write_index > PCM_LIMIT ||
        info->read_index % 4 || info->write_index % 4 || q->rows >= ROW_LIMIT) {
        reject(&q->m, BAD_CONFIG);
        return;
    }
    /* Only the local request/callback enclosure and recorder queue indexes.
       Pulse timestamp, source latency, and playback time are not an oracle. */
    if (fprintf(stderr, "Q %u %" PRIu32 " %" PRIu32 " %" PRIu64 " %" PRIu64
                " %zu %" PRId64 " %" PRId64 "\n",
                ++q->rows, q->index, q->device, q->sent, end, q->before,
                info->read_index, info->write_index) < 0 || fflush(stderr)) {
        reject(&q->m, OUTPUT_FAILED);
        return;
    }
    q->pending = 0;
    q->next = q->sent + PERIOD_NS;
}

int main(int argc, char **argv) {
    const char *server = getenv("PULSE_SERVER");
    const char *run = getenv("PULSE_RUNTIME_PATH");
    if (argc != 2 || strcmp(argv[1], SOURCE_NAME) || !server || !run || run[0] != '/' ||
        strncmp(server, "unix:", 5) || strncmp(server + 5, run, strlen(run)) ||
        strcmp(server + 5 + strlen(run), "/native"))
        return BAD_CONFIG;
    struct queue_monitor q = {
        .m = {.source = SOURCE_NAME, .wanted = {PA_SAMPLE_S16LE, 44100, 2}},
        .index = PA_INVALID_INDEX, .device = PA_INVALID_INDEX
    };
    struct sigaction action = {.sa_handler = request_stop};
    sigemptyset(&action.sa_mask);
    if (sigaction(SIGTERM, &action, NULL) || sigaction(SIGINT, &action, NULL))
        return BAD_CONFIG;
    uint64_t begin = mono();
    if (!begin) return BAD_CONFIG;
    pa_mainloop *loop = pa_mainloop_new();
    if (!loop) return BAD_CONFIG;
    pa_context *ctx = pa_context_new(pa_mainloop_get_api(loop), "Urgal generated queue probe");
    pa_stream *s = NULL;
    q.pcm = malloc(PCM_LIMIT);
    if (!q.pcm || !ctx || pa_context_connect(ctx, server, PA_CONTEXT_NOAUTOSPAWN, NULL) < 0)
        reject(&q.m, CONTEXT_LOST);
    while (!q.m.failure) {
        if (pa_mainloop_iterate(loop, 0, NULL) < 0 ||
            !PA_CONTEXT_IS_GOOD(pa_context_get_state(ctx))) {
            reject(&q.m, CONTEXT_LOST);
            break;
        }
        uint64_t now = mono();
        if (!now || now < begin || now - begin > UINT64_C(12000000000) ||
            (q.pending && (now < q.sent || now - q.sent > QUERY_NS))) {
            reject(&q.m, TIMED_OUT);
            break;
        }
        if (stop && !q.pending) break;
        if (pa_context_get_state(ctx) == PA_CONTEXT_READY && !s) {
            s = pa_stream_new(ctx, "Urgal generated queue PCM", &q.m.wanted, NULL);
            if (!s) {
                reject(&q.m, STREAM_LOST);
                break;
            }
            pa_stream_set_state_callback(s, stream_state, &q.m);
            pa_stream_set_moved_callback(s, stream_moved, &q.m);
            pa_stream_set_suspended_callback(s, stream_suspended, &q.m);
            pa_stream_set_overflow_callback(s, stream_overflow, &q.m);
            pa_stream_set_read_callback(s, retain, &q);
            pa_buffer_attr attr = {
                .maxlength = (uint32_t)-1, .tlength = (uint32_t)-1,
                .prebuf = (uint32_t)-1, .minreq = (uint32_t)-1,
                .fragsize = RECORD_FRAGMENT
            };
            if (pa_stream_connect_record(s, SOURCE_NAME, &attr,
                                         PA_STREAM_DONT_MOVE | PA_STREAM_ADJUST_LATENCY) < 0)
                reject(&q.m, STREAM_LOST);
        }
        if (q.m.ready && q.m.bytes && !stop && !q.pending && now >= q.next) {
            if (q.index == PA_INVALID_INDEX) {
                q.index = pa_stream_get_index(s);
                q.device = pa_stream_get_device_index(s);
            }
            if (!bound(s, &q)) {
                reject(&q.m, WRONG_STREAM);
                break;
            }
            q.before = q.m.bytes;
            q.sent = mono();
            if (!q.sent) {
                reject(&q.m, BAD_CONFIG);
                break;
            }
            q.pending = 1;
            pa_operation *op = pa_stream_update_timing_info(s, timing, &q);
            if (!op) reject(&q.m, BAD_CONFIG);
            else pa_operation_unref(op);
        }
        const struct timespec delay = {.tv_sec = 0, .tv_nsec = 2000000};
        nanosleep(&delay, NULL);
    }
    /* No PCM output before both marker/action observations and clean stop. */
    if (!q.m.failure && (!q.m.ready || !q.m.bytes || q.rows < 4 || q.pending || !bound(s, &q)))
        reject(&q.m, NO_DATA);
    if (!q.m.failure && (fwrite(q.pcm, 1, q.m.bytes, stdout) != q.m.bytes || fflush(stdout)))
        reject(&q.m, OUTPUT_FAILED);
    if (s) {
        pa_stream_set_state_callback(s, NULL, NULL);
        pa_stream_disconnect(s);
        pa_stream_unref(s);
    }
    if (ctx) {
        pa_context_disconnect(ctx);
        pa_context_unref(ctx);
    }
    pa_mainloop_free(loop);
    free(q.pcm);
    return q.m.failure;
}
