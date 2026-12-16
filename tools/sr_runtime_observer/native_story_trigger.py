"""Read-only source-derived story landmarks for the existing owned PE32 reader.

Only call with the already authenticated, owned Wine PE32 VM reader.
This reads script code, not strings, never returns addresses or bytes,
and does not launch a game or prove a rendered / active rhythm session.
"""
from dataclasses import dataclass
import hashlib
import struct

from native_opening_calibration import (
    AVG_CLASS_REF, AVG_READY, AVG_SLOT, AVG_SLOT_REF, AVG_VTABLE,
    PE_BASE, PE_END, SNAP,
)

CODE_PIN = {
    1: (b"a01\0", 3584, bytes.fromhex("b7bb83e1e9d5fe18e63e60aa498d54e0644ed0c0a34df29bf9a0697d0144c7f8")),
    2: (b"a02\0", 20928, bytes.fromhex("6e6684bb3e9357ed2bf435ce797cacb47007923e518622300d91e972e4533afb")),
}
STATE = {
    (1, 134, 1, 0): "a01_start_wait",
    (1, 3544, 1, 0): "a01_terminal_wait",
    (2, 3486, 1, 0): "a02_first_wait",
    (2, 7314, 4, 1): "a02_sr17_handoff",
}
PREFIX_WAITS = (134, 174, 210, 230, 272, 302, 322, 342)
PREFIX_LABELS = {pc: "a01_start_wait" if pc == 134 else f"a01_wait_{pc}" for pc in PREFIX_WAITS}
STATE.update({(1, pc, 1, 0): label for pc, label in PREFIX_LABELS.items()})
EXTENDED_WAITS = PREFIX_WAITS + (372, 402, 424, 444)
EXTENDED_LABELS = {**PREFIX_LABELS, **{pc: f"a01_wait_{pc}" for pc in EXTENDED_WAITS[len(PREFIX_WAITS):]}}
CLEAR_WAITS = EXTENDED_WAITS + (484, 504, 536)
CLEAR_LABELS = {**EXTENDED_LABELS, **{pc: f"a01_wait_{pc}" for pc in CLEAR_WAITS[len(EXTENDED_WAITS):]}}
EXTENSION_STATE = {(1, pc, 1, 0): EXTENDED_LABELS[pc] for pc in EXTENDED_WAITS[len(PREFIX_WAITS):]}
CLEAR_STATE = {(1, pc, 1, 0): CLEAR_LABELS[pc] for pc in CLEAR_WAITS[len(EXTENDED_WAITS):]}
BUILD_CRC = 0x306b85e3
OPERAND = 0x5ee874


def _heap(pointer, size):
    return (pointer % 4 == 0 and 0x10000 <= pointer <= 0x80000000-size
            and (pointer+size <= PE_BASE or pointer >= PE_END))


@dataclass(frozen=True)
class ActorTimer:
    """Live countdown for one in-memory PC1072 bracket; never publish it."""
    remaining: int


