"""Safe fixed status-only receipt for the explicit owned colon worker."""
import hosted_story_actor_pair as prior
from opening_a01_first_actor import SUCCESS
from opening_live_actor_cadence import ColonSession, MISSING, PROFILE

VERDICTS=frozenset(("UNKNOWN","COMPATIBLE_IN_APERTURE","DIFFERENT_IN_APERTURE"))
QUALITIES=frozenset(("QUALIFIED",MISSING,"CONTROL_CHANGED","CAPTURE_DENSITY",
                     "PHASE_ORDER_OR_MORPHOLOGY","TOO_FEW_CYCLES","NON_PERIODIC_OR_OUT_OF_RANGE"))
ROLES=prior.ROLES


def _row(colon,sides):
    return {"profile":PROFILE,"matrix":"NOT_RUN","coverage_credit":"NONE","colon":colon,**sides}


def fallback():
    return _row({"comparison":"UNKNOWN",**dict.fromkeys(ROLES,MISSING)},
                {r:prior.refusal() for r in ROLES})


def fixed(row):
    if (type(row) is not dict or set(row)!={"profile","matrix","coverage_credit","colon",*ROLES}
            or row["profile"]!=PROFILE or row["matrix"]!="NOT_RUN" or row["coverage_credit"]!="NONE"):
        return None
    sides={r:prior.side_row(r,row[r]) for r in ROLES}
    q=row["colon"]
    if (any(x is None for x in sides.values()) or type(q) is not dict
            or set(q)!={"comparison",*ROLES}
            or type(q["comparison"]) is not str or q["comparison"] not in VERDICTS
            or any(type(q[r]) is not str or q[r] not in QUALITIES for r in ROLES)):
        return None
    # Scoped cadence quality follows a qualified, exited PC1162 role.
    # The older presence-only classifier may legitimately not vote.
    if (any(q[r]!=MISSING and (sides[r]["status"]!="OBSERVED" or sides[r]["stage"]!=SUCCESS)
            for r in ROLES)
            or (q["comparison"]!="UNKNOWN") != all(q[r]=="QUALIFIED" for r in ROLES)):
        return None
    return _row({"comparison":q["comparison"],**{r:q[r] for r in ROLES}},sides)


def worker_row(sides,scope,session):
    if type(session) is not ColonSession:
        return fallback()
    proof=prior.worker_row(sides,scope)
    result=_row(session.summary()["colon"],{r:proof[r] for r in ROLES})
    return fixed(result) or fallback()


def published(rc,path,read_report):
    if rc!=2:
        return None
    try:
        with path.open("rb") as report:
            return fixed(read_report(report))
    except (OSError,ValueError,TypeError,KeyError,AttributeError,RecursionError):
        return None
