"""Source-pinned, passive A01 route landmarks. Not an input driver."""
# Official A01 source pin is verified by native_story_trigger._read_proof.
# Cells are from the pinned script's full-width text; timer and actor draw
# consume separate time, not part of the displayed-cell estimate.
EDGES = (
    (994, 1016, 12), (1016, 1028, 17), (1028, 1040, 22),
    (1040, 1052, 21), (1052, 1064, 20), (1064, 1112, 18),
    (1112, 1162, 28),
)
WAITS = (994,) + tuple(row[1] for row in EDGES)
TIMER_PC, TIMER_MS = 1072, 1500


def stamp_state(read):
    """Typed PC receipt only; even a confirmed ready cursor cannot authorize input."""
    from native_story_trigger import ActorTimer, _read_proof

    def classify(sid, pc, next_pc, kind, halted, pending):
        if sid != 1 or pc != next_pc or halted or pending:
            return None
        # Snapshot kind zero; live mode/counter are verified separately.
        if pc == TIMER_PC and kind == 0:
            return "timer_1072"
        if pc in WAITS and kind == 1:
            return f"wait_{pc}"
        return None

    label = _read_proof(read, classify, a01_actor_timer=True)
    return "timer_1072" if type(label) is ActorTimer else label

# Original active (not pending) background and three actor slots.
BG = 0x5E13B0             # 4278AC..4278B1; consumed at 436C9C.
ACTORS = 0x5E13B8         # 42794F..42796B; consumed at 436CAA.
ENV = 0x5EE844            # SNAP(5DFFF4) + E850, same receipt as ENV12.
SUCCESS = "a01_first_actor_through_1162"
EFFECT_STATUS = {"status":"NOT_RUN","stage":"actor_effect_geometry_unverified"}
FAILURES = frozenset((
    "actor_prefix_unverified", "actor_scope", "actor_clock", "actor_wait_unobserved",
    "actor_wait_lost", "actor_timer_unobserved", "actor_route_regressed", "actor_input_unverified",
    "actor_visibility_unobserved", "actor_timer_early",
))


def native_stamp(read):
    """Fixed source/state receipt; actor presence in acquired RGB is separate."""
    from struct import unpack
    from native_story_trigger import _read_proof

    def classify(sid, pc, next_pc, kind, halted, pending):
        if sid != 1 or pc != next_pc or halted or pending:
            return None
        if not ((pc in WAITS and kind == 1) or (pc == TIMER_PC and kind == 0)):
            return None
        background, = unpack("<i", read(BG,4))
        left, center, right = unpack("<iii", read(ACTORS,12))
        if (background != 1260 or left >= 0 or right >= 0 or
                (center != 90 if pc == WAITS[-1] else center >= 0)):
            return None
        if pc == WAITS[0] and unpack("<i",read(ENV,4))[0] != 12:
            return None
        return pc

    return _read_proof(read,classify,a01_actor_timer=True)


# The centered slot axis is x=320 from native x=160*(slot+1); these
# loose probes observe the insert in multiple vertical bands before text.
# The quiet room controls are disjoint from the center and rain window.
CORE = ((250,88,390,146), (230,146,410,217), (220,217,420,300))
ROOM_GUARDS = ((109,109,137,274), (525,106,576,291))


def actor_insert(before, after):
    from PIL import ImageChops

    if any(getattr(im,"mode",None) != "RGB" or im.size != (640,480) for im in (before,after)):
        return False

    def changed(box):
        a,b,c = ImageChops.difference(before.crop(box),after.crop(box)).split()
        value = ImageChops.lighter(ImageChops.lighter(a,b),c)
        total = value.width * value.height
        hot = sum(value.histogram()[36:])
        return 100*hot,total

    return (all(hot <= 4*total for hot,total in map(changed,ROOM_GUARDS))
            and all(18*total <= hot for hot,total in map(changed,CORE)))


