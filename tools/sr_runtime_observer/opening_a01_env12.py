"""A bounded original A01 ENV12 selection witness. No audio recorder."""
from dataclasses import dataclass
from enum import Enum
import struct
import subprocess
import time

from opening_a01_room_ordinary import SUCCESS as PREVIOUS_STAGE, _body, _optics
from opening_escape_stable import Interval, NS_MS, Unobserved, valid
from opening_escape_x11 import record_scope
from opening_letter_route import FRAME_MS, GAP_MS, MAX_HOLD_MS
from opening_letter_x11 import actuate

PRE_PC, PARKED_TIMER, TERMINAL_PC = 956, 972, 994
ENV_SLOT_OFFSET = 0xE850  # Pinned native SNAP, not sampled PCM.
TARGET_ENV = 12
PRE_MS, TIMER_MS, MAX_MS = 1600, 3400, 8000
SUCCESS = "a01_env12_selected_through_994"
FAILURES = frozenset((
    "env_prefix_unverified", "env_scope", "env_clock", "env_preselected", "env_pre_unobserved",
    "env_repeated_approval", "env_pre_lost", "env_input_unverified", "env_wrong_selection",
    "env_route_regressed", "env_timer_unobserved", "env_terminal_unobserved",
))


class Stamp(Enum):
    PRE_READY = "pre_ready"
    PRESELECTED = "preselected"
    TIMER_SELECTED = "timer_selected"
    TIMER_OTHER = "timer_other"
    FINAL_SELECTED = "final_selected"
    FINAL_OTHER = "final_other"


@dataclass(frozen=True)
class Sample:
    scope: object             # Identity of a single private owned role.
    interval: Interval        # Observer acquire bracket, not a media clock.
    before: Stamp | None
    after: Stamp | None
    image: object = None


@dataclass(frozen=True)
class ActionProof:
    """In-memory only; never serialize ownership, timestamps, or frames."""
    scope: object
    approval: Interval
    down: Interval
    up: Interval
    timer: Interval
    terminal: Interval


def native_stamp(read):
    """Read only the fixed source-pinned original snapshot and ENV slot."""
    from native_opening_calibration import SNAP
    from native_story_trigger import _read_proof

    def classify(sid,pc,next_pc,kind,halted,pending):
        if sid != 1 or pc != next_pc or halted or pending or pc not in (PRE_PC,PARKED_TIMER,TERMINAL_PC):
            return None
        if pc in (PRE_PC,TERMINAL_PC) and kind != 1:
            return None
        data = read(SNAP+ENV_SLOT_OFFSET,4)
        if type(data) is not bytes or len(data) != 4:
            return None
        env = struct.unpack("<i",data)[0]
        if not -1 <= env <= 9999:
            return None
        selected = env == TARGET_ENV
        if pc == PRE_PC:
            return Stamp.PRESELECTED if selected else Stamp.PRE_READY
        if pc == PARKED_TIMER:
            return Stamp.TIMER_SELECTED if selected else Stamp.TIMER_OTHER
        return Stamp.FINAL_SELECTED if selected else Stamp.FINAL_OTHER

    # The stamp, including the interpreted ENV field, must survive two
    # coherent snapshots around the exact code hash verification.
    return _read_proof(read,classify)


def _verify(frame,scope,previous,current,limit):
    if not isinstance(frame,Sample) or frame.scope is not scope:
        raise Unobserved("env_scope")
    span = frame.interval
    if (not valid(span,FRAME_MS) or span.begin < previous
            or span.end > current or current-span.end > GAP_MS*NS_MS or span.end > limit):
        raise Unobserved("env_clock")
    state = frame.before if frame.before is frame.after and isinstance(frame.before,Stamp) else None
    return span,state


