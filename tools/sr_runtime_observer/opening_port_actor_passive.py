"""Owned port PC1162 RGB888 sidecar and same-worker scoped pair reduction."""
from collections import Counter
import ctypes as c
from dataclasses import dataclass
import time
from subprocess import SubprocessError

from opening_a01_env12 import Sample
from opening_a01_first_actor import SUCCESS, WAITS
from opening_a01_room_ordinary import MES_BOOK, _body, _optics, interlude_pixels, room_art
from opening_actor_effects import EFFECTS, WAIT, _localized
from opening_escape_stable import Interval, MAX_ONE_SAMPLE_MS, NS_MS, Unobserved
from opening_escape_x11 import recorder
from opening_native_actor_passive import Endpoint, passive
from opening_x11_diagnostic import checked_hierarchy
from hosted_story_actor_motion import PassiveActorInput


SIZE = 640,480
PORT_VALUES = frozenset(("OBSERVED","STATIC","CHANGED_UNCLASSIFIED","NOT_RUN"))
PORT_UNOBSERVED = {"status":"NOT_RUN","scope":"port","coverage_credit":"NONE","matrix":"NOT_RUN",
                   "effects":dict.fromkeys(EFFECTS,"NOT_RUN")}
PORT_REASONS = frozenset((
    "port_actor_endpoint","port_actor_anchor","port_actor_book","port_actor_image",
    "port_actor_bracket","port_actor_pending_state","port_actor_scope",
    "actor_effect_endpoint","actor_effect_scope","actor_effect_bracket",
    "unverified_passive_cohort","invalid_passive_cohort","changed_control_regions",
))


def _pixels(api, display, xid):
    """The owned Xvfb depth-24 app must use standard little-endian RGB888/X."""
    from PIL import Image
    x = api.XGetImage(display,xid,0,0,*SIZE,c.c_ulong(-1),2)
    if not x:
        raise Unobserved("port_actor_image")
    try:
        m=x.contents
        if ((m.width,m.height,m.xoffset,m.format,m.depth,m.byte_order,m.bits_per_pixel,
             m.red_mask,m.green_mask,m.blue_mask) != (*SIZE,0,2,24,0,32,0xff0000,0xff00,0xff)
                or not m.data or not SIZE[0]*4 <= m.bytes_per_line <= SIZE[0]*4 + 8):
            raise Unobserved("port_actor_image")
        raw=c.string_at(m.data,m.bytes_per_line*SIZE[1])
        return Image.frombytes("RGB",SIZE,raw,"raw","BGRX",m.bytes_per_line,1)
    finally:
        api.XDestroyImage(x)


class Book:
    """An independent recurring ordinary wait marker on the same sampled port frame."""
    def __init__(self):
        self.poses=Counter()
        self.previous=None
        self.transitions=0
        self.bright=False

    def add(self,image):
        crop=image.crop(MES_BOOK)
        key=crop.tobytes()
        if len(self.poses) >= 32 and key not in self.poses:
            raise Unobserved("port_actor_book")
        self.poses[key]+=1
        self.bright |= sum(crop.convert("L").histogram()[220:]) >= 40
        if self.previous is not None and self.previous != key and _localized(self.previous,key,3):
            self.transitions+=1
        self.previous=key

    def live(self):
        return self.bright and self.transitions >= 4 and sum(n>=3 for n in self.poses.values()) >= 2


