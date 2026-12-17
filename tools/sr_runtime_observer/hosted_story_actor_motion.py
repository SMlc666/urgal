"""Same-role original PC1162 passive capture. No input, launcher or raw output."""
import time
from dataclasses import dataclass
from weakref import WeakSet
from struct import unpack
from subprocess import SubprocessError

from native_opening_calibration import AVG_SLOT, AVG_VTABLE, PANEL_VTABLE, SUBWIN_VTABLE
from native_story_trigger import _heap, _read_proof
from opening_actor_effects import EFFECTS, NATIVE_WAIT
from opening_a01_env12 import Sample
from opening_a01_first_actor import ACTORS, BG, WAITS
from opening_a01_room_ordinary import MES_BOOK, _body, _optics, interlude_pixels, room_art
from opening_escape_stable import Interval, NS_MS, Unobserved
from opening_escape_x11 import RECORD_END, Recorder, record_scope, recorder
from opening_first_route import VirtualOpeningWindow
from opening_native_actor_passive import Endpoint, passive
from opening_x11_diagnostic import Display, _bind, checked_hierarchy
from xrecord_escape import KEY_PRESS

STAGE_VTABLE = 0x5868A0  # RTTI: VMT-0x2c→586BD1 "TStageUnit".
SIZE = 640, 480
MOTION_NOTIFY = 6
NOT_RUN = {"status":"NOT_RUN","scope":"original","coverage_credit":"NONE",
           "matrix":"NOT_RUN","effects":dict.fromkeys(EFFECTS,"NOT_RUN")}
REASONS = frozenset((
    "actor_effect_endpoint","actor_effect_scope","actor_effect_bracket","actor_effect_input",
    "actor_effect_native_wait_unverified","actor_effect_visible_anchor_unverified",
    "actor_effect_native_cursor","actor_effect_native_novel","actor_effect_native_profile",
    "actor_effect_native_calendar","actor_effect_native_stage_id","actor_effect_native_actors",
    "actor_effect_native_avg_owner","actor_effect_native_avg_mode","actor_effect_native_modal",
    "actor_effect_native_stage_owner","actor_effect_native_stage_mode",
    "actor_effect_native_stage_art","actor_effect_native_place","actor_effect_native_weather",
    "actor_effect_native_subwin_owner","actor_effect_native_timewin_owner",
    "actor_effect_native_alias","actor_effect_native_wait_panel","actor_effect_native_time_visible",
    "actor_effect_native_time_geometry",
    "unverified_passive_cohort","invalid_passive_cohort","changed_control_regions",
))


def refusal(reason):
    return {**NOT_RUN,"effects":NOT_RUN["effects"].copy(),"reason":reason}


def stable_native(read, *, diagnostic=False):
    """Unchanged PC1162 passive entry point."""
    return _stable_actor_wait(read,1162,diagnostic=diagnostic)


def stable_native_actor_tail(read, pc):
    """Typed endpoint only. Does not own a window, a frame or an action."""
    if type(pc) is not int or pc not in (1162,1184):
        return None
    return _stable_actor_wait(read,pc)


def native_actor_tail_witness(read):
    """Private combined state and VM/code identity for one tail sampler."""
    return _stable_actor_wait(read,None,tail_waits=(1162,1184))


def native_actor_batch_witness(read, admitted_waits):
    """Private typed wait evidence; only the ledger may grant the next input."""
    if (type(admitted_waits) is not tuple or not 2 <= len(admitted_waits) <= 33
            or any(type(pc) is not int or not 0 < pc < 3584 or pc % 2 for pc in admitted_waits)
            or any(a >= b for a,b in zip(admitted_waits,admitted_waits[1:]))):
        return None
    return _stable_actor_wait(read,None,tail_waits=admitted_waits)


