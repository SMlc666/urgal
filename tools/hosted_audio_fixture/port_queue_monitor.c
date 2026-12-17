/* Explicit private build. The ordinary and delayed-output monitors stay untouched. */
#define main ordinary_monitor_main
#include "monitor.c"
#undef main

#include <fcntl.h>
#include <inttypes.h>
#include <limits.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>

#define SOURCE_NAME "sr_probe.monitor"
#define QUERY_NS UINT64_C(30000000)
#define PERIOD_NS UINT64_C(55000000)
#define SIDE_TIMEOUT_SEC 14
#define GAP_NS UINT64_C(150000000)
#define BACKLOG (44100u * 4u / 4u)
#define ROW_LIMIT 256u

struct sideband {
    struct monitor m;
    FILE *trace;
    const char *path;
    struct stat socket;
    uint32_t stream, source;
    int pending, frozen, final;
    size_t before;
    uint64_t sent, end, next;
    int64_t last_read, last_write;
    unsigned int seq;
};

static uint64_t mono(void) {
    struct timespec t;
    if (clock_gettime(CLOCK_MONOTONIC, &t)) return 0;
    return (uint64_t)t.tv_sec * UINT64_C(1000000000) + (uint64_t)t.tv_nsec;
}

static int same(const struct stat *first, const struct stat *now) {
    return now->st_dev == first->st_dev && now->st_ino == first->st_ino;
}

static int socket_ok(const struct sideband *q) {
    struct stat now;
    return !lstat(q->path, &now) && S_ISSOCK(now.st_mode) &&
           now.st_uid == getuid() && same(&q->socket, &now);
}

static int private_fd(int fd, struct stat *node) {
    int mode = fcntl(fd, F_GETFL);
    return mode >= 0 && (mode & O_ACCMODE) != O_RDONLY && !(mode & O_APPEND) &&
           !fstat(fd, node) && S_ISREG(node->st_mode) && node->st_uid == getuid() &&
           (node->st_mode & 0777) == 0600 && node->st_nlink == 0 && node->st_size == 0 &&
           lseek(fd, 0, SEEK_CUR) == 0;
}

static int bound(pa_stream *s, const struct sideband *q) {
    if (!q->m.ready || !s || pa_stream_get_state(s) != PA_STREAM_READY ||
        !socket_ok(q) || q->stream == PA_INVALID_INDEX || q->source == PA_INVALID_INDEX)
        return 0;
    const char *name = pa_stream_get_device_name(s);
    const pa_sample_spec *spec = pa_stream_get_sample_spec(s);
    return name && !strcmp(name, SOURCE_NAME) && spec && pa_sample_spec_equal(spec, &q->m.wanted) &&
           pa_stream_get_index(s) == q->stream && pa_stream_get_device_index(s) == q->source &&
           pa_stream_is_corked(s) == 0 && pa_stream_is_suspended(s) == 0;
}

static int timing_valid(const struct sideband *q, const pa_timing_info *i, uint64_t end) {
    return q->pending && i && end > q->sent && end - q->sent <= QUERY_NS &&
           !i->read_index_corrupt && !i->write_index_corrupt &&
           i->read_index >= q->last_read && i->write_index >= q->last_write &&
           i->read_index >= 0 && i->write_index >= i->read_index &&
           (uint64_t)i->read_index >= q->before && (uint64_t)i->write_index <= PCM_LIMIT &&
           (uint64_t)i->write_index - q->before <= BACKLOG &&
           i->read_index % 4 == 0 && i->write_index % 4 == 0 && q->seq < ROW_LIMIT;
}