def capture_motion(window,projection,owner,scope,terminal,checkpoint,verify_owner,*,clock=time.monotonic_ns,sleep=time.sleep,
                   after_close=None, tail_diagnostic=None,cadence=None):
    """Use the same verified live PC1162 receiver, never a new role or raw export."""
    def abort(reason="port_actor_bracket"):
        return {**PORT_UNOBSERVED,"effects":PORT_UNOBSERVED["effects"].copy(),"reason":reason}

    if cadence is not None and (after_close is not None or tail_diagnostic is not None):
        raise ValueError("colon cadence and actor tail diagnostics are mutually exclusive")
    if (after_close is not None and not callable(after_close)):
        raise TypeError("invalid private actor tail continuation")
    if tail_diagnostic is not None and (after_close is None or not callable(tail_diagnostic)):
        raise TypeError("invalid port passive tail diagnostic")

    def note(stage):
        if tail_diagnostic is not None:
            tail_diagnostic(stage)

    def cadence_failure(detail):
        if cadence is not None:
            from opening_live_actor_cadence import _port_failure
            _port_failure(cadence,detail)

    diagnose_wait = tail_diagnostic is not None or cadence is not None

    def typed_wait(reopen_check):
        if getattr(projection, "actor_reopen_dir", None) is not None:
            stamp,quality = projection.read_actor_diagnostic(reopen_check=reopen_check)
        elif diagnose_wait:
            stamp,quality = projection.read_actor_diagnostic()
        else:
            return projection.read("actor"), None
        if stamp is not None and stamp != WAITS[-1]:
            quality="wrong_cursor"
        return stamp,quality

    note("port_passive_adapter_entry")
    if (type(terminal) is not Sample or scope is None or terminal.scope is not scope
            or terminal.before != WAITS[-1] or terminal.after != WAITS[-1] or getattr(owner,"window",None) is not window):
        cadence_failure("port_actor_endpoint")
        return abort("port_actor_endpoint")
    closing_qualified_recorder = False
    outer_failure = "port_adapter_owner"
    try:
        verify_owner()
        outer_failure = "port_adapter_anchor_read"
        if _optics(terminal.image,None) != "ordinary_wait_unstable":
            cadence_failure("port_actor_anchor")
            return abort("port_actor_anchor")
        body=_body(terminal.image)
        outer_failure = "port_adapter_recorder"
        note("port_passive_recorder_start")
        with recorder(window,factory=PassiveActorInput) as listen:
            outer_failure = "port_adapter_exception"
            note("port_passive_sampling")
            frames=Book()

            def sample():
                start=clock()
                phase = "port_sample_focus_before"

                reopen_started = False

                def claim_reopen():
                    nonlocal reopen_started
                    if reopen_started:
                        raise Unobserved("actor_effect_bracket")
                    reopen_started = True

                    def check():
                        # Failure-only checks, inside the same acquisition.
                        if not 0 <= clock()-start <= MAX_ONE_SAMPLE_MS*NS_MS:
                            raise Unobserved("actor_effect_bracket")
                        owner.check()
                        listen.check_clear(focus=True)
                        if not 0 <= clock()-start <= MAX_ONE_SAMPLE_MS*NS_MS:
                            raise Unobserved("actor_effect_bracket")

                    check()
                    return check

                try:
                    listen.check_clear(focus=True)
                    phase = "port_sample_owner_before"
                    owner.check()
                    phase = "port_sample_wait_before"
                    before,before_quality=typed_wait(claim_reopen)
                    if before != WAITS[-1]:
                        if diagnose_wait:
                            from opening_a01_actor_tail_diagnostic import port_wait_detail
                            phase=port_wait_detail("before",before_quality)
                        raise Unobserved("port_actor_image")
                    phase = "port_sample_hierarchy_before"
                    if checked_hierarchy(owner.view,owner.root,None,window.xid,depth=24):
                        raise Unobserved("port_actor_image")
                    phase = "port_sample_image_read"
                    image=_pixels(owner.api,owner.display,window.xid)
                    phase = "port_sample_hierarchy_after"
                    if checked_hierarchy(owner.view,owner.root,None,window.xid,depth=24):
                        raise Unobserved("port_actor_image")
                    phase = "port_sample_wait_after"
                    after,after_quality=typed_wait(claim_reopen)
                    phase = "port_sample_owner_after"
                    owner.check()
                    phase = "port_sample_focus_after"
                    listen.check_clear(focus=True)
                    phase = "port_sample_input_drain"
                    listen.pump(clock())
                    if after != before:
                        phase = "port_sample_wait_after"
                        if diagnose_wait:
                            from opening_a01_actor_tail_diagnostic import port_wait_detail
                            phase=port_wait_detail("after",after_quality)
                        raise Unobserved("port_actor_image")
                    phase = "port_sample_room"
                    if not room_art(image):
                        raise Unobserved("port_actor_image")
                    phase = "port_sample_panel"
                    if not interlude_pixels(image):
                        raise Unobserved("port_actor_image")
                    phase = "port_sample_body"
                    if _body(image) != body:
                        raise Unobserved("port_actor_image")
                    phase = "port_sample_book"
                    frames.add(image)
                    return Sample(scope,Interval(start,clock()),WAIT,WAIT,image)
                except (OSError,ValueError,RuntimeError,TypeError,AttributeError,SubprocessError):
                    # Preserve the original exception and outer refusal mapping.
                    # No logging or callback in the measured successful sample.
                    note(phase)
                    cadence_failure(phase)
                    raise

            # The terminal's route approval is in-memory; re-establish the
            # same stage within the newly armed passive XRecord lease.
            endpoint=Endpoint(scope,sample().interval)
            frames=Book()  # Neither liveness nor motion may count the unscored anchor.
            checks=0
            no_liveness=False
            drained=False

            def verify(candidate):
                nonlocal checks,no_liveness,drained
                if candidate is not endpoint or checks >= 2:
                    return False
                checks+=1
                if checks==1:
                    return True
                note("port_passive_record_end")
                try:
                    listen.finish()
                except (OSError,ValueError,RuntimeError,TypeError,AttributeError,SubprocessError):
                    cadence_failure("port_passive_record_end_unverified")
                    raise
                drained = listen.state == "ended" and not listen.error and not listen.pair.invalid
                if not drained:
                    cadence_failure("port_passive_record_end_unverified")
                note("port_passive_post_end_owner" if drained else "port_passive_record_end_unverified")
                try:
                    verify_owner()
                except (OSError,ValueError,RuntimeError,TypeError,AttributeError,SubprocessError):
                    cadence_failure("port_passive_post_end_owner")
                    raise
                no_liveness=not frames.live()
                try:
                    valid_end = not no_liveness and projection.read("actor")==WAITS[-1]
                except (OSError,ValueError,RuntimeError,TypeError,AttributeError,SubprocessError):
                    cadence_failure("port_passive_post_end_wait")
                    raise
                if not valid_end:
                    cadence_failure("port_actor_book" if no_liveness else "port_passive_post_end_wait")
                if drained and valid_end:
                    note("port_passive_ended")
                return valid_end

            side=({"cadence":cadence,"cadence_ready":lambda: drained and frames.live()}
                  if cadence is not None else {})
            if tail_diagnostic is not None:
                side["sample_diagnostic"] = note
            if cadence is not None:
                side.update(sample_diagnostic=cadence_failure,lease_diagnostic=cadence_failure)
            row=passive(endpoint,sample,verify,checkpoint,clock=clock,sleep=sleep,
                        role="port",classify_static=True,**side)
            if no_liveness:
                return abort("port_actor_book")
            if checks!=2:
                cadence_failure("port_adapter_presence_fallback")
                return validate(row) or abort()
            closing_qualified_recorder = drained
        closing_qualified_recorder = False
        result = validate(row)
        if result is None:
            cadence_failure("port_adapter_presence_fallback")
            result=abort()
    except (OSError,ValueError,RuntimeError,TypeError,AttributeError,SubprocessError) as exc:
        if closing_qualified_recorder:
            note("port_passive_recorder_cleanup")
        cadence_failure("port_passive_recorder_cleanup" if closing_qualified_recorder else outer_failure)
        reason=str(exc) if isinstance(exc,Unobserved) and str(exc) in PORT_REASONS else "port_actor_bracket"
        return abort(reason)
    if cadence is not None and checks == 2 and drained:
        if not listen.context and not listen.error and not listen.pair.invalid:
            from opening_live_actor_cadence import _after_recorder
            _after_recorder(cadence)
        else:
            cadence_failure("port_passive_recorder_cleanup")
    if after_close is not None and result["status"] == "OBSERVED":
        if checks == 2 and drained and not listen.context and not listen.error and not listen.pair.invalid:
            from opening_a01_actor_tail_bridge import PassiveClose
            note("port_passive_callback_ready")
            after_close(PassiveClose(window,scope,terminal,clock(),owner,projection))
        elif drained:
            note("port_passive_recorder_cleanup")
    return result


