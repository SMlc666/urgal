/*
 * Invented callback model. No native game code, addresses, hooks or input APIs.
 * The private pipe carries bounded observations of a real generated C stack.
 */
#include <stdint.h>
#include <stdio.h>

enum { PASS, WRONG_FRAME, WRONG_CALLBACK, NO_KEY, MISSED_KEY, FOREIGN, STALE, CONTROL };
enum { BASE = 1, INPUT, PICK, COMMIT, AFTER, CONTROL_DONE };
enum { CLOCK_ANCHOR = 100000, MODEL_L = 6, MODEL_PERFORM = 3 };

struct event { int owner, scan, down; };
struct unit {
    int owner, stage, previous, lane_index, lane_tier, scored, gauge, streak, draw;
};
struct callback_frame { int invocation, current; };
struct record {
    int phase, owner, call, exact_frame, stage, previous, current, slot, tier;
    int score, gauge, streak, draw, scan, down;
};
struct capture { struct record rows[4]; unsigned count; };
static volatile unsigned result_sink;

static void sampler(struct capture *cap, int phase, const struct unit *u,
                    const struct callback_frame *observed,
                    const struct callback_frame *active, struct event evt) {
    if (!cap || cap->count >= 4)
        return;
    cap->rows[cap->count++] = (struct record){
        phase, phase == INPUT ? evt.owner : u->owner,
        observed ? observed->invocation : 0,
        active != NULL && observed == active,
        u->stage, u->previous, observed ? observed->current : u->previous,
        u->lane_index, u->lane_tier, u->scored, u->gauge, u->streak, u->draw,
        evt.scan, evt.down
    };
}

static struct unit fresh(void) {
    return (struct unit){11, MODEL_PERFORM, CLOCK_ANCHOR - 1700, -1, -1, 0, 20, 0, 0};
}

/* Keeping the same non-inlined routine gives no-record and observed controls
 * the same actual generated judge. The pointer to live is the observation,
 * not an invented "frame matched" flag from a Python receipt. */
__attribute__((noinline))
static void callback(struct unit *u, struct capture *cap, int number,
                     struct event evt, int scenario, int want_pick, int want_commit) {
    const struct callback_frame live = {number, CLOCK_ANCHOR - 700};
    const struct callback_frame lookalike = live;
    if (u->stage == MODEL_PERFORM && evt.owner == u->owner && evt.scan == MODEL_L && evt.down) {
        int distance = live.current < CLOCK_ANCHOR ? CLOCK_ANCHOR - live.current : 0;
        u->lane_index = 0;
        u->lane_tier = distance <= 1000 ? 3 : 2;
        if (want_pick)
            sampler(cap, PICK, u, scenario == WRONG_FRAME ? &lookalike : &live, &live, evt);
        u->draw = 5;
        u->scored += u->lane_tier == 3 ? 35 : 8;
        u->gauge += u->lane_tier == 3;
        u->streak = u->lane_tier == 3 ? 1 : 0;
        u->lane_tier = -1;
        if (want_commit)
            sampler(cap, COMMIT, u, &live, &live, evt);
    }
    u->previous = live.current;
    result_sink = (unsigned)(u->scored + u->gauge + u->previous);
}

int main(int argc, char **argv) {
    if (argc != 2 || argv[1][0] < '0' || argv[1][0] > '7' || argv[1][1])
        return 2;
    int scenario = argv[1][0] - '0';
    const struct event empty = {0, 0, 0};
    const struct event eligible = {11, MODEL_L, 1};
    struct capture cap = {0};
    struct unit initial = fresh();
    sampler(&cap, BASE, &initial, NULL, NULL, empty);
    struct event external = scenario == NO_KEY ? empty : eligible;
    if (scenario == FOREIGN)
        external.owner = 12;
    if (external.down)
        sampler(&cap, INPUT, &initial, NULL, NULL, external);
    struct event buffered = scenario == MISSED_KEY ? empty : external;
    if (scenario == WRONG_CALLBACK) {
        callback(&initial, &cap, 1, buffered, scenario, 1, 0);
        struct unit replay = fresh();
        callback(&replay, &cap, 2, buffered, scenario, 0, 1);
    } else {
        callback(&initial, scenario == CONTROL ? NULL : &cap, 1, buffered, scenario,
                 1, scenario != STALE);
        if (scenario == STALE)
            sampler(&cap, AFTER, &initial, NULL, NULL, buffered);
        else if (scenario == CONTROL) {
            if (initial.scored != 35 || initial.gauge != 21 || initial.draw != 5)
                return 5;
            sampler(&cap, CONTROL_DONE, &initial, NULL, NULL, buffered);
        }
    }
    if (result_sink != (unsigned)(initial.scored + initial.gauge + initial.previous))
        return 3;
    puts("GFH1");
    for (unsigned i = 0; i < cap.count; ++i) {
        struct record r = cap.rows[i];
        if (printf("%d %d %d %d %d %d %d %d %d %d %d %d %d %d %d\n",
                   r.phase, r.owner, r.call, r.exact_frame, r.stage, r.previous, r.current,
                   r.slot, r.tier, r.score, r.gauge, r.streak, r.draw, r.scan, r.down) < 0)
            return 4;
    }
    return 0;
}
