"""Matched NoSync desktop A01 PC444 sidecar, not gameplay parity or scanout."""
import os
import re
import stat
import subprocess
import time

import opening_pair
from native_story_trigger import EXTENDED_WAITS
from opening_escape_stable import Acquired, Interval, NS_MS, Unobserved
from opening_escape_x11 import record_scope
from opening_first_route import OwnedOpeningWindow, opening_refs
from opening_letter_route import Bracket, GAP_MS, INTERLUDE, State, TARGET
from opening_letter_x11 import actuate, actuate_story_clear_hold, TIMING_STAGE, valid_timing_reason
from opening_story_clear import HELD_STAGE, LABEL, valid_held_reason, valid_receipt
from opening_story_prefix import OTHER_REFUSALS, STEP_REFUSALS, _run, receipt
from option_pair import Window

NONCE_ENV = "SR_OPENING_CLEAR_PAIR_NONCE"
STAGE = "a01_pc444_erase"
ROLES = ("original", "port")


class Projection:
    """Private fixed port state (not proof of visible pixels)."""
    def __init__(self, path, nonce, *, wall=time.time_ns):
        if not re.fullmatch("[0-9a-f]{32}", nonce):
            raise ValueError("invalid clear nonce")
        self.path = path
        self.nonce = nonce.encode("ascii")
        self.wall = wall
        self.previous = 0
        self.previous_raw = b""
        self.wait_444 = 0
        self.max_age_ns = GAP_MS*NS_MS
        self.strict_file = False
        self.previous_mtime = None

    def _payload(self, *, audit=None, distinguish_unlinked=False):
        def refuse(kind):
            if audit is not None:
                audit(kind)
            return None

        try:
            fd = os.open(self.path, os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC | os.O_NONBLOCK)
            with os.fdopen(fd, "rb") as stream:
                node = os.fstat(stream.fileno())
                if (not stat.S_ISREG(node.st_mode) or node.st_uid != os.getuid()
                        or not 1 <= node.st_size <= 80
                        or (self.strict_file and node.st_mode & 0o077)):
                    return refuse("file_rejected")
                if self.strict_file and node.st_nlink != 1:
                    # A held former inode may already be unlinked by rename.
                    # Keep rejecting it; only the actor sampler names it.
                    return refuse("unlinked_inode" if distinguish_unlinked and node.st_nlink == 0 else "file_rejected")
                raw = stream.read(81)
            if len(raw) != node.st_size:
                return refuse("file_rejected")
            age = self.wall()-node.st_mtime_ns
            if not 0 <= age <= self.max_age_ns:
                return refuse("future" if age < 0 else "stale")
        except FileNotFoundError:
            return refuse("missing")
        except OSError:
            return refuse("read_error")
        parts = raw.split(b" ", 2)
        if (len(parts) != 3 or parts[0] != self.nonce
                or not re.fullmatch(rb"[1-9][0-9]{0,9}", parts[1])):
            return refuse("protocol")
        seq = int(parts[1])
        if seq < self.previous or (seq == self.previous and (
                self.previous_raw != raw or (self.strict_file and self.previous_mtime != node.st_mtime_ns))):
            return refuse("sequence")
        self.previous = seq
        self.previous_raw = raw
        self.previous_mtime = node.st_mtime_ns
        return seq, parts[2]

    def read(self, clear=False, *, mixed=False):
        token = self._payload()
        if token is None:
            return None
        return self._decode(*token, clear=clear, mixed=mixed)

    def _decode(self, seq, payload, *, clear=False, mixed=False):
        if clear:
            if self.wait_444 and seq > self.wait_444 and payload == b"clear":
                return LABEL
            if not mixed:
                return None
        if payload == b"interlude":
            return State(INTERLUDE, "interlude")
        row = re.fullmatch(rb"wait ([0-9]{3}) ([0-9]{2,3}) ([0-9]{2,3})", payload)
        if row:
            pc, x, y = map(int, row.groups())
            if pc in EXTENDED_WAITS and pc != INTERLUDE:
                if pc == 444:
                    self.wait_444 = seq
                return State(pc, "wait", (x, y))
        return None