def validate(row):
    if (type(row) is not dict or not set(PORT_UNOBSERVED) <= set(row)
            or not set(row) <= {*PORT_UNOBSERVED,"reason"}):
        return None
    if any(row[k] != PORT_UNOBSERVED[k] for k in ("scope","matrix","coverage_credit")):
        return None
    x=row["effects"]
    if type(x) is not dict or set(x) != set(EFFECTS) or any(type(v) is not str or v not in PORT_VALUES for v in x.values()):
        return None
    status=("OBSERVED" if all(v=="OBSERVED" for v in x.values())
            else "PARTIAL" if any(v!="NOT_RUN" for v in x.values()) else "NOT_RUN")
    reason=row.get("reason")
    if (row["status"] != status or ("reason" in row and (
            status!="NOT_RUN" or type(reason) is not str or reason not in PORT_REASONS))):
        return None
    return {**row,"effects":{k:x[k] for k in EFFECTS}}


@dataclass(frozen=True)
class OwnedSide:
    # Trusted same-worker owner constructs this after exiting that role.
    # Never reconstruct it from a public result or previous run.
    pair_scope: object
    role: str
    route: dict


def summarize(original,port,pair_scope):
    """Distinguish a verified static aperture from unresolved motion, never equality."""
    from hosted_story_actor_motion import validate as native
    if pair_scope is None:
        return reduce_validated(None,None)
    for side,role in ((original,"original"),(port,"port")):
        if (type(side) is not OwnedSide or side.role!=role or side.pair_scope is not pair_scope
                or type(side.route) is not dict or set(side.route)!={"status","stage","effects"}
                or side.route["status"]!="OBSERVED" or side.route["stage"]!=SUCCESS):
            return reduce_validated(None,None)
    return reduce_validated(native(original.route["effects"]),validate(port.route["effects"]))


