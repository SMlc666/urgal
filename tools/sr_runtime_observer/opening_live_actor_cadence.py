"""One-shot private colon evidence; not an acquisition launcher or a mode."""

from contextlib import contextmanager
from dataclasses import dataclass
from math import ceil
import time

from opening_a01_first_actor import SUCCESS
from opening_actor_cadence import MAX_QUANTUM_NS, MODE, OwnedTake, _admit, _band_with_detail, band_comparison
from opening_actor_effects import MS, Take
from opening_escape_stable import valid
from opening_native_actor_passive import Endpoint


ROLES=("original","port")
PROFILE="a01_colon_sample_cadence_v1"
EXPIRE=540_000*MS
# No role timestamps, images, script values or period bounds in summaries.
MISSING="UNVERIFIED_LEASE"


class _Role:
    def __init__(self, pair, role):
        self.pair=pair
        self.role=role
        self.scope=object()
        self.ticket=None
        self.route=None
        self.accepted=False
        self.recorder_closed=False
        self.failure=None
        self.result=(MISSING,None,None)


@dataclass(frozen=True)
class _Ticket:
    role: _Role
    anchor: Endpoint


class ColonSession:
    """One admitted NoSync/Normal worker; never store raw Take across roles."""
    def __init__(self, *, mode, clock=time.monotonic_ns, quantum_ns=None):
        self._clock=clock
        self._opened=clock()
        # Production default is the local monotonic API resolution. If a
        # custom producer clock is provided its uncertainty must be supplied.
        if quantum_ns is None and clock is time.monotonic_ns:
            quantum_ns=ceil(time.get_clock_info("monotonic").resolution*1_000_000_000)
        self._quantum=quantum_ns if type(quantum_ns) is int and 0<=quantum_ns<=MAX_QUANTUM_NS else None
        self._mode=mode
        self._scope=object()
        self._seen=set()
        self._active=None
        self._pending=None
        self._rows={}
        self._port_failure=None
        self._order=0

    def _fresh(self):
        return self._mode==MODE and self._quantum is not None and 0<=self._clock()-self._opened<EXPIRE

    @contextmanager
    def role(self, role):
        if (not self._fresh() or self._active is not None or self._pending is not None
                or self._order>=len(ROLES) or ROLES[self._order]!=role):
            raise ValueError("invalid colon role")
        slot=_Role(self,role)
        self._active=slot
        self._order+=1
        try:
            yield slot
            if self._fresh():
                self._pending=slot
        finally:
            self._active=None
            slot.ticket=None
            if self._pending is not slot:
                slot.result,slot.route,slot.failure=(MISSING,None,None),None,None

    def complete(self, slot, route, *, exited):
        """Trusted caller only after the independently owned role exited."""
        if type(slot) is not _Role or slot is not self._pending:
            return False
        self._pending=None  # Never retry or adopt an earlier role receipt.
        result=slot.result if slot.recorder_closed else (MISSING,None,None)
        owned_route,failure=slot.route,slot.failure
        slot.result,slot.route,slot.failure=(MISSING,None,None),None,None
        if (exited is not True or route is not owned_route or not self._fresh()
                or type(route) is not dict or set(route)!={"status","stage","effects"}
                or route["status"]!="OBSERVED" or route["stage"]!=SUCCESS):
            return False
        if slot.role=="original":
            from hosted_story_actor_motion import validate
        else:
            from opening_port_actor_passive import validate
        if validate(route["effects"]) is None:
            return False
        self._rows[slot.role]=result
        if slot.role=="port" and result[0]==MISSING:
            self._port_failure=failure
        return True

    def summary(self):
        rows=self._rows if self._fresh() and self._active is None and self._pending is None else {}
        a,b=(rows.get(r,(MISSING,None,None)) for r in ROLES)
        result,direction=band_comparison(a[1],b[1])
        colon={"comparison":result,"original":a[0],"port":b[0]}
        if direction is not None:
            colon["direction"]=direction
        refusals={role:x[2] for role,x in zip(ROLES,(a,b)) if x[2] is not None}
        if refusals:
            colon["period_refusals"]=refusals
        return {"profile":PROFILE,"colon":colon,
                **({"port_diagnostic":self._port_failure} if rows and self._port_failure is not None else {})}


def _bind(slot, endpoint, role, clock):
    """Only the existing passive collector calls this on its fresh anchor."""
    if (type(slot) is not _Role or slot.pair._active is not slot or slot.role!=role
            or slot.ticket is not None or slot.accepted or clock is not slot.pair._clock
            or type(endpoint) is not Endpoint or type(endpoint.scope) is not object
            or endpoint.scope in slot.pair._seen or not valid(endpoint.interval,55)
            or not 0<=clock()-endpoint.interval.end<=80*MS or not slot.pair._fresh()):
        return None
    slot.pair._seen.add(endpoint.scope)
    slot.ticket=_Ticket(slot,endpoint)
    return slot.ticket


def _verified(ticket, endpoint, take, verify_exact):
    """Reduce the exact newly minted Take in the post-verification callback."""
    if type(ticket) is not _Ticket:
        return
    slot=ticket.role
    if (slot.pair._active is not slot or slot.ticket is not ticket or ticket.anchor is not endpoint
            or slot.accepted or not slot.pair._fresh()):
        return
    slot.accepted=True
    if type(take) is not Take or not callable(verify_exact) or verify_exact(take) is not True:
        return
    wrap=OwnedTake(slot.pair._scope,slot.scope,take,MODE,slot.pair._quantum)
    refusal=_admit(wrap,slot.role,slot.pair._scope,lambda candidate:candidate is wrap)
    if refusal is None:
        slot.result=_band_with_detail(wrap,"colon")
    else:
        slot.result=(refusal,None,None)

def _after_recorder(slot):
    # Only the two fixed receiver adapters call this after verified END
    # and successful recorder destruction. A band alone cannot bind a row.
    if (type(slot) is _Role and slot.pair._active is slot and slot.accepted
            and slot.pair._fresh()):
        slot.recorder_closed=True


def _port_failure(slot, detail):
    from opening_a01_actor_tail_diagnostic import COLON_PORT_FAILURES
    if (type(slot) is _Role and slot.role=="port" and slot.pair._active is slot
            and slot.route is None and slot.failure is None
            and type(detail) is str and detail in COLON_PORT_FAILURES):
        slot.failure=detail


def _route(slot, row):
    # Called only at the outward return of the original/port route wrapper.
    # Accepting a reconstructed equivalent JSON row cannot seal the arm.
    if (type(slot) is _Role and slot.pair._active is slot
            and slot.route is None and slot.pair._fresh()):
        slot.route=row