static void replied(pa_stream *s, int success, void *userdata) {
    struct sideband *q = userdata;
    const uint64_t end = mono();
    const pa_timing_info *i = success ? pa_stream_get_timing_info(s) : NULL;
    if (q->m.failure) return;
    if (!bound(s, q) || !timing_valid(q, i, end)) {
        reject(&q->m, BAD_CONFIG);
        return;
    }
    if (fprintf(q->trace, "Q %u %" PRIu32 " %" PRIu32 " %" PRIu64 " %" PRIu64
                " %zu %" PRId64 " %" PRId64 "\n",
                ++q->seq, q->stream, q->source, q->sent, end,
                q->before, i->read_index, i->write_index) < 0 || fflush(q->trace)) {
        reject(&q->m, OUTPUT_FAILED);
        return;
    }
    q->last_read = i->read_index;
    q->last_write = i->write_index;
    q->end = end;
    q->pending = 0;
    q->next = q->sent + PERIOD_NS;
    if (q->frozen) q->final = 1;
}

static void query(pa_stream *s, struct sideband *q) {
    if (q->stream == PA_INVALID_INDEX) {
        q->stream = pa_stream_get_index(s);
        q->source = pa_stream_get_device_index(s);
    }
    q->before = q->m.bytes;
    q->sent = mono();
    if (!bound(s, q) || !q->sent || (q->end &&
            (q->sent < q->end || q->sent - q->end > GAP_NS))) {
        reject(&q->m, BAD_CONFIG);
        return;
    }
    q->pending = 1;
    pa_operation *op = pa_stream_update_timing_info(s, replied, q);
    if (op) pa_operation_unref(op);
    else reject(&q->m, BAD_CONFIG);
}

static int private_record(const char *server, struct sideband *q) {
    struct sigaction action = {.sa_handler = request_stop};
    sigemptyset(&action.sa_mask);
    if (sigaction(SIGTERM, &action, NULL) || sigaction(SIGINT, &action, NULL))
        return BAD_CONFIG;
    const uint64_t begin = mono();
    if (!begin) return BAD_CONFIG;
    pa_mainloop *loop = pa_mainloop_new();
    if (!loop) return BAD_CONFIG;
    pa_context *ctx = pa_context_new(pa_mainloop_get_api(loop), "Urgal private queue sideband");
    pa_stream *s = NULL;
    if (!ctx || pa_context_connect(ctx, server, PA_CONTEXT_NOAUTOSPAWN, NULL) < 0)
        reject(&q->m, CONTEXT_LOST);
    while (!q->m.failure && !q->final) {
        if (pa_mainloop_iterate(loop, 0, NULL) < 0 ||
            !PA_CONTEXT_IS_GOOD(pa_context_get_state(ctx))) {
            reject(&q->m, CONTEXT_LOST);
            break;
        }
        if (q->m.failure || q->final) break;
        const uint64_t now = mono();
        if (!now || now < begin || now - begin >= UINT64_C(1000000000) * SIDE_TIMEOUT_SEC ||
            (q->pending && (now < q->sent || now - q->sent > QUERY_NS))) {
            reject(&q->m, TIMED_OUT);
            break;
        }
        if (stop && (!q->m.ready || !q->m.bytes)) {
            reject(&q->m, NO_DATA);
            break;
        }
        if (stop && !q->pending && !q->frozen) {
            /* Freeze only after the prior callback has completed. At that
               point all written PCM predates this final fresh query. */
            q->frozen = 1;
            pa_stream_set_read_callback(s, NULL, NULL);
            query(s, q);
        } else if (q->m.ready && q->m.bytes && !stop && !q->pending && now >= q->next) {
            query(s, q);
        } else if (!s && pa_context_get_state(ctx) == PA_CONTEXT_READY) {
            s = pa_stream_new(ctx, "Urgal private bounded PCM", &q->m.wanted, NULL);
            if (!s) {
                reject(&q->m, STREAM_LOST);
                break;
            }
            pa_stream_set_state_callback(s, stream_state, &q->m);
            pa_stream_set_moved_callback(s, stream_moved, &q->m);
            pa_stream_set_suspended_callback(s, stream_suspended, &q->m);
            pa_stream_set_overflow_callback(s, stream_overflow, &q->m);
            pa_stream_set_read_callback(s, stream_read, &q->m);
            const pa_buffer_attr attr = {
                .maxlength = (uint32_t)-1, .tlength = (uint32_t)-1,
                .prebuf = (uint32_t)-1, .minreq = (uint32_t)-1,
                .fragsize = RECORD_FRAGMENT,
            };
            if (pa_stream_connect_record(s, SOURCE_NAME, &attr,
                                         PA_STREAM_DONT_MOVE | PA_STREAM_ADJUST_LATENCY) < 0)
                reject(&q->m, STREAM_LOST);
        }
        const struct timespec delay = {.tv_sec = 0, .tv_nsec = 2000000};
        nanosleep(&delay, NULL);
    }
    if (!q->m.failure && (!q->final || q->pending || q->seq < 4 ||
            !bound(s, q) || (uint64_t)q->last_write < q->m.bytes))
        reject(&q->m, NO_DATA);
    if (fflush(stdout) || fflush(q->trace)) reject(&q->m, OUTPUT_FAILED);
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
    return q->m.failure;
}

