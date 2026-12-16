"""Bounded scoped Japanese desktop room endpoints, not parity verdicts."""

import subprocess
import time

import opening_a01_room_handoff as room
import opening_a01_room_ordinary as ordinary
from opening_escape_stable import Acquired, Interval, NS_MS, Unobserved
from opening_escape_x11 import record_scope
from opening_letter_route import Bracket

ROLES = ("original", "port")
STAGE = "a01_room_wait_790_pair"
ORDINARY_STAGE = "a01_ordinary_through_956_pair"
SIDE_SUCCESS = {"status": "OBSERVED", "stage": room.SUCCESS}
ORDINARY_SUCCESS = {"status": "OBSERVED", "stage": ordinary.SUCCESS}
HANDOFF_REFUSALS = frozenset({
    "room_pair_role_startup", "room_pair_role_scope", "room_pair_opening_prefix",
    "room_pair_restore_before_port",
})
PARKED_REFUSALS = frozenset(ordinary.RANK) | frozenset({"ordinary_capture_clock", "ordinary_skipped_wait"})


class RoleRefusal(ValueError):
    """Fixed role prerequisite; never forward arbitrary exception text."""

    def __init__(self, stage):
        if stage not in HANDOFF_REFUSALS:
            raise ValueError("invalid room pair prerequisite")
        super().__init__(stage)


def capture_original(obs, run, game, process, xid, *, through_956=False):
    if type(through_956) is not bool:
        raise ValueError("invalid ordinary pair endpoint")
    if through_956:
        # Same virtual receiver and native code/optical leases as the
        # established original-only bounded route. No ENV continuation.
        return ordinary.capture(obs, run, game, process, xid)

    def confirm(window, native, checkpoint):
        def stamp():
            pc = native.a01_ordinary_room_stamp()
            if pc is None:
                return None
            geometry = native.novel_wait_geometry()
            if geometry is None or native.a01_ordinary_room_stamp() != pc:
                return None
            return pc if not all(geometry[-2][:2]) else None

        def acquire():
            lo = time.monotonic_ns()
            before = stamp()
            image = None
            if before is not None:
                window.check()
                image = window.grab().convert("RGB")
                window.check()
            after = stamp()
            return Bracket(Acquired(Interval(lo, time.monotonic_ns()), image), before, after)

        try:
            record_scope(window)
            start = time.monotonic_ns()
            ordinary._settle(acquire, room.ROOM_PC, checkpoint, outgoing=None, lower=start,
                             limit=start + 1600*NS_MS, clock=time.monotonic_ns, sleep=time.sleep)
            record_scope(window)
        except Unobserved as err:
            if str(err) in PARKED_REFUSALS:
                return {"status": "NOT_RUN", "stage": str(err), "expected_pc": room.ROOM_PC}
            return {"status": "NOT_RUN", "stage": "room_scope"}
        except (OSError, ValueError, subprocess.SubprocessError):
            return {"status": "NOT_RUN", "stage": "room_scope"}
        return dict(SIDE_SUCCESS)

    return room.capture(obs, run, game, process, xid, after_room=confirm)


def valid_side(row, role, *, through_956=False):
    if role not in ROLES or type(row) is not dict:
        return False
    if row == (ORDINARY_SUCCESS if through_956 else SIDE_SUCCESS):
        return True
    if row.get("status") != "NOT_RUN" or type(row.get("stage")) is not str:
        return False
    if set(row) == {"status", "stage"} and (row["stage"] in HANDOFF_REFUSALS or row["stage"] == "ordinary_scope"):
        return row["stage"] != "room_pair_restore_before_port" or role == "port"
    if (set(row) == {"status", "stage", "expected_pc"} and type(row["expected_pc"]) is int
            and row["expected_pc"] == room.ROOM_PC and row["stage"] in PARKED_REFUSALS):
        return True
    return (ordinary.validate_row(row) if through_956 else room.validate_row(row)) is not None


def paired(sides, *, through_956=False):
    if (type(through_956) is not bool or type(sides) is not dict or set(sides) != set(ROLES)
            or not all(valid_side(sides[role], role, through_956=through_956) for role in ROLES)):
        raise ValueError("invalid room pair roles")
    success = ORDINARY_SUCCESS if through_956 else SIDE_SUCCESS
    observed = all(sides[role] == success for role in ROLES)
    return {"status": "OBSERVED" if observed else "NOT_RUN",
            "stage": ORDINARY_STAGE if through_956 else STAGE,
            **{role: sides[role] for role in ROLES}}


def published(rc, path, read_report, *, through_956=False):
    if rc != 2:
        return None
    try:
        with path.open("rb") as report:
            row = read_report(report)
        if row == paired({role: row[role] for role in ROLES}, through_956=through_956):
            return row
    except (OSError, ValueError, TypeError, KeyError, UnicodeError, RecursionError):
        pass
    return None
