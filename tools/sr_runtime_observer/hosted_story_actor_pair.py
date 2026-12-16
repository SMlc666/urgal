"""Fixed schema for the same-worker A01 PC1162 passive motion comparison."""

from opening_a01_env12 import FAILURES as ENV_FAILURES
from opening_a01_first_actor import FAILURES, SUCCESS
import opening_a01_room_ordinary as ordinary
from hosted_story_actor_motion import validate as native_effects
from opening_port_actor_passive import OwnedSide, reduce_validated, summarize, validate as port_effects

PAIR_PROFILE = "a01_actor_motion_v2"  # Both roles independently require 18:06 at PC1162.
ROLES = ("original","port")
ROUTE_UNVERIFIED = "actor_pair_route_unverified"
ROLE_FAILURES = frozenset(("actor_pair_role_startup","actor_pair_role_scope","actor_pair_opening_prefix",
                           "actor_pair_restore_before_port",ROUTE_UNVERIFIED))


class RoleRefusal(ValueError):
    def __init__(self,stage):
        if stage not in ROLE_FAILURES:
            raise ValueError("invalid actor pair refusal")
        self.stage=stage
        super().__init__(stage)


def refusal(stage=ROUTE_UNVERIFIED):
    return {"status":"NOT_RUN","stage":stage}


def side_row(role,row):
    if role not in ROLES or type(row) is not dict:
        return None
    if set(row)=={"status","stage","effects"} and row["status"]=="OBSERVED" and row["stage"]==SUCCESS:
        validate=native_effects if role=="original" else port_effects
        result=validate(row["effects"])
        if result is not None:
            return dict(row,effects=result)
    if row.get("status")!="NOT_RUN" or type(row.get("stage")) is not str:
        return None
    stage=row["stage"]
    if set(row)=={"status","stage"} and stage in ROLE_FAILURES | FAILURES | ENV_FAILURES | {"port_actor_scope"}:
        if stage=="actor_pair_restore_before_port" and role!="port":
            return None
        if stage=="port_actor_scope" and role!="port":
            return None
        return row
    if role=="port" and ordinary.valid_approval_refusal(row):
        return row
    return ordinary.validate_row(row)


def owned(pair_scope,role,route):
    if pair_scope is None or role not in ROLES:
        raise ValueError("missing actor pair owner")
    return OwnedSide(pair_scope,role,side_row(role,route) or refusal())


def fallback():
    return {"profile":PAIR_PROFILE,**reduce_validated(None,None),
            **{role:refusal() for role in ROLES}}


def worker_row(sides,pair_scope):
    # Never use public receipt rows or results from a previous worker to
    # reconstruct OwnedSide. A missing scope may not yield scoped evidence.
    if (type(sides) is not dict or set(sides)!=set(ROLES) or pair_scope is None
            or any(type(sides[role]) is not OwnedSide or sides[role].role!=role
                   or sides[role].pair_scope is not pair_scope for role in ROLES)):
        return fallback()
    clean={role:owned(pair_scope,role,sides[role].route) for role in ROLES}
    return {"profile":PAIR_PROFILE,**summarize(*(clean[r] for r in ROLES),pair_scope),
            **{r: clean[r].route for r in ROLES}}


def published(rc,path,read_report):
    """Strict public shape/consistency check, not an acquisition adapter."""
    if rc!=2:
        return None
    try:
        with path.open("rb") as report:
            row=read_report(report)
        sides={r:side_row(r,row[r]) for r in ROLES}
        if any(x is None for x in sides.values()):
            return None
        a,b=(sides[r].get("effects") for r in ROLES)
        fixed={"profile":PAIR_PROFILE,**reduce_validated(a,b),**sides}
        if row==fixed:
            return fixed
    except (OSError,ValueError,KeyError,TypeError,AttributeError,RecursionError):
        pass
    return None