def _read_proof(read, classify, *, a01_actor_timer=False, with_identity=False):
    """Return only a fixed classifier label (or the specific private PC1072 timer)."""
    def exact(addr, n):
        data = read(addr, n)
        if type(data) is not bytes or len(data) != n:
            raise ValueError("unreadable story candidate")
        return data

    def v(addr):
        return struct.unpack("<I",exact(addr,4))[0]

    def snapshot():
        if v(AVG_SLOT_REF) != AVG_SLOT or v(AVG_CLASS_REF) != AVG_VTABLE:
            return None
        kind = exact(SNAP,1)[0]
        alias = exact(SNAP+0x95c,4)
        sid, crc, pc, halted, pending = struct.unpack("<IIiBB",exact(SNAP+0xda4,14))
        if sid not in CODE_PIN or crc != BUILD_CRC or alias != CODE_PIN[sid][0]:
            return None
        actor_timer = a01_actor_timer and (sid,pc) == (1,1072)
        avg_span = 0xb0 if actor_timer else 0x6c
        avg = v(AVG_SLOT)
        if not _heap(avg,avg_span) or v(avg) != AVG_VTABLE or exact(avg+AVG_READY,1) != b"\1":
            return None
        vm = v(avg+0x68)
        if not _heap(vm,0x6c) or vm == avg:
            return None
        sid2 = v(vm+0x20)
        crc2 = v(vm+0x30)
        size = v(vm+0x44)
        code = v(vm+0x58)
        next_pc = v(vm+0x68)
        if (sid2, crc2, size) != (sid,crc,CODE_PIN[sid][1]) or not _heap(code,size):
            return None
        label = classify(sid, pc, next_pc, kind, halted, pending)
        if label is None or (label == "a02_sr17_handoff" and v(OPERAND) != 217):
            return None
        # The code lease cannot alias either sampled object.
        if (code < avg+avg_span and avg < code+size or code < vm+0x6c and vm < code+size):
            return None
        if actor_timer:
            # 424A47 clears the save snapshot kind. The timer handler
            # 4262B2 enters TAVG live mode 2 (4352D5), and 435FC7
            # consumes this 45-tick countdown, not the SNAP kind.
            if (kind != 0 or pc != next_pc or halted or pending
                    or (avg < vm+0x6c and vm < avg+avg_span)
                    or exact(avg+0x55,1) != b"\x02"):
                return None
            remaining, = struct.unpack("<i",exact(avg+0xac,4))
            if not 0 <= remaining <= 45:
                return None
            label = ActorTimer(remaining)
        return label,sid,avg,vm,code,size,pc,next_pc,kind,halted,pending

    try:
        first = snapshot()
        if first is None:
            return None
        label,sid,_,_,code,size,*_ = first
        if hashlib.sha256(exact(code,size)).digest() != CODE_PIN[sid][2]:
            return None
        second = snapshot()
        if type(label) is ActorTimer:
            # All stable identity/mode/pin fields still match even if a
            # logical delivery decrements the bounded counter while hashing.
            return (second[0] if second is not None and type(second[0]) is ActorTimer
                    and second[1:] == first[1:] and second[0].remaining <= label.remaining else None)
        if second != first:
            return None
        return (label,first[1:6]) if with_identity else label
    except (OSError, ValueError, struct.error):
        return None


def story_state(read, *, extend=False, clear=False):
    """No best-effort coercions: return a fixed accepted landmark, or None."""
    def classify(sid, pc, next_pc, kind, halted, pending):
        if pc == next_pc and not halted:
            stamp = (sid,pc,kind,pending)
            return (STATE.get(stamp) or (EXTENSION_STATE.get(stamp) if extend or clear else None)
                    or (CLEAR_STATE.get(stamp) if clear else None))
        return None

    return _read_proof(read, classify)


def inspect_272(read):
    """Diagnostic only; categorizes pinned script state without exporting a cursor."""
    def classify(sid, pc, next_pc, kind, halted, pending):
        if sid != 1:
            return None
        if pc != next_pc:
            return "vm_cursors_disagree"
        if halted:
            return "vm_halted"
        if pc == 230:
            return "previous_click_wait" if (kind,pending) == (1,0) else "previous_other_mode"
        if 230 < pc < 272:
            # Cursor after an authored TEXT command, not proof a glyph drew.
            return {250: "after_text_248", 260: "after_text_258",
                    270: "after_text_268"}.get(pc, "between_waits")
        if pc == 272:
            return "target_wait" if (kind,pending) == (1,0) else "target_other_mode"
        if 272 < pc <= 342:
            return "later_cursor"
        return "other_cursor"

    return _read_proof(read, classify) or "vm_unverified"



def inspect_444_clear(read):
    """Typed immediate post-clear cursor only; no optical or draw claim."""
    def classify(sid, pc, next_pc, kind, halted, pending):
        if sid == 1 and pc == next_pc and not halted and not pending and pc in (446,452,454,460,462):
            return "clear_script_window"
        return None

    return _read_proof(read, classify)