def observe(proof, scope, sample, click, checkpoint, *, clock, sleep, passive_effects=None, timer_role="original"):
    """Seven fixed eligible pairs; no pair at the timer or target."""
    from native_story_trigger import ActorTimer
    from opening_a01_env12 import ActionProof, Sample
    from opening_a01_room_ordinary import _body, _optics
    from opening_escape_stable import NS_MS, Unobserved, valid
    from opening_letter_route import FRAME_MS, GAP_MS, MAX_HOLD_MS

    if timer_role == "original":
        timer_type = ActorTimer
    elif timer_role == "port":
        from opening_port_actor_route import PortTimer
        timer_type = PortTimer
    else:
        raise Unobserved("actor_scope")

    if (type(proof) is not ActionProof or scope is None or proof.scope is not scope
            or not valid(proof.terminal,FRAME_MS) or proof.terminal.end > clock()
            or clock()-proof.terminal.end > 1600*NS_MS):
        raise Unobserved("actor_prefix_unverified")
    ceiling = clock()+28_000*NS_MS
    expected = WAITS[0]
    previous = proof.terminal.end
    limit = min(ceiling,clock()+1600*NS_MS)
    outgoing, bare_room = None,None
    needs_timer = False
    timer_floor, source_wait = None,None
    timer_observed = False
    order = {pc:i for i,pc in enumerate((*WAITS[:6],TIMER_PC,*WAITS[6:]))}

    def acquire(limit):
        nonlocal previous
        checkpoint()
        f = sample()
        if type(f) is not Sample or f.scope is not scope:
            raise Unobserved("actor_scope")
        span = f.interval
        if (not valid(span,FRAME_MS) or span.begin < previous or span.end > clock()
                or span.end > limit or clock()-span.end > GAP_MS*NS_MS):
            raise Unobserved("actor_clock")
        gap = span.begin-previous
        previous = span.end
        stamp = None
        if type(f.before) is timer_type and type(f.after) is timer_type:
            start,end = f.before.remaining,f.after.remaining
            if type(start) is int and type(end) is int and 0 <= end <= start <= 45:
                stamp = TIMER_PC
            else:
                raise Unobserved("actor_route_regressed")
        elif type(f.before) is int and f.before == f.after and f.before in order and f.before != TIMER_PC:
            stamp = f.before
        return f, stamp, gap

    def eligible(f,stamp):
        return (stamp == expected and _optics(f.image,outgoing) == "ordinary_wait_unstable"
                and (expected != WAITS[-1] or actor_insert(bare_room,f.image)))

    def settle():
        nonlocal timer_observed
        first = timer_first = timer_first_count = timer_last_count = None
        target_seen = False
        reason = "actor_wait_unobserved"
        while clock() < limit:
            f,stamp,gap = acquire(limit)
            if (stamp is not None and
                    (order[stamp] > order[expected] or
                     (source_wait is not None and order[stamp] < order[source_wait]) or
                     (target_seen and stamp != expected))):
                raise Unobserved("actor_route_regressed")
            if stamp == TIMER_PC:
                if not needs_timer or target_seen:
                    raise Unobserved("actor_route_regressed")
                count = f.after.remaining
                if timer_last_count is not None and f.before.remaining > timer_last_count:
                    raise Unobserved("actor_route_regressed")
                timer_last_count = count
                if timer_first is None or gap > GAP_MS*NS_MS:
                    timer_first, timer_first_count = f.interval.end, count
                elif f.interval.begin-timer_first >= 80*NS_MS and count < timer_first_count:
                    timer_observed = True
            else:
                timer_first = None
            if stamp == expected:
                target_seen = True
                if needs_timer:
                    if not timer_observed:
                        raise Unobserved("actor_timer_unobserved")
                    if f.interval.begin < timer_floor:
                        raise Unobserved("actor_timer_early")
                if expected == WAITS[-1]:
                    reason = "actor_visibility_unobserved"
            if not eligible(f,stamp):
                first = None
            elif first is None or gap > GAP_MS*NS_MS:
                first = f.interval.end
            elif f.interval.begin-first >= 80*NS_MS:
                return f
            sleep(.025)
        raise Unobserved("actor_timer_unobserved" if needs_timer and not timer_observed else reason)

    for old, next_wait, cells in EDGES:
        if old != expected:
            raise Unobserved("actor_route_regressed")
        settle()
        approved = None

        def approve():
            nonlocal approved
            if approved is not None:
                raise Unobserved("actor_input_unverified")
            f,stamp,gap = acquire(limit)
            if gap > GAP_MS*NS_MS or not eligible(f,stamp):
                raise Unobserved("actor_wait_lost")
            approved = f
            return f

        returned,pair,_ = click(approve)
        if approved is None or returned is not approved or type(pair) is not tuple or len(pair) != 2:
            raise Unobserved("actor_input_unverified")
        down,up = pair
        if (not valid(down,FRAME_MS) or not valid(up,FRAME_MS)
                or not approved.interval.end <= down.begin < down.end <= up.begin
                or down.begin-approved.interval.end > GAP_MS*NS_MS or up.end-down.begin > MAX_HOLD_MS*NS_MS
                or up.end > clock() or up.end >= ceiling):
            raise Unobserved("actor_input_unverified")
        if old == WAITS[-2]:
            bare_room = approved.image
        outgoing = _body(approved.image)
        previous,expected = up.end,next_wait
        needs_timer = old == 1064
        timer_floor, source_wait = up.end+1000*NS_MS, old
        timer_observed = False
        # Add space for the source timer or the actor draw only at their
        # exact edges; this is an observation budget, never a wait bypass.
        extra = TIMER_MS if needs_timer else 1500 if old == WAITS[-2] else 0
        limit = min(ceiling,up.end+(1800+cells*50+extra)*NS_MS)
    terminal = settle()  # Terminal is never used as an approval target.
    effects = dict(EFFECT_STATUS) if passive_effects is None else passive_effects(terminal)
    return {"status":"OBSERVED","stage":SUCCESS,"effects":effects}


