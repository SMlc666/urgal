"""One source-pinned original-only plan, from PC536 to terminal PC718."""
from dataclasses import dataclass
import subprocess
import time

from opening_escape_stable import Acquired, Interval, NS_MS, Unobserved, valid
from opening_escape_x11 import record_scope
from opening_letter_route import Bracket, FRAME_MS, GAP_MS, MAX_HOLD_MS, State, wait_state
from opening_letter_x11 import actuate
import opening_story_clear as erase

BASE_PC = 536
TERMINAL_PC = 718
SCOPE_MS = 41_000
PREFIX_TO_TERMINAL_MS = 157_000
SUCCESS = "a01_prefix_through_718"


@dataclass(frozen=True)
class Erase:
    opcode_pc: int
    cursors: tuple[int, ...]
    area: tuple[int, int, int, int]

    @property
    def label(self):
        return f"last_letter_erase_{self.opcode_pc}"


@dataclass(frozen=True)
class Timer:
    opcode_pc: int
    duration_ms: int

    @property
    def parked_pc(self):
        return self.opcode_pc + 2


@dataclass(frozen=True)
class Step:
    old_wait: int
    new_wait: int
    text_cells: int
    clear: Erase | None = None
    timer: Timer | None = None

    @property
    def budget_ms(self):
        # 500 units per full-width cell at authored speed 60/100%.
        # 30 Hz logical ticks of 100 units; separate literal timer.
        return (self.text_cells * 500 + 2)//3 + (self.timer.duration_ms if self.timer else 0) + 1500


PLAN = (
    Step(536, 556, 6, Erase(536, (538,544,546,552,554), (58,120,580,144))),
    Step(556, 596, 55),
    Step(596, 626, 48),
    Step(626, 648, 16),
    Step(648, 668, 19, Erase(648, (650,656,658,664,666), (58,144,580,168))),
    Step(668, 688, 10),
    Step(688, 718, 5, timer=Timer(696, 2000)),
)
WAITS = (BASE_PC,) + tuple(step.new_wait for step in PLAN)
ERASES = {step.old_wait: step.clear for step in PLAN if step.clear}
TIMER = PLAN[-1].timer

FAILURES = frozenset((
    "last_letter_clock", "last_letter_wait_unobserved", "last_letter_skipped_wait",
    "last_letter_wait_lost", "last_letter_input_unverified", "last_letter_scope",
    "last_letter_timer_unobserved", "story_clear_old_ink_unobserved",
    "story_clear_timing_unverified", "story_clear_optical_unobserved",
))


def stamp_state(read):
    """Only exact source-pinned script/cursor/ownership from the native reader."""
    from native_story_trigger import _read_proof

    def classify(sid, pc, next_pc, kind, halted, pending):
        if sid != 1 or pc != next_pc or halted or pending:
            return None
        if kind == 1 and pc in WAITS:
            return ("wait", pc)
        for spec in ERASES.values():
            if pc in spec.cursors:
                return ("erase", spec.opcode_pc)
        # Authored 0x48 TIMER parks immediately before original PC698
        # newline. Require a cohort here, not a guessed native mode number.
        # This label attests a pinned cursor hold, not a native timer clock.
        if pc == TIMER.parked_pc:
            return ("timer", pc)
        return None

    return _read_proof(read, classify)


def _timer(sample, checkpoint, *, lower, limit, clock, sleep):
    """Two independent, ordered coherent PC698 samples ≥80ms apart; no input."""
    previous, first = lower, None
    while clock() < limit:
        checkpoint()
        frame = sample()
        span = frame.acquisition.interval
        if (not valid(span, FRAME_MS) or span.begin < previous or span.end > clock()
                or span.end > limit):
            raise Unobserved("last_letter_clock")
        if frame.before == frame.after == ("timer", TIMER.parked_pc):
            if first is None or span.begin-previous > GAP_MS*NS_MS:
                first = span.end
            elif span.begin-first >= 80*NS_MS:
                return
        else:
            first = None
        previous = span.end
        sleep(.025)
    raise Unobserved("last_letter_timer_unobserved")


