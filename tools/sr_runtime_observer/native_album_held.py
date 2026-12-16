"""Read-only state of the fixed, typed EXIT button in one owned original role."""
from dataclasses import dataclass
import struct

from native_opening_calibration import BUTTON_VTABLE, PANEL_VTABLE, PE_BASE, PE_END

ALBUM_SLOT_REF, ALBUM_SLOT = 0x5dc780, 0x590bc0
ALBUM_CLASS_REF, ALBUM_VTABLE = 0x590f50, 0x590f9c
# TAlbumMenu RTTI ExitBtn field entry, tied to THyRGBBtn index 1.
EXIT_FIELD = 0x591175
FIELD_ENTRY = bytes.fromhex("ac000000010007") + b"ExitBtn"
UNVERIFIED = "unverified"
INPUT_STATES = frozenset((UNVERIFIED, "down_with_pressed_tile", "down_with_other_tile",
                          "not_down_with_focus_tile", "not_down_with_other_tile"))


@dataclass(frozen=True)
class Snapshot:
    objects: tuple[int, int, int]
    down: int
    focus: int
    tile: int


def sample(read):
    """Reduce one consistent observation; object IDs never leave the worker."""
    def exact(addr, n):
        data = read(addr, n)
        if type(data) is not bytes or len(data) != n:
            raise ValueError("unreadable album field")
        return data

    def u(addr):
        return struct.unpack("<I", exact(addr, 4))[0]

    def obj(slot, table, size):
        ptr = u(slot)
        if (ptr % 4 or not 0x10000 <= ptr <= 0x80000000-size
                or not (ptr+size <= PE_BASE or ptr >= PE_END) or u(ptr) != table):
            raise ValueError("not the authenticated album object")
        return ptr

    def snapshot():
        if (u(ALBUM_SLOT_REF) != ALBUM_SLOT or u(ALBUM_CLASS_REF) != ALBUM_VTABLE
                or exact(EXIT_FIELD, len(FIELD_ENTRY)) != FIELD_ENTRY):
            return None
        menu = obj(ALBUM_SLOT, ALBUM_VTABLE, 0x828)
        panel = obj(menu+0x50, PANEL_VTABLE, 0x148)
        btn = obj(menu+0xac, BUTTON_VTABLE, 0x170)
        intervals = sorted(((menu, 0x828), (panel, 0x148), (btn, 0x170)))
        if (any(a+n > b for (a,n),(b,_) in zip(intervals, intervals[1:]))
                or u(btn+0x2c) != panel):
            return None
        if (struct.unpack("<4i", exact(panel+0x68, 16)) != (0,0,640,480)
                or struct.unpack("<4i", exact(btn+0x68, 16)) != (469,434,60,14)
                or struct.unpack("<5I", exact(btn+0x14c, 20)) != (1,1,0,1,1)
                or exact(panel+0x24, 2) != b"\1\1"
                or exact(btn+0x24, 2) != b"\1\1"
                or exact(btn+0x148, 2) != b"\1\0"):
            return None
        down, focus, tile = exact(btn+0x51, 1)[0], exact(btn+0x16d, 1)[0], u(btn+0x7c)
        if down not in (0,1) or focus not in (0,1) or tile > 3:
            return None
        return Snapshot((menu, panel, btn), down, focus, tile)

    try:
        first = snapshot()
        return first if first is not None and snapshot() == first else None
    except (OSError, ValueError, struct.error):
        return None


def classify(before, held_pre, held_post):
    """Typed state bracket only, neither continuous state nor drawn pixels."""
    if (before is None or held_pre is None or held_pre != held_post
            or before.objects != held_pre.objects or before.down):
        return UNVERIFIED
    if held_pre.down:
        return "down_with_pressed_tile" if held_pre.tile == 2 else "down_with_other_tile"
    return ("not_down_with_focus_tile" if held_pre.focus and held_pre.tile == 1
            else "not_down_with_other_tile")