def _stable_actor_wait(read, expected_pc, *, diagnostic=False, tail_waits=None):
    """Two pinned typed snapshots; a stable refusal stays a typed fixed label."""
    def exact(address, size):
        data = read(address,size)
        if type(data) is not bytes or len(data) != size:
            raise ValueError("short actor field")
        return data

    def u32(address):
        return unpack("<I",exact(address,4))[0]

    def typed(pointer, vmt, size):
        obj = u32(pointer)
        if not _heap(obj,size) or u32(obj) != vmt:
            raise ValueError("actor object unbound")
        return obj

    def classify(sid,pc,next_pc,kind,halted,pending):
        # A refusal is still only emitted if both complete VM snapshots and
        # the code hash agree. No field value or address is included.
        field = "cursor"
        try:
            if tail_waits is not None:
                if (next_pc,kind,halted,pending) != (pc,1,0,0):
                    return None  # No independent settled state in flight.
                if sid != 1 or pc not in tail_waits:
                    return "actor_tail_unexpected"
            elif (sid,pc,next_pc,kind,halted,pending) != (1,expected_pc,expected_pc,1,0,0):
                return "actor_effect_native_" + field
            field = "novel"
            if exact(0x5E13D4,1) != b"\0":
                return "actor_effect_native_" + field
            field = "profile"
            if exact(0x5FD114,1) != b"\0":
                return "actor_effect_native_" + field
            field = "calendar"
            calendar = exact(0x5E093C,4)
            if calendar != bytes(NATIVE_WAIT[5:9]):
                return "actor_effect_native_" + field
            field = "stage_id"
            if u32(BG) != 1260:
                return "actor_effect_native_" + field
            field = "actors"
            if unpack("<iii",exact(ACTORS,12)) != (-1,90,-1):
                return "actor_effect_native_" + field
            field = "avg_owner"
            avg = typed(AVG_SLOT,AVG_VTABLE,0xb0)
            field = "avg_mode"
            if exact(avg+0x55,1) != b"\x03":
                return "actor_effect_native_" + field
            field = "modal"
            if exact(avg+0x88,8) != b"\0"*8:
                return "actor_effect_native_" + field
            field = "stage_owner"
            stage = typed(avg+0x6c,STAGE_VTABLE,0x8b8)
            field = "subwin_owner"
            sub = typed(avg+0x74,SUBWIN_VTABLE,0x738)
            field = "timewin_owner"
            timewin = typed(sub+0xcc,PANEL_VTABLE,0x148)
            field = "alias"
            if len({avg,stage,sub,timewin}) != 4:
                return "actor_effect_native_" + field
            field = "stage_mode"
            if exact(stage+0xa1,1) != b"\1":
                return "actor_effect_native_" + field
            field = "stage_art"
            if u32(stage+0xdc) != 265:
                return "actor_effect_native_" + field
            field = "place"
            if u32(stage+0x1b8) != 2:
                return "actor_effect_native_" + field
            field = "weather"
            if u32(stage+0x1d0) != 5:
                return "actor_effect_native_" + field
            field = "wait_panel"
            if u32(sub+0x1f8) != 1:
                return "actor_effect_native_" + field
            field = "time_visible"
            if exact(timewin+0x25,1) != b"\1":
                return "actor_effect_native_" + field
            field = "time_geometry"
            if unpack("<4i",exact(timewin+0x68,16)) != (559,0,81,26):
                return "actor_effect_native_" + field
        except (OSError, ValueError):
            return "actor_effect_native_" + field
        binding = (avg,stage,sub,timewin,calendar)
        return (pc,binding) if tail_waits is not None else binding

    if tail_waits is not None:
        row = _read_proof(read,classify,with_identity=True)
        if row is not None and (type(row[0]) is tuple or row[0] == 'actor_tail_unexpected'):
            return row
        return None
    result = _read_proof(read,classify)
    if type(result) is tuple:
        return result
    if diagnostic:
        return result if type(result) is str and result in REASONS else "actor_effect_native_wait_unverified"
    return None


class PassiveActorInput(Recorder):
    """Any delivered core key/button/motion for the owned client refuses."""
    delivered_types = KEY_PRESS, MOTION_NOTIFY

    def decode(self, _):
        return None, "actor_effect_input"

    def send(self, _):
        raise Unobserved("actor_effect_input")

    _send_unchecked = send

    def callback(self, unused, pointer):
        if (pointer and pointer.contents.category == RECORD_END
                and self.state == "ending" and not pointer.contents.data_len):
            self.state = "ended"
            self.xtst.XRecordFreeData(pointer)
            return
        return super().callback(unused,pointer)

    def finish(self):
        # Require the end marker on the record stream, not just a quiet
        # instant on the keymap or a round trip on another connection.
        self.check_clear(focus=True)
        if self.state != "ready" or not self.context:
            raise Unobserved("actor_effect_input")
        self.state = "ending"
        if not self.xtst.XRecordDisableContext(self.ctrl,self.context):
            raise Unobserved("actor_effect_input")
        self.x11.XSync(self.ctrl,0)
        stop = time.monotonic_ns()+120*NS_MS
        while self.state != "ended" and time.monotonic_ns() < stop:
            self.pump(stop)
        self.pump(time.monotonic_ns())
        if self.state != "ended" or self.error or self.pair.invalid:
            raise Unobserved("actor_effect_input")

    def close(self):
        if self.state == "ended" and self.context:
            self.xtst.XRecordFreeContext(self.ctrl,self.context)
            self.x11.XSync(self.ctrl,0)
            self.context = 0
        super().close()