def capture(obs, run, game, role, process, xid, *, nonce=None, long_hold=False):
    if role == "original" and nonce is None:
        return receipt(obs, run, game, process, xid, clear=True, stop_at_clear=True, long_hold=long_hold)
    if role != "port" or nonce is None:
        raise ValueError("invalid PC444 role")
    stage = "story_prefix_opening"
    try:
        refs = opening_refs(run/"pair")
        opening_pair.inspect(run/"pair"/"opening"/role, role, refs, manifest_version=2,
                             analyze=lambda captured, refs: opening_pair.measure(captured, refs, first_wait_only=True))
        stage = "story_prefix_live_scope"
        window = OwnedOpeningWindow(os.environ["DISPLAY"], int(xid), 24, role, process.pid, exact_focus=True)
        projection = Projection(run/"port"/"letter-state", nonce)
        record_scope(window)
        Window.command(window, "mousemove", *map(str, TARGET))
        record_scope(window)

        def sample(clear=False, *, mixed=False):
            lo = time.monotonic_ns()
            before = projection.read(clear, mixed=mixed)
            image = None
            if before is not None:
                window.check()
                mode = "RGB" if before == State(INTERLUDE, "interlude") else "L"
                image = window.grab().convert(mode)
                window.check()
            after = projection.read(clear, mixed=mixed)
            return Bracket(Acquired(Interval(lo, time.monotonic_ns()), image), before, after)

        def click(approve, **options):
            return actuate(window, approve, obs.STOP.checkpoint, **options)

        def hold_click(approve):
            return actuate_story_clear_hold(window, approve, obs.STOP.checkpoint,
                                            lambda: sample(True, mixed=True))

        from opening_story_prefix import PrefixRefusal
        try:
            result = _run(sample, click, obs.STOP.checkpoint, clock=time.monotonic_ns,
                          sleep=time.sleep, clear_sample=lambda: sample(True), stop_at_clear=True,
                          hold_click=hold_click if long_hold else None)
        except PrefixRefusal as exc:
            row = {"status": "NOT_RUN", "stage": str(exc), "expected_pc": exc.expected_pc}
            if exc.held_reason is not None:
                row["held_reason"] = exc.held_reason
            if exc.timing_reason is not None:
                row["timing_reason"] = exc.timing_reason
            return row
        record_scope(window)
        return result
    except (OSError, ValueError, RuntimeError, KeyError, TypeError, IndexError, subprocess.SubprocessError):
        return {"status": "NOT_RUN", "stage": stage}


def valid_side(row, *, long_hold=False):
    if type(row) is not dict:
        return False
    if set(row) == {"status", "stage", "erase"}:
        return row["status"] == "OBSERVED" and row["stage"] == STAGE and valid_receipt(row["erase"], long_hold=long_hold)
    if row.get("status") != "NOT_RUN" or type(row.get("stage")) is not str:
        return False
    if set(row) == {"status", "stage"}:
        return row["stage"] in OTHER_REFUSALS
    if row["stage"] == HELD_STAGE:
        return (long_hold and set(row) == {"status", "stage", "expected_pc", "held_reason"}
                and type(row["expected_pc"]) is int and row["expected_pc"] == 444
                and valid_held_reason(row["held_reason"]))
    if "timing_reason" in row:
        return (long_hold and set(row) == {"status", "stage", "expected_pc", "timing_reason"}
                and row["stage"] == TIMING_STAGE
                and type(row["expected_pc"]) is int and row["expected_pc"] == 444
                and valid_timing_reason(row["timing_reason"]))
    if set(row) in ({"status", "stage", "expected_pc"}, {"status", "stage", "expected_pc", "pc272_probe"}):
        pc = row["expected_pc"]
        stage = row["stage"]
        if type(pc) is not int or pc not in EXTENDED_WAITS or stage not in STEP_REFUSALS:
            return False
        if stage.startswith("story_clear_") and pc != 444:
            return False
        if "pc272_probe" in row:
            from opening_story_prefix import valid_probe_272
            return pc == 272 and stage == "story_prefix_wait_unobserved" and valid_probe_272(row["pc272_probe"])
        return True
    return False


def paired(sides, *, long_hold=False):
    if type(sides) is not dict or set(sides) != set(ROLES) or not all(valid_side(sides[r], long_hold=long_hold) for r in ROLES):
        raise ValueError("invalid clear sides")
    out = {"status": "NOT_RUN", "stage": STAGE, **sides}
    if long_hold:
        out["intervention"] = "hold_button1_220ms"
    if all(sides[r]["status"] == "OBSERVED" for r in ROLES):
        out["status"] = "OBSERVED"
        for edge in ("down", "up"):
            key = f"first_sample_from_{edge}_ms"
            a, b = (sides[r]["erase"][key] for r in ROLES)
            out[f"{edge}_sample_order"] = ("original_earlier" if a[1] < b[0]
                                          else "port_earlier" if b[1] < a[0] else "overlap")
    return out


def published(rc, path, read_report, *, long_hold=False):
    if rc != 2:
        return None
    try:
        with path.open("rb") as f:
            row = read_report(f)
        if row == paired({r: row[r] for r in ROLES}, long_hold=long_hold):
            return row
    except (OSError, ValueError, TypeError, KeyError, UnicodeError, RecursionError):
        pass
    return None
