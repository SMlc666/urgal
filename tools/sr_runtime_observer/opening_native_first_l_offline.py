"""Offline SR01 native judge reconciliation. No native reader, sender or runner."""
from dataclasses import dataclass
from hashlib import sha256
from struct import unpack_from

from opening_escape_stable import Interval, NS_MS, Unobserved, valid
import opening_free_play_first_hit as optics

EXE_SHA = "2acc9a82f7b766919f6416f69665be12a43723286696c76fc9cb13be8b64337f"
CHART_SHA = "22f891771adf4bb13e0b8f2f1030ecb686d599579daa25b4e6c4ffeb7eabbb06"
ROW_COUNT = 252
NOTE_PCM = 869395
NEXT_PCM = 888294
L_DIK = 0x26
L_LANE = 6
PERFORM = 3
KEY_CALL = 0x4415CD
COMMIT_PC = 0x44198E
ROW_ACTIVE = 5
GREAT, GOOD, BAD = 3, 2, 1
MAX_CURSOR_STEP = 7056   # Conservative fixture admission, not wall-clock proof.
INPUT_BUDGET_MS = 55     # Stop on ambiguous chronology, not calibrated latency.


def verify_sources(exe, chart):
    """Check only provided private bytes. Neither runs code nor returns game content."""
    if (type(exe) is not bytes or type(chart) is not bytes
            or sha256(exe).hexdigest() != EXE_SHA or sha256(chart).hexdigest() != CHART_SHA):
        raise Unobserved("first_l_source")
    data = 0x17BA00-0x57D000
    lanes = tuple(unpack_from("<i",exe,data+0x57DC7C+scan*4)[0] for scan in (0x25,L_DIK,0x27))
    ascii_o = exe[data+0x57DC24+ord("o")]
    ascii_l = exe[data+0x57DC24+ord("l")]
    rows = [line.strip() for line in chart.splitlines() if line.strip() and not line.lstrip().startswith(b"#")]
    metadata = [line.split(b",",4)[:4] for line in rows[:2]]
    if (lanes != (5,L_LANE,7) or (ascii_o%10,ascii_l) != (L_LANE,L_LANE)
            or ascii_o != 16 or len(rows) != ROW_COUNT or
            [(int(row[0]),row[2].strip() == b"@",row[3].strip().lower()) for row in metadata] !=
            [(NOTE_PCM,False,b"o"),(NEXT_PCM,False,b"i")]):
        raise Unobserved("first_l_source")


@dataclass(frozen=True)
class Scope:
    """Opaque identity tokens from an external trace; not a process handle."""
    process: int
    window: int
    thread: int
    epoch: int
    unit: int
    chart: int


@dataclass(frozen=True)
class Row:
    pcm: int
    lane: int
    keysound: int
    auto: int
    draw: int


@dataclass(frozen=True)
class Snapshot:
    interval: Interval
    owner: Scope
    stage: int
    manual_flag: int  # Native +0x225: zero enables manual, 1 is automatic.
    rank: int
    count: int
    previous_pcm: int
    score: int
    gauge: int
    streak: int
    first: Row
    next: Row


@dataclass(frozen=True)
class InputPair:
    owner: Scope
    scan: int
    down: Interval
    up: Interval


@dataclass(frozen=True)
class Candidate:
    state: Snapshot
    pc: int
    scan: int
    data: int
    lane: int
    slot: int
    tier: int
    # At the outer 441200 callback this is the pre-score EBP-0x30
    # cursor. +BF0 has not yet been replaced by 44181C.
    current_pcm: int


@dataclass(frozen=True)
class Commit:
    state: Snapshot
    pc: int
    candidate_left: int


@dataclass(frozen=True)
class Result:
    diagnostic: str
    judgment: str
    score: int
    visual: str


def distance(previous, current, pcm=NOTE_PCM):
    if not all(type(x) is int and 1 <= x <= 0x7fffffff for x in (previous,current,pcm)) or previous > current:
        raise Unobserved("first_l_native_cursor")
    if pcm <= previous:
        return previous-pcm+1
    if pcm > current:
        return pcm-current
    return 0


def tier(previous,current):
    delta = distance(previous,current)
    return GREAT if delta <= 1764 else GOOD if delta <= 7056 else BAD if delta <= 14112 else 0


def _integer(x, minimum, maximum):
    return type(x) is int and minimum <= x <= maximum


def _owner(value):
    if (type(value) is not Scope or
            not all(_integer(v,1,0x7fffffff) for v in
                    (value.process,value.window,value.thread,value.epoch,value.unit,value.chart))):
        raise Unobserved("first_l_owner")
    return value