static int check_timing(void) {
    struct sideband q = {.pending=1, .before=4, .sent=3, .last_read=4, .last_write=8};
    pa_timing_info i = {.read_index=4, .write_index=8};
    if (!timing_valid(&q,&i,4) || timing_valid(&q,&i,3) || timing_valid(&q,&i,4+QUERY_NS))
        return 1;
    i.read_index_corrupt=1;
    if (timing_valid(&q,&i,4)) return 1;
    i.read_index_corrupt=0;
    i.write_index=4;
    if (timing_valid(&q,&i,4)) return 1;
    i.write_index=9;
    if (timing_valid(&q,&i,4)) return 1;
    i.write_index=8+BACKLOG;
    if (timing_valid(&q,&i,4)) return 1;
    i.write_index=8;
    q.pending=0;
    if (timing_valid(&q,&i,4)) return 1;
    if (self_test()) return 1;
    puts("PORT_PRIVATE_QUEUE_MONITOR_SELF_TEST=PASS");
    return 0;
}

int main(int argc, char **argv) {
    if (argc == 2 && !strcmp(argv[1], "--self-test")) return check_timing();
    if (argc != 3 || strcmp(argv[1], SOURCE_NAME) || !argv[2][0] || strlen(argv[2]) > 9 ||
        strspn(argv[2], "0123456789") != strlen(argv[2]))
        return BAD_CONFIG;
    long fd = strtol(argv[2], NULL, 10);
    if (fd < 3 || fd > INT_MAX) return BAD_CONFIG;
    const char *server = getenv("PULSE_SERVER");
    const char *run = getenv("PULSE_RUNTIME_PATH");
    if (!server || !run || run[0] != '/' || strncmp(server, "unix:", 5) ||
        strlen(server + 5) >= sizeof(((struct sockaddr_un *)0)->sun_path) ||
        strncmp(server + 5, run, strlen(run)) || strcmp(server + 5 + strlen(run), "/native"))
        return BAD_CONFIG;
    struct sideband q = {
        .m = {.source = SOURCE_NAME, .wanted = {PA_SAMPLE_S16LE,44100,2}},
        .path = server + 5, .stream = PA_INVALID_INDEX, .source = PA_INVALID_INDEX,
    };
    struct stat out, trace, directory;
    if (lstat(run, &directory) || !S_ISDIR(directory.st_mode) || directory.st_uid != getuid() ||
        (directory.st_mode & 0777) != 0700 || lstat(q.path, &q.socket) || !socket_ok(&q) ||
        !private_fd(STDOUT_FILENO, &out) || !private_fd((int)fd, &trace) || same(&out, &trace))
        return BAD_CONFIG;
    q.trace = fdopen((int)fd, "w");
    if (!q.trace) return BAD_CONFIG;
    int rc = setvbuf(stdout, NULL, _IONBF, 0) || setvbuf(q.trace, NULL, _IONBF, 0)
             ? BAD_CONFIG : private_record(server, &q);
    if (fclose(q.trace) && !rc) rc = OUTPUT_FAILED;
    return rc;
}