def reduce_validated(a,b):
    # Pure consistency check only; cannot create a worker-owned role scope.
    base={"status":"NOT_RUN","stage":"a01_actor_motion","clock_policy":"NOT_RUN",
          "effects":dict.fromkeys(EFFECTS,"NOT_RUN"),"matrix":"NOT_RUN","coverage_credit":"NONE"}
    if a is None or b is None or a["status"]=="NOT_RUN" or b["status"]=="NOT_RUN":
        return base
    labels={
        ("OBSERVED","OBSERVED"):"BOTH_OBSERVED_NOT_COMPARED",
        ("OBSERVED","STATIC"):"PORT_STATIC_IN_APERTURE",
        ("OBSERVED","CHANGED_UNCLASSIFIED"):"PORT_CHANGED_UNCLASSIFIED",
        ("NOT_RUN","OBSERVED"):"ORIGINAL_UNRESOLVED_PORT_OBSERVED",
    }
    x={k:labels.get((a["effects"][k],b["effects"][k]),"NOT_RUN") for k in EFFECTS}
    status="PARTIAL" if any(v in ("NOT_RUN","ORIGINAL_UNRESOLVED_PORT_OBSERVED") for v in x.values()) else "OBSERVED"
    return {**base,"status":status,"clock_policy":"SAME_TYPED_VALUE_AT_ENDPOINT","effects":x}