def run(sample_wait, sample_erase, sample_timer, click, checkpoint, *, clock, sleep, outer_limit):
    """Continuation only for a verified same-owner prefix through PC536."""
    from opening_story_prefix import _cohort

    lower = clock()
    ceiling = min(outer_limit, lower + SCOPE_MS*NS_MS)
    expected = BASE_PC
    erases = {}
    try:
        for step in PLAN:
            wait_limit = min(ceiling, clock()+1600*NS_MS) if expected == BASE_PC else limit
            _cohort(sample_wait, expected, checkpoint, lower=lower, clock=clock, sleep=sleep,
                    limit=wait_limit, allowed=WAITS)

            def approve():
                frame = sample_wait()
                span = frame.acquisition.interval
                if (not wait_state(frame, expected, allowed=WAITS) or span.begin < lower
                        or span.end > clock() or clock() >= wait_limit):
                    raise Unobserved("last_letter_wait_lost")
                if step.clear:
                    erase.ink_mask(frame.acquisition.image, area=step.clear.area)
                return frame

            def capture_clear():
                return sample_erase(step.clear)

            before, (down, up), immediate = click(approve, **({"sample": capture_clear} if step.clear else {}))
            last = before.acquisition.interval
            if (not valid(down,FRAME_MS) or not valid(up,FRAME_MS)
                    or not last.end <= down.begin < down.end <= up.begin
                    or down.begin-last.end > GAP_MS*NS_MS
                    or up.end-down.begin > MAX_HOLD_MS*NS_MS or up.end > clock()
                    or up.end >= ceiling):
                raise Unobserved("last_letter_clock")
            limit = min(ceiling, up.end + step.budget_ms*NS_MS)
            lower = up.end
            if step.clear:
                erases[str(expected)] = erase.observe(before, down, up, immediate, capture_clear,
                    checkpoint, clock=clock, sleep=sleep, area=step.clear.area, label=step.clear.label, deadline_ns=limit)
            expected = step.new_wait
            if step.timer:
                _timer(sample_timer, checkpoint, lower=lower,
                       limit=min(limit, up.end+(step.timer.duration_ms+1000)*NS_MS),
                       clock=clock, sleep=sleep)
                lower = clock()
        _cohort(sample_wait, TERMINAL_PC, checkpoint, lower=lower, clock=clock, sleep=sleep,
                limit=limit, allowed=WAITS)
        if clock() >= limit:
            raise Unobserved("last_letter_clock")
        return {"status":"OBSERVED","stage":SUCCESS,"erases":erases,"timer_696":"parked_observed"}
    except (OSError, ValueError, subprocess.SubprocessError) as err:
        stages = {"story_prefix_wait_unobserved":"last_letter_wait_unobserved",
                  "story_prefix_skipped_wait":"last_letter_skipped_wait",
                  "story_prefix_capture_clock":"last_letter_clock"}
        stage = str(err) if isinstance(err, Unobserved) else ""
        stage = stages.get(stage,stage)
        if stage not in FAILURES:
            stage = "last_letter_input_unverified"
        return {"status":"NOT_RUN","stage":stage,"expected_pc":expected}


def capture(obs, run_root, game, process, xid, *, after_letter=None):
    """Use the existing validated original prefix before adding any gesture."""
    from opening_story_prefix import receipt
    outer = time.monotonic_ns() + PREFIX_TO_TERMINAL_MS*NS_MS

    def continuation(window, native, checkpoint):
        record_scope(window)

        def bracket(stamp, *, visual):
            lo = time.monotonic_ns()
            before = stamp()
            image = None
            if visual and before is not None:
                window.check()
                image = window.grab().convert("L")
                window.check()
            after = stamp()
            return Bracket(Acquired(Interval(lo,time.monotonic_ns()),image),before,after)

        def typed():
            return native.a01_last_letter_stamp()

        def wait():
            before = typed()
            if before is None or before[0] != "wait":
                return None
            geometry = native.novel_wait_geometry()
            if geometry is None or typed() != before:
                return None
            _, _, _, _, _, _, _, x, y, flags, _ = geometry
            return State(before[1],"wait",(x,y)) if all(flags) else None

        def clear(spec):
            return bracket(lambda: spec.label if typed() == ("erase",spec.opcode_pc) else None,
                           visual=True)

        def click(approve, **options):
            return actuate(window, approve, checkpoint, **options)

        result = run(lambda: bracket(wait, visual=True), clear, lambda: bracket(typed, visual=False),
                     click, checkpoint, clock=time.monotonic_ns, sleep=time.sleep, outer_limit=outer)
        record_scope(window)
        if after_letter is not None and result.get("status") == "OBSERVED" and result.get("stage") == SUCCESS:
            return after_letter(window, native, checkpoint)
        return result

    return receipt(obs, run_root, game, process, xid, clear=True, continue_route=continuation)


def published(rc, path, read_report):
    if rc != 2:
        return None
    try:
        with path.open("rb") as report:
            return validate_row(read_report(report))
    except (OSError, ValueError, TypeError, UnicodeError, RecursionError):
        return None


def validate_row(row):
    try:
        if type(row) is not dict:
            return None
        if row.get("status") == "OBSERVED" and set(row) == {"status","stage","erases","timer_696"}:
            proofs = row["erases"]
            if (row["stage"] == SUCCESS and row["timer_696"] == "parked_observed"
                    and type(proofs) is dict and set(proofs) == {"536","648"}
                    and all(erase.valid_receipt(v) for v in proofs.values())):
                return row
        elif row.get("status") == "NOT_RUN":
            if set(row) == {"status","stage","expected_pc"}:
                pc, stage = row["expected_pc"], row["stage"]
                if (type(pc) is int and pc in WAITS and type(stage) is str and stage in FAILURES
                        and (stage != "last_letter_timer_unobserved" or pc == TERMINAL_PC)
                        and (not stage.startswith("story_clear_") or pc in ERASES)):
                    return row
            from opening_story_prefix import validate_row
            return validate_row(row, clear=True)
    except (OSError, ValueError, TypeError, UnicodeError, RecursionError):
        pass
    return None
