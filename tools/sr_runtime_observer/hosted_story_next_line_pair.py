"""Fixed post-teardown side receipt for the explicit, non-exporting line-pair worker."""
from dataclasses import dataclass
from subprocess import SubprocessError

from hosted_story_actor_pair import ROLE_FAILURES, side_row
from opening_a01_actor_tail_diagnostic import PORT_GATE, PORT_SAMPLE, allowed
from opening_a01_env12 import FAILURES as ENV_GATE_FAILURES
from opening_a01_first_actor import FAILURES as ACTOR_GATE_FAILURES
from opening_escape_stable import Unobserved

PROFILE = "a01_actor_next_line_v1"
ROLES = ("original","port")
STAGE = "a01_1162_to_1184"
REASONS = frozenset((
    "tail_prefix_unverified", "tail_scope", "tail_input_audit", "tail_capture_clock",
    "tail_capture_cover", "tail_capture_x11", "tail_down_unverified", "tail_pair_unverified",
    "tail_projection", "tail_repeat_approval", "tail_sample_budget", "tail_skipped_or_regressed",
    "tail_source_lost", "tail_source_optical", "tail_source_wait", "tail_target_wait",
    "tail_target_optical", "tail_typed_wait",
    "role_not_run", "role_teardown_unverified", "restore_before_port",
    "prior_role_teardown_unverified", "passive_unqualified", "bridge_unverified",
))


def refusal(role, reason, diagnostic=None):
    row = {"role":role, "stage":STAGE, "status":"NOT_RUN", "reason":reason, "coverage_credit":"NONE"}
    if allowed(role,reason,diagnostic):
        row["diagnostic"] = diagnostic
    return row


def found(role):
    return {"role":role, "stage":STAGE, "status":"OBSERVED", "typed_wait":"OBSERVED",
            "body_turnover":"OBSERVED", "coverage_credit":"NONE"}


def fixed(role, row):
    if type(row) is not dict:
        return None
    if row == found(role):
        return found(role)
    reason = row.get("reason")
    if type(reason) is str and reason in REASONS and row == refusal(role,reason,row.get("diagnostic")):
        return refusal(role,reason,row.get("diagnostic"))
    return None


@dataclass(frozen=True)
class Side:
    scope: object
    role: str
    row: dict


class Attempt:
    """Same still-live role, no public report can arm this instance."""
    def __init__(self, role, process, xid):
        self.role,self.process,self.xid = role,process,int(xid)
        self.started,self.duplicate,self.result = False,False,None
        self.passive_gate = None

    def note_passive(self, gate):
        if self.role == "port" and type(gate) is str and gate in PORT_GATE:
            self.passive_gate = gate

    def __call__(self, closed, checkpoint, verify_process):
        from opening_a01_actor_tail_bridge import PassiveClose, original, port
        if self.started:
            self.duplicate = True
            raise Unobserved("tail_repeat_approval")
        self.started = True
        try:
            if (type(closed) is not PassiveClose or closed.window.role != self.role
                    or closed.window.xid != self.xid or closed.window.expected_pid != self.process.pid
                    or self.process.poll() is not None):
                raise Unobserved("tail_scope")
            receiver = original if self.role == "original" else port
            row = receiver(closed,checkpoint,verify_process)
            self.result = found(self.role) if row == found(self.role) else refusal(self.role,"bridge_unverified")
        except (OSError, ValueError, RuntimeError, TypeError, AttributeError, SubprocessError) as err:
            reason = str(err) if type(err) is Unobserved and str(err) in REASONS else "bridge_unverified"
            self.result = refusal(self.role,reason,getattr(err,"diagnostic",None))
        # A cancellation deliberately propagates at worker checkpoint; never
        # let a caught capture error start a second role after a stop request.
        checkpoint()

    def after_teardown(self, scope, actor_route):
        if self.duplicate:
            return Side(scope,self.role,refusal(self.role,"tail_repeat_approval"))
        route = side_row(self.role,actor_route)
        passive = route.get("effects",{}) if route is not None and route.get("status") == "OBSERVED" else {}
        if passive.get("status") != "OBSERVED":
            if self.started:
                detail = "callback_started_route_rejected"
            elif route is None:
                detail = "route_unvalidated"
            elif route.get("status") != "OBSERVED":
                stage = route.get("stage")
                detail = ("route_scope" if stage in ROLE_FAILURES or stage == "port_actor_scope" else
                          "route_env12" if stage in ENV_GATE_FAILURES else
                          "route_actor" if stage in ACTOR_GATE_FAILURES else "route_room")
            elif passive.get("status") == "PARTIAL":
                detail = "passive_partial"
            elif (self.passive_gate in PORT_SAMPLE
                    or self.passive_gate in ("port_passive_recorder_start","port_passive_record_end",
                                             "port_passive_record_end_unverified","port_passive_post_end_owner",
                                             "port_passive_recorder_cleanup")):
                detail = self.passive_gate
            else:
                reason = passive.get("reason")
                detail = reason if allowed(self.role,"passive_unqualified",reason) else "passive_not_run"
            return Side(scope,self.role,refusal(self.role,"passive_unqualified",detail))
        detail = "callback_result_missing" if self.started else self.passive_gate or "callback_absent"
        return Side(scope,self.role,self.result or refusal(self.role,"passive_unqualified",detail))


def _reduce(rows):
    n = sum(rows[r]["status"] == "OBSERVED" for r in ROLES)
    return {"profile":PROFILE, "status":("OBSERVED_BOTH" if n == 2 else "PARTIAL" if n else "NOT_RUN"),
            "coverage_credit":"NONE", **rows}


def fallback():
    return _reduce({r:refusal(r,"role_not_run") for r in ROLES})


def worker_row(sides, scope):
    if (scope is None or set(sides) != set(ROLES)
            or any(type(sides[r]) is not Side or sides[r].scope is not scope or sides[r].role != r
                   for r in ROLES)):
        return fallback()
    return _reduce({r:fixed(r,sides[r].row) or refusal(r,"role_not_run") for r in ROLES})


def published(rc,path,read_report):
    if rc != 2:
        return None
    try:
        with path.open("rb") as handle:
            row = read_report(handle)
        if type(row) is not dict:
            return None
        sides = {r:fixed(r,row[r]) for r in ROLES}
        if all(sides.values()) and row == _reduce(sides):
            return _reduce(sides)
    except (OSError, ValueError, TypeError, KeyError, AttributeError, RecursionError):
        return None
    return None