def _snapshot(row, owner):
    if type(row) is not Snapshot or _owner(row.owner) != owner or not valid(row.interval,INPUT_BUDGET_MS):
        raise Unobserved("first_l_owner")
    controls=(row.stage,row.manual_flag,row.rank,row.count,row.score,row.gauge,row.streak)
    if not all(_integer(v,0,0x7fffffff) for v in controls):
        raise Unobserved("first_l_stage")
    if (row.stage,row.manual_flag,row.rank,row.count) != (PERFORM,0,0,ROW_COUNT):
        raise Unobserved("first_l_stage")
    if not _integer(row.previous_pcm,NOTE_PCM-2*MAX_CURSOR_STEP,NOTE_PCM+2*MAX_CURSOR_STEP):
        raise Unobserved("first_l_native_cursor")
    for note, pcm, lane in ((row.first,NOTE_PCM,L_LANE),(row.next,NEXT_PCM,5)):
        if (type(note) is not Row or not _integer(note.keysound,0,1023)
                or not all(_integer(v,0,0x7fffffff) for v in (note.pcm,note.lane,note.auto,note.draw))
                or (note.pcm,note.lane,note.auto) != (pcm,lane,0)):
            raise Unobserved("first_l_row")


def _after(a,b):
    if not 0 <= b.begin-a.end <= INPUT_BUDGET_MS*NS_MS:
        raise Unobserved("first_l_interval")


def native_judgment(before, inputs, pick, done):
    """Reconcile generated snapshots only; cannot authenticate native capture provenance."""
    if type(before) is not Snapshot or type(pick) is not Candidate or type(done) is not Commit:
        raise Unobserved("first_l_receipt")
    owner = _owner(before.owner)
    for row in (before,pick.state,done.state):
        _snapshot(row,owner)
    if type(inputs) not in (tuple,list) or len(inputs) != 1 or type(inputs[0]) is not InputPair:
        raise Unobserved("first_l_input")
    key = inputs[0]
    if (_owner(key.owner) != owner or type(key.scan) is not int or key.scan != L_DIK
            or not valid(key.down,INPUT_BUDGET_MS) or not valid(key.up,INPUT_BUDGET_MS)
            or not key.down.end <= key.up.begin or key.up.end-key.down.begin > 150*NS_MS):
        raise Unobserved("first_l_input")
    _after(before.interval,key.down)
    _after(key.down,pick.state.interval)
    _after(pick.state.interval,done.state.interval)
    # This diagnostic admits the buffered DirectInput high-bit path only.
    if (not all(type(v) is int for v in (pick.pc,pick.scan,pick.data,pick.lane,pick.slot,pick.tier,done.pc,done.candidate_left))
            or pick.pc != KEY_CALL or pick.scan != L_DIK or not 0x80 <= pick.data <= 0xff
            or (pick.lane,pick.slot) != (L_LANE,0) or done.pc != COMMIT_PC):
        raise Unobserved("first_l_native_dispatch")
    if (not _integer(pick.current_pcm,pick.state.previous_pcm,pick.state.previous_pcm+MAX_CURSOR_STEP)
            or before.previous_pcm > pick.state.previous_pcm or done.state.previous_pcm != pick.state.previous_pcm):
        raise Unobserved("first_l_native_cursor")
    judged = tier(pick.state.previous_pcm,pick.current_pcm)
    if judged not in (GREAT,GOOD) or pick.tier != judged:
        raise Unobserved("first_l_native_tier")
    if (any((s.score,s.gauge,s.streak,s.first.draw,s.next.draw) != (0,20,0,0,0) for s in (before,pick.state))
            or pick.state.first != before.first or done.state.next != pick.state.next
            or before.next != pick.state.next or done.state.first.keysound != before.first.keysound):
        raise Unobserved("first_l_native_baseline")
    score,gauge,streak = (35,21,1) if judged == GREAT else (8,20,0)
    if (done.state.score,done.state.gauge,done.state.streak,done.state.first.draw,done.candidate_left) != (
            score,gauge,streak,ROW_ACTIVE,-1):
        raise Unobserved("first_l_native_commit")
    return ("great" if judged == GREAT else "good"),score


def reconcile(refs, before, inputs, pick, done, entry, approach, frames):
    """Keep native award and independent score/bounce optics separate."""
    judgment,score = native_judgment(before,inputs,pick,done)
    visible = optics.measure(refs,entry,approach,inputs[0].down,frames)
    if visible.score != score:
        raise Unobserved("first_l_optical_score")
    awarded = next((shot.interval for shot in frames if refs.observe(shot.image)[0] == score),None)
    if (awarded is None or not 0 <= before.interval.begin-approach[-1].interval.end <= INPUT_BUDGET_MS*NS_MS
            or not 0 <= awarded.begin-done.state.interval.end <= INPUT_BUDGET_MS*NS_MS):
        raise Unobserved("first_l_optical_order")
    return Result("offline_fixture_consistent",judgment,score,visible.visual)
