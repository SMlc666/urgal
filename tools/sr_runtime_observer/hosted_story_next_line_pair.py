"""Fixed post-teardown side receipt for the explicit, non-exporting line-pair worker."""
from dataclasses import dataclass
from subprocess import SubprocessError

from hosted_story_actor_pair import side_row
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


def refusal(role, reason):
    return {"role":role, "stage":STAGE, "status":"NOT_RUN", "reason":reason, "coverage_credit":"NONE"}


def found(role):
    return {"role":role, "stage":STAGE, "status":"OBSERVED", "typed_wait":"OBSERVED",
            "body_turnover":"OBSERVED", "coverage_credit":"NONE"}


def fixed(role, row):
    if type(row) is not dict:
        return None
    if row == found(role):
        return found(role)
    reason = row.get("reason")
    if type(reason) is str and reason in REASONS and row == refusal(role,reason):
        return refusal(role,reason)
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

    def __call__(self, closed, checkpoint, verify_role):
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
            row = receiver(closed,checkpoint,verify_role)
            self.result = found(self.role) if row == found(self.role) else refusal(self.role,"bridge_unverified")
        except (OSError, ValueError, RuntimeError, TypeError, AttributeError, SubprocessError) as err:
            reason = str(err) if type(err) is Unobserved and str(err) in REASONS else "bridge_unverified"
            self.result = refusal(self.role,reason)
        # A cancellation deliberately propagates at worker checkpoint; never
        # let a caught capture error start a second role after a stop request.
        checkpoint()

    def after_teardown(self, scope, actor_route):
        if self.duplicate:
            return Side(scope,self.role,refusal(self.role,"tail_repeat_approval"))
        route = side_row(self.role,actor_route)
        if (route is None or route.get("status") != "OBSERVED"
                or route.get("effects",{}).get("status") != "OBSERVED"):
            return Side(scope,self.role,refusal(self.role,"passive_unqualified"))
        return Side(scope,self.role,self.result or refusal(self.role,"passive_unqualified"))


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