@dataclass(frozen=True,eq=False)
class _OriginalFiveGrant:
    key: object
    closed: object
    effects: dict


_ORIGINAL_FIVE_GRANTS = WeakSet()


def valid_original_five_close(request):
    return (type(request) is tuple and len(request) == 2 and type(request[0]) is object
            and callable(request[1]))


def _issue_original_five(request, closed, effects):
    # Only the passive producer issues this synchronous, scoped grant.
    grant = _OriginalFiveGrant(request[0],closed,effects)
    _ORIGINAL_FIVE_GRANTS.add(grant)
    try:
        request[1](grant)
    finally:
        _ORIGINAL_FIVE_GRANTS.discard(grant)


def redeem_original_five(key, grant):
    if (type(grant) is not _OriginalFiveGrant or grant.key is not key
            or grant not in _ORIGINAL_FIVE_GRANTS):
        raise Unobserved("original_five_receiver")
    _ORIGINAL_FIVE_GRANTS.remove(grant)
    accepted = validate(grant.effects)
    if accepted is None or accepted["status"] not in ("OBSERVED","PARTIAL"):
        raise Unobserved("original_five_receiver")
    return grant.closed,grant.effects,accepted


def capture_motion(window,native,scope,terminal,checkpoint,verify_owner,*,clock=time.monotonic_ns,sleep=time.sleep,
                   after_close=None,cadence=None,original_five_close=None):
    """The verified terminal frame is from the actual in-process story route."""
    if cadence is not None and after_close is not None:
        raise ValueError("colon cadence and actor tail are mutually exclusive")
    if (after_close is not None and not callable(after_close)):
        raise TypeError("invalid private actor tail continuation")
    if original_five_close is not None and (
            after_close is not None or cadence is not None or not valid_original_five_close(original_five_close)):
        raise ValueError("invalid original-five passive request")
    if (not isinstance(window,VirtualOpeningWindow) or type(terminal) is not Sample
            or terminal.scope is not scope or terminal.before != WAITS[-1] or terminal.after != WAITS[-1]):
        return refusal("actor_effect_endpoint")
    try:
        verify_owner()
        # Control connection uses the already authenticated private receiver.
        with recorder(window,factory=PassiveActorInput) as listen:
            root,desktop = window.desktop_binding
            display = Display(_bind(),listen.ctrl)
            binding = stable_native(native._read,diagnostic=True)
            if type(binding) is not tuple:
                return refusal(binding if type(binding) is str and binding in REASONS
                               else "actor_effect_native_wait_unverified")
            if _optics(terminal.image,None) != "ordinary_wait_unstable":
                return refusal("actor_effect_visible_anchor_unverified")
            previous_body = _body(terminal.image)
            book_seen = False
            book = None
            if cadence is not None:
                from opening_port_actor_passive import Book
                book = Book()

            def sample():
                nonlocal book_seen,book
                begin = clock()
                listen.check_clear(focus=True)
                before = stable_native(native._read)
                if before != binding or checked_hierarchy(display,root,desktop,window.xid):
                    raise Unobserved("actor_effect_bracket")
                from PIL import Image
                image = Image.frombytes("RGB",SIZE,display.grab(window.xid))
                if checked_hierarchy(display,root,desktop,window.xid):
                    raise Unobserved("actor_effect_bracket")
                after = stable_native(native._read)
                listen.check_clear(focus=True)
                listen.pump(clock())
                if (after != binding or not room_art(image) or not interlude_pixels(image)
                        or _body(image) != previous_body):
                    raise Unobserved("actor_effect_bracket")
                book_seen |= sum(image.crop(MES_BOOK).convert("L").histogram()[220:]) >= 40
                ended=clock()
                if book is not None:
                    try:
                        book.add(image)
                    except (OSError,ValueError,TypeError,RuntimeError):
                        book=None  # Cadence liveness only, not presence.
                return Sample(scope,Interval(begin,ended),NATIVE_WAIT,NATIVE_WAIT,image)

            # Setup can take longer than a frame. Requalify the exact same
            # in-process receiver under the passive listener before starting.
            anchor = Endpoint(scope,sample().interval)
            if book is not None:
                book=Book()  # The anchor does not count as sampled liveness.
            if original_five_close is not None:
                book_seen = False  # The preceding anchor cannot witness the cohort's book.
            calls = 0
            drained = False
            final_lease = verified_cohort = None
            def verify_lease(candidate):
                nonlocal calls,drained,final_lease
                if candidate is not anchor or calls >= 2:
                    return False
                calls += 1
                if calls == 2:
                    listen.finish()  # Drain through END before evaluating crops.
                    drained = listen.state == "ended" and not listen.error and not listen.pair.invalid
                    verify_owner()
                    qualified = book_seen and stable_native(native._read) == binding
                    if drained and qualified:
                        final_lease = anchor
                    return qualified
                return True

            def qualify_cohort(endpoint, result):
                nonlocal verified_cohort
                # Only the collector that actually evaluated the Take
                # issues this callback, after final lease verification.
                if endpoint is anchor and final_lease is anchor and verified_cohort is None:
                    verified_cohort = result

            side = ({"cadence":cadence,"cadence_ready":lambda: drained and book is not None and book.live()}
                    if cadence is not None else {})
            if original_five_close is not None:
                side["verified_cohort"] = qualify_cohort
            row = passive(anchor,sample,verify_lease,checkpoint,clock=clock,sleep=sleep,**side)
            if calls != 2 and row["status"] != "NOT_RUN":
                return refusal("actor_effect_scope")
        result = validate(row) or refusal("actor_effect_bracket")
    except (OSError, ValueError, RuntimeError, TypeError, AttributeError, SubprocessError) as err:
        reason = str(err) if isinstance(err,Unobserved) and str(err) in REASONS else "actor_effect_bracket"
        return refusal(reason)
    if (cadence is not None and calls == 2 and drained
            and not listen.context and not listen.error and not listen.pair.invalid):
        from opening_live_actor_cadence import _after_recorder
        _after_recorder(cadence)
    if (after_close is not None and calls == 2 and drained
            and not listen.context and not listen.error and not listen.pair.invalid
            and result["status"] == "OBSERVED"):
        from opening_a01_actor_tail_bridge import PassiveClose
        after_close(PassiveClose(window,scope,terminal,clock(),native,native_binding=binding))
    if (original_five_close is not None and calls == 2 and drained and final_lease is anchor
            and verified_cohort is row and not listen.context and not listen.error and not listen.pair.invalid
            and result["status"] in ("OBSERVED","PARTIAL")):
        from opening_a01_actor_tail_bridge import PassiveClose
        closed = PassiveClose(window,scope,terminal,clock(),native,native_binding=binding)
        _issue_original_five(original_five_close,closed,result)
    return result


def validate(row):
    """Allow only fixed typed evidence; refuse paths, counters, times or pixels."""
    if type(row) is not dict or not set(row) <= {*NOT_RUN,"reason"} or not set(NOT_RUN) <= set(row):
        return None
    if any(row[k] != NOT_RUN[k] for k in ("scope","coverage_credit","matrix")):
        return None
    effects = row["effects"]
    if type(effects) is not dict or set(effects) != set(EFFECTS):
        return None
    if any(effects[k] not in ("OBSERVED","NOT_RUN") for k in EFFECTS):
        return None
    n = sum(value == "OBSERVED" for value in effects.values())
    status = "OBSERVED" if n == len(EFFECTS) else "PARTIAL" if n else "NOT_RUN"
    reason = row.get("reason")
    if row["status"] != status or ("reason" in row and (n or type(reason) is not str or reason not in REASONS)):
        return None
    return {**NOT_RUN,"status":status,"effects":{k:effects[k] for k in EFFECTS},
            **({"reason":reason} if reason is not None else {})}
