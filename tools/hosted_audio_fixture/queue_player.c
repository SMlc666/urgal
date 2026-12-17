/* Private generated producer: load the whole bounded fixture while corked. */
#define main ordinary_monitor_main
#include "monitor.c"
#undef main

#define SINK_NAME "sr_audio_fixture"
#define WAVE_SIZE (10u * 44100u * 4u)
#define BUFFER_SIZE (WAVE_SIZE + 44100u * 4u / 2u)

struct player {
    pa_stream *stream;
    int checked, started, failed;
};

static void lost(pa_stream *s, void *userdata) {
    (void)s;
    ((struct player *)userdata)->failed = 1;
}

static void unmuted(pa_stream *s, int success, void *userdata) {
    struct player *p = userdata;
    if (!success || pa_stream_is_corked(s) != 0) p->failed = 1;
    else p->started = 1;
}

static void preloaded(pa_stream *s, int success, void *userdata) {
    struct player *p = userdata;
    const pa_timing_info *info = success ? pa_stream_get_timing_info(s) : NULL;
    if (!info || info->read_index_corrupt || info->write_index_corrupt ||
        info->read_index != 0 || info->write_index != WAVE_SIZE || pa_stream_is_corked(s) != 1) {
        p->failed = 1;
        return;
    }
    pa_operation *op = pa_stream_cork(s, 0, unmuted, p);
    if (op) pa_operation_unref(op);
    else p->failed = 1;
}

int main(int argc, char **argv) {
    const char *server = getenv("PULSE_SERVER");
    const char *run = getenv("PULSE_RUNTIME_PATH");
    if (argc != 2 || !server || !run || run[0] != '/' || strncmp(server, "unix:", 5) ||
        strncmp(server + 5, run, strlen(run)) || strcmp(server + 5 + strlen(run), "/native"))
        return BAD_CONFIG;
    struct sigaction action = {.sa_handler = request_stop};
    sigemptyset(&action.sa_mask);
    if (sigaction(SIGTERM, &action, NULL) || sigaction(SIGINT, &action, NULL))
        return BAD_CONFIG;
    FILE *input = fopen(argv[1], "rb");
    if (!input) return BAD_CONFIG;
    unsigned char *wave = malloc(WAVE_SIZE);
    int ok = wave && fread(wave, 1, WAVE_SIZE, input) == WAVE_SIZE &&
             fgetc(input) == EOF && !ferror(input);
    if (fclose(input) || !ok) {
        free(wave);
        return BAD_CONFIG;
    }
    pa_mainloop *loop = pa_mainloop_new();
    if (!loop) {
        free(wave);
        return BAD_CONFIG;
    }
    pa_context *ctx = pa_context_new(pa_mainloop_get_api(loop), "Urgal generated prebuffer");
    struct player p = {0};
    const pa_sample_spec wanted = {PA_SAMPLE_S16LE, 44100, 2};
    if (!ctx || pa_context_connect(ctx, server, PA_CONTEXT_NOAUTOSPAWN, NULL) < 0)
        p.failed = 1;
    struct timespec begin, now;
    if (clock_gettime(CLOCK_MONOTONIC, &begin)) p.failed = 1;
    while (!p.failed && !stop) {
        if (pa_mainloop_iterate(loop, 0, NULL) < 0 ||
            !PA_CONTEXT_IS_GOOD(pa_context_get_state(ctx)) ||
            clock_gettime(CLOCK_MONOTONIC, &now) || now.tv_sec - begin.tv_sec > 12) {
            p.failed = 1;
            break;
        }
        if (!p.stream && pa_context_get_state(ctx) == PA_CONTEXT_READY) {
            p.stream = pa_stream_new(ctx, "Urgal generated pilot PCM", &wanted, NULL);
            if (!p.stream) { p.failed = 1; break; }
            pa_stream_set_moved_callback(p.stream, lost, &p);
            pa_stream_set_suspended_callback(p.stream, lost, &p);
            pa_stream_set_underflow_callback(p.stream, lost, &p);
            pa_stream_set_overflow_callback(p.stream, lost, &p);
            const pa_buffer_attr attr = {
                .maxlength = BUFFER_SIZE, .tlength = BUFFER_SIZE,
                .prebuf = WAVE_SIZE, .minreq = 44100u * 4u / 50u,
                .fragsize = (uint32_t)-1,
            };
            pa_cvolume volume;
            pa_cvolume_set(&volume, wanted.channels, PA_VOLUME_NORM);
            if (pa_stream_connect_playback(p.stream, SINK_NAME, &attr,
                    PA_STREAM_START_CORKED | PA_STREAM_DONT_MOVE, &volume, NULL) < 0)
                p.failed = 1;
        }
        if (p.stream && !PA_STREAM_IS_GOOD(pa_stream_get_state(p.stream))) p.failed = 1;
        if (!p.failed && p.stream && pa_stream_get_state(p.stream) == PA_STREAM_READY) {
            const char *sink = pa_stream_get_device_name(p.stream);
            const pa_sample_spec *actual = pa_stream_get_sample_spec(p.stream);
            const pa_buffer_attr *attr = pa_stream_get_buffer_attr(p.stream);
            if (!sink || strcmp(sink, SINK_NAME) || !actual || !pa_sample_spec_equal(actual, &wanted) ||
                pa_stream_get_index(p.stream) == PA_INVALID_INDEX ||
                pa_stream_get_device_index(p.stream) == PA_INVALID_INDEX ||
                pa_stream_is_suspended(p.stream) != 0 ||
                pa_stream_get_underflow_index(p.stream) != -1 ||
                !attr || attr->maxlength < WAVE_SIZE || attr->tlength < WAVE_SIZE ||
                attr->prebuf != WAVE_SIZE) {
                p.failed = 1;
            } else if (!p.checked) {
                size_t writable = pa_stream_writable_size(p.stream);
                if (pa_stream_is_corked(p.stream) != 1 || writable < WAVE_SIZE || writable == (size_t)-1 ||
                    pa_stream_write(p.stream, wave, WAVE_SIZE, NULL, 0, PA_SEEK_RELATIVE) < 0) {
                    p.failed = 1;
                    break;
                }
                p.checked = 1;
                pa_operation *op = pa_stream_update_timing_info(p.stream, preloaded, &p);
                if (op) pa_operation_unref(op);
                else p.failed = 1;
            } else if (p.started && pa_stream_is_corked(p.stream) != 0) {
                p.failed = 1;
            }
        }
        const struct timespec delay = {.tv_sec = 0, .tv_nsec = 2000000};
        nanosleep(&delay, NULL);
    }
    if (p.stream) {
        pa_stream_disconnect(p.stream);
        pa_stream_unref(p.stream);
    }
    if (ctx) {
        pa_context_disconnect(ctx);
        pa_context_unref(ctx);
    }
    pa_mainloop_free(loop);
    free(wave);
    return p.started && !p.failed ? 0 : BAD_CONFIG;
}