def observe_once(prefix, scope, sample, click, checkpoint, *, clock, sleep, approve_audio=None):
    """Require the prior same-role PC956 route and the existing owned click.

    The parent keeps custody of the successful prefix, live role and scope
    token in a single closure. A serialized report is never a role token.
    `click` must be the single-pair owned XRecord callback: no fallback.
    Raises fixed Unobserved codes; success establishes selection, not audio.
    """
    if scope is None or type(prefix) is not dict or prefix != {"status":"OBSERVED","stage":PREVIOUS_STAGE}:
        raise Unobserved("env_prefix_unverified")
    previous = clock()
    pre_limit = previous + PRE_MS*NS_MS
    first = None
    while clock() < pre_limit:
        checkpoint()
        row = sample()
        span,state = _verify(row,scope,previous,clock(),pre_limit)
        if state is Stamp.PRESELECTED:
            raise Unobserved("env_preselected")
        if state is not Stamp.PRE_READY or _optics(row.image,None) != "ordinary_wait_unstable":
            first = None
        elif first is None or span.begin-previous > GAP_MS*NS_MS:
            first = span.end
        elif span.begin-first >= 80*NS_MS:
            previous = span.end
            break
        previous = span.end
        sleep(.025)
    else:
        raise Unobserved("env_pre_unobserved")

    approved_once = None

    def approve():
        nonlocal approved_once
        if approved_once is not None:
            raise Unobserved("env_repeated_approval")
        row = sample()
        span,state = _verify(row,scope,previous,clock(),pre_limit)
        if state is Stamp.PRESELECTED:
            raise Unobserved("env_preselected")
        if (state is not Stamp.PRE_READY or clock() >= pre_limit
                or _optics(row.image,None) != "ordinary_wait_unstable"):
            raise Unobserved("env_pre_lost")
        if approve_audio is not None:
            approve_audio()
        approved_once = row
        return row

    try:
        approved,pair,_ = click(approve)
    except (OSError,ValueError,RuntimeError,TypeError,subprocess.SubprocessError) as exc:
        if isinstance(exc,Unobserved) and str(exc).startswith("env_"):
            raise
        raise Unobserved("env_input_unverified") from None
    if approved_once is None or approved is not approved_once or type(pair) is not tuple or len(pair) != 2:
        raise Unobserved("env_input_unverified")
    down,up = pair
    before = approved.interval
    if (not valid(down,FRAME_MS) or not valid(up,FRAME_MS)
            or not before.end <= down.begin < down.end <= up.begin
            or down.begin-before.end > GAP_MS*NS_MS or up.end-down.begin > MAX_HOLD_MS*NS_MS
            or up.end > clock()):
        raise Unobserved("env_input_unverified")

    # Only independently acquired post-release snapshots can credit these
    # later stages. A PC964 transient is deliberately not a requirement.
    outgoing = _body(approved.image)
    previous, first, timer = up.end,None,None
    seen_final = False
    deadline = up.end + MAX_MS*NS_MS
    timer_deadline = up.end + TIMER_MS*NS_MS
    while clock() < (timer_deadline if timer is None else deadline):
        checkpoint()
        row = sample()
        span,state = _verify(row,scope,previous,clock(),timer_deadline if timer is None else deadline)
        if state in (Stamp.TIMER_OTHER,Stamp.FINAL_OTHER):
            raise Unobserved("env_wrong_selection")
        if state in (Stamp.PRESELECTED,Stamp.PRE_READY):
            if timer is not None or first is not None or state is Stamp.PRESELECTED:
                raise Unobserved("env_route_regressed")
        if timer is None:
            if state is Stamp.FINAL_SELECTED:
                raise Unobserved("env_timer_unobserved")
            eligible = state is Stamp.TIMER_SELECTED
        else:
            if state is Stamp.TIMER_SELECTED and seen_final:
                raise Unobserved("env_route_regressed")
            if state is Stamp.FINAL_SELECTED:
                seen_final = True
            eligible = (state is Stamp.FINAL_SELECTED
                        and _optics(row.image,outgoing) == "ordinary_wait_unstable")
        if not eligible:
            first = None
        elif first is None or span.begin-previous > GAP_MS*NS_MS:
            first = span.end
        elif span.begin-first >= 80*NS_MS:
            if timer is not None:
                return ActionProof(scope,before,down,up,timer,span)
            timer,first = span,None
        previous = span.end
        sleep(.025)
    raise Unobserved("env_timer_unobserved" if timer is None else "env_terminal_unobserved")


def _sample_owned(window,native,scope,*,clock,verify):
    """Authenticate the receiver around the entire read, including typed-only timer samples."""
    def typed():
        stamp = native_stamp(native._read)
        if stamp in (Stamp.PRE_READY,Stamp.PRESELECTED,Stamp.FINAL_SELECTED):
            geom = native.novel_wait_geometry()
            if geom is None or all(geom[-2][:2]) or native_stamp(native._read) is not stamp:
                return None
        return stamp

    lo = clock()
    verify(window)
    before = typed()
    image = window.grab().convert("RGB") if before in (Stamp.PRE_READY,Stamp.FINAL_SELECTED) else None
    after = typed()
    verify(window)
    return Sample(scope,Interval(lo,clock()),before,after,image)


def observe_owned_original(window,native,prefix,scope,checkpoint,*,approve_audio=None):
    """Use the original reader and XRecord only inside the prior owned session."""
    from native_opening_calibration import OwnedVmReader
    from opening_first_route import VirtualOpeningWindow

    if not isinstance(window,VirtualOpeningWindow) or not isinstance(native,OwnedVmReader):
        raise Unobserved("env_scope")
    record_scope(window)

    def leased_check(owner):
        # Exact focus/XID, dimensions/origin and PID, just as the ordinary
        # prefix uses per frame. Re-walking ancestry per bracket would add
        # unrelated child-process latency to the 55 ms acquisition budget.
        owner.check()

    def acquire():
        return _sample_owned(window,native,scope,clock=time.monotonic_ns,verify=leased_check)

    def click(approve):
        return actuate(window,approve,checkpoint)

    result = observe_once(prefix,scope,acquire,click,checkpoint,clock=time.monotonic_ns,sleep=time.sleep,
                          **({"approve_audio": approve_audio} if approve_audio is not None else {}))
    record_scope(window)
    return result


def capture(obs,run,game,process,xid,*,after_env12=None):
    """Admit the continuation only from the successful in-memory PC956 call."""
    from opening_a01_room_ordinary import capture as ordinary

    def continuation(window,native,checkpoint,prefix):
        scope = object()
        try:
            proof = observe_owned_original(window,native,prefix,scope,checkpoint)
            if proof.scope is not scope:
                raise Unobserved("env_scope")
        except (OSError,ValueError,RuntimeError,subprocess.SubprocessError) as err:
            code = str(err) if isinstance(err,Unobserved) and str(err) in FAILURES else "env_scope"
            return {"status":"NOT_RUN","stage":code}
        row = {"status":"OBSERVED","stage":SUCCESS}
        return after_env12(window,native,checkpoint,proof) if after_env12 is not None else row

    return ordinary(obs,run,game,process,xid,after_ordinary=continuation)


def published(rc,path,read_report):
    if rc != 2:
        return None
    try:
        with path.open("rb") as report:
            row = read_report(report)
        if type(row) is not dict:
            return None
        if row == {"status":"OBSERVED","stage":SUCCESS}:
            return row
        if row.get("status") == "NOT_RUN":
            if set(row) == {"status","stage"} and type(row["stage"]) is str and row["stage"] in FAILURES:
                return row
            from opening_a01_room_ordinary import validate_row
            return validate_row(row)
    except (OSError,ValueError,TypeError,UnicodeError,RecursionError):
        pass
    return None
