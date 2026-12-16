"""Read-only source-derived story landmarks for the existing owned PE32 reader.

Only call with the already authenticated, owned Wine PE32 VM reader.
This reads script code, not strings, never returns addresses or bytes,
and does not launch a game or prove a rendered / active rhythm session.
"""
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
BUILD_CRC = 0x306b85e3
OPERAND = 0x5ee874


def _heap(pointer, size):
    return (pointer % 4 == 0 and 0x10000 <= pointer <= 0x80000000-size
            and (pointer+size <= PE_BASE or pointer >= PE_END))


def story_state(read):
    """No best-effort coercions: return a fixed label, or None."""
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
        label = STATE.get((sid,pc,kind,pending))
        if halted or not label or crc != BUILD_CRC or alias != CODE_PIN[sid][0]:
            return None
        avg = v(AVG_SLOT)
        if not _heap(avg,0x6c) or v(avg) != AVG_VTABLE or exact(avg+AVG_READY,1) != b"\1":
            return None
        vm = v(avg+0x68)
        if not _heap(vm,0x6c) or vm == avg:
            return None
        sid2, = struct.unpack("<I",exact(vm+0x20,4))
        crc2 = v(vm+0x30)
        size = v(vm+0x44)
        code = v(vm+0x58)
        next_pc = v(vm+0x68)
        if (sid2, crc2, size, next_pc) != (sid,crc,CODE_PIN[sid][1],pc) or not _heap(code,size):
            return None
        if label == "a02_sr17_handoff" and v(OPERAND) != 217:
            return None
        # The code lease cannot alias either sampled object.
        if any(code < obj+0x6c and obj < code+size for obj in (avg,vm)):
            return None
        return label,sid,avg,vm,code,size

    try:
        first = snapshot()
        if first is None:
            return None
        label,sid,_,_,code,size = first
        if hashlib.sha256(exact(code,size)).digest() != CODE_PIN[sid][2]:
            return None
        return label if snapshot() == first else None
    except (OSError, ValueError, struct.error):
        return None
