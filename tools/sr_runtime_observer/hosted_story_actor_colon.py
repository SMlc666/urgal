"""Safe fixed status-only receipt for the explicit owned colon worker."""
import hosted_story_actor_pair as prior
from opening_a01_first_actor import SUCCESS
from opening_actor_cadence import DIRECTIONS, PERIOD_DETAILS, PERIOD_REFUSAL
from opening_a01_actor_tail_diagnostic import COLON_PORT_FAILURES
from opening_live_actor_cadence import ColonSession, MISSING, PROFILE

VERDICTS=frozenset(("UNKNOWN","COMPATIBLE_IN_APERTURE","DIFFERENT_IN_APERTURE"))
QUALITIES=frozenset(("QUALIFIED",MISSING,"CONTROL_CHANGED","CAPTURE_DENSITY",
                     "PHASE_ORDER_OR_MORPHOLOGY","TOO_FEW_CYCLES",PERIOD_REFUSAL))
ROLES=prior.ROLES


def _row(colon,sides,diagnostic=None):
    return {"profile":PROFILE,"matrix":"NOT_RUN","coverage_credit":"NONE","colon":colon,**sides,
            **({"port_diagnostic":diagnostic} if diagnostic is not None else {})}


def fallback():
    return _row({"comparison":"UNKNOWN",**dict.fromkeys(ROLES,MISSING)},
                {r:prior.refusal() for r in ROLES})


def fixed(row):
    keys={"profile","matrix","coverage_credit","colon",*ROLES}
    if (type(row) is not dict or (set(row)!=keys and set(row)!=keys|{"port_diagnostic"})
            or row["profile"]!=PROFILE or row["matrix"]!="NOT_RUN" or row["coverage_credit"]!="NONE"):
        return None
    sides={r:prior.side_row(r,row[r]) for r in ROLES}
    q=row["colon"]
    qkeys={"comparison",*ROLES}
    if (any(x is None for x in sides.values()) or type(q) is not dict
            or not qkeys<=set(q)<=qkeys|{"direction","period_refusals"}
            or type(q["comparison"]) is not str or q["comparison"] not in VERDICTS
            or any(type(q[r]) is not str or q[r] not in QUALITIES for r in ROLES)):
        return None
    # Scoped cadence quality follows a qualified, exited PC1162 role.
    # The older presence-only classifier may legitimately not vote.
    if (any(q[r]!=MISSING and (sides[r]["status"]!="OBSERVED" or sides[r]["stage"]!=SUCCESS)
            for r in ROLES)
            or (q["comparison"]!="UNKNOWN") != all(q[r]=="QUALIFIED" for r in ROLES)):
        return None
    if "direction" in q and (q["comparison"]!="DIFFERENT_IN_APERTURE"
                             or type(q["direction"]) is not str or q["direction"] not in DIRECTIONS):
        return None
    if "period_refusals" in q:
        refusals=q["period_refusals"]
        if (q["comparison"]!="UNKNOWN" or type(refusals) is not dict
                or not refusals or not set(refusals)<=set(ROLES)
                or any(q[r]!=PERIOD_REFUSAL or type(d) is not str or d not in PERIOD_DETAILS
                       for r,d in refusals.items())):
            return None
    detail=row.get("port_diagnostic")
    if "port_diagnostic" in row and (type(detail) is not str or detail not in COLON_PORT_FAILURES
            or q["comparison"]!="UNKNOWN" or q["port"]!=MISSING
            or sides["port"]["status"]!="OBSERVED" or sides["port"]["stage"]!=SUCCESS):
        return None
    return _row(dict(q),sides,detail)


def worker_row(sides,scope,session):
    if type(session) is not ColonSession:
        return fallback()
    proof=prior.worker_row(sides,scope)
    summary=session.summary()
    result=_row(summary["colon"],{r:proof[r] for r in ROLES},summary.get("port_diagnostic"))
    return fixed(result) or fallback()


def published(rc,path,read_report):
    if rc!=2:
        return None
    try:
        with path.open("rb") as report:
            return fixed(read_report(report))
    except (OSError,ValueError,TypeError,KeyError,AttributeError,RecursionError):
        return None