def capture(obs,run,game,process,xid,*,effects=False,tail=None,cadence=None,original_five_tail=None):
    """Continue only inside the qualified ENV12 role, not from a public row."""
    import subprocess
    import time
    from opening_a01_env12 import Sample, capture as env12
    from opening_escape_stable import Interval, Unobserved
    from opening_escape_x11 import record_scope
    from opening_letter_x11 import actuate

    if cadence is not None and (effects is not True or tail is not None):
        raise ValueError("colon cadence requires the original passive role without actor tail")
    if tail is not None and (effects is not True or not callable(tail)):
        raise ValueError("tail requires the private passive actor route")
    if original_five_tail is not None:
        from hosted_story_actor_motion import valid_original_five_close
        if (effects is not True or tail is not None or cadence is not None
                or not valid_original_five_close(original_five_tail)):
            raise ValueError("original-five requires its exclusive private passive actor route")

    def continuation(window,native,checkpoint,proof):
        scope = proof.scope
        clock = time.monotonic_ns

        def typed():
            stamp = native_stamp(native._read)
            if stamp in WAITS:
                geom = native.novel_wait_geometry()
                if geom is None or all(geom[-2][:2]) or native_stamp(native._read) != stamp:
                    return None
            return stamp

        def acquire():
            start = clock()
            window.check()
            before = typed()
            image = window.grab().convert("RGB") if before in WAITS else None
            after = typed()
            window.check()
            return Sample(scope,Interval(start,clock()),before,after,image)

        try:
            record_scope(window)
            passive_callback = {}
            if effects:
                from hosted_story_actor_motion import capture_motion

                def verify_process():
                    if (not obs.owned_anchor(process) or window.expected_pid != process.pid
                            or window.xid != int(xid)):
                        raise Unobserved("actor_scope")

                def verify_owner():
                    verify_process()
                    record_scope(window)

                passive_callback["passive_effects"] = lambda terminal: capture_motion(
                    window,native,scope,terminal,checkpoint,verify_owner,clock=clock,sleep=time.sleep,
                    **({"after_close":lambda closed:tail(closed,checkpoint,verify_process)} if tail is not None else {}),
                    **({"cadence":cadence} if cadence is not None else {}),
                    **({"original_five_close":(original_five_tail[0],
                           lambda grant:original_five_tail[1](grant,checkpoint,verify_process))}
                       if original_five_tail is not None else {}))
            row = observe(proof,scope,acquire,lambda approve:actuate(window,approve,checkpoint),
                          checkpoint,clock=clock,sleep=time.sleep,**passive_callback)
            record_scope(window)
            return row
        except (OSError,ValueError,RuntimeError,TypeError,subprocess.SubprocessError) as exc:
            why = str(exc) if isinstance(exc,Unobserved) and str(exc) in FAILURES else "actor_scope"
            return {"status":"NOT_RUN","stage":why}

    row=env12(obs,run,game,process,xid,after_env12=continuation)
    if cadence is not None:
        from opening_live_actor_cadence import _route
        _route(cadence,row)
    return row


def published(rc,path,read_report,*,effects=False):
    if rc != 2:
        return None
    try:
        with path.open("rb") as report:
            return validate_row(read_report(report),effects=effects)
    except (OSError,ValueError,TypeError,AttributeError,RecursionError):
        return None


def validate_row(row,*,effects=False):
    """Validate this same route result without serializing a private worker row."""
    try:
        if not effects and row == {"status":"OBSERVED","stage":SUCCESS,"effects":EFFECT_STATUS}:
            return row
        if (effects and type(row) is dict and set(row) == {"status","stage","effects"}
                and row["status"] == "OBSERVED" and row["stage"] == SUCCESS):
            from hosted_story_actor_motion import validate
            result = validate(row["effects"])
            return {**row,"effects":result} if result is not None else None
        if (type(row) is dict and set(row) == {"status","stage"} and row["status"] == "NOT_RUN"
                and isinstance(row["stage"],str) and row["stage"] in FAILURES):
            return row
        from opening_a01_env12 import FAILURES as prior_failures
        if (type(row) is dict and set(row) == {"status","stage"} and row["status"] == "NOT_RUN"
                and isinstance(row["stage"],str) and row["stage"] in prior_failures):
            return row
        from opening_a01_room_ordinary import validate_row as ordinary_result
        return ordinary_result(row)
    except (OSError,ValueError,TypeError,AttributeError,RecursionError):
        return None
