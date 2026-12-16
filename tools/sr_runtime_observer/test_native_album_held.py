"""Generated memory fixture; no Wine, original executable or resource needed."""
from dataclasses import replace
import struct
import unittest

import native_album_held as n

M, X, B = 0x720000, 0x721000, 0x722000


def ptr(num):
    return struct.pack("<I", num)


def rect(*values):
    return struct.pack("<4i", *values)


def memory(down=1, focus=1, tile=2):
    return {
        n.ALBUM_SLOT_REF: ptr(n.ALBUM_SLOT), n.ALBUM_CLASS_REF: ptr(n.ALBUM_VTABLE),
        n.EXIT_FIELD: n.FIELD_ENTRY, n.ALBUM_SLOT: ptr(M), M: ptr(n.ALBUM_VTABLE),
        M+0x50: ptr(X), M+0xac: ptr(B), X: ptr(n.PANEL_VTABLE), B: ptr(n.BUTTON_VTABLE),
        B+0x2c: ptr(X), X+0x68: rect(0,0,640,480), B+0x68: rect(469,434,60,14),
        X+0x24: b"\1\1", B+0x24: b"\1\1", B+0x148: b"\1\0",
        B+0x14c: struct.pack("<5I", 1,1,0,1,1), B+0x51: bytes([down]),
        B+0x16d: bytes([focus]), B+0x7c: ptr(tile),
    }


def opened(*values):
    data = memory(*values)
    return n.sample(lambda a,_: data.get(a,b""))


class Fixture(unittest.TestCase):
    def test_pressed_flag_and_authored_selected_tile_are_independent(self):
        pre = opened(0,1,1)
        for fields, result in (
            ((1,1,2),"down_with_pressed_tile"), ((1,1,1),"down_with_other_tile"),
            ((0,1,1),"not_down_with_focus_tile"), ((0,0,0),"not_down_with_other_tile"),
        ):
            with self.subTest(fields=fields):
                held = opened(*fields)
                self.assertEqual(n.classify(pre,held,held), result)

    def test_replaced_parent_unstable_state_or_pre_down_is_unverified(self):
        pre, held = opened(0,1,1), opened(1,1,2)
        for a,b,c in ((pre,held,None), (pre,held,replace(held,tile=1)), (held,held,held),
                      (pre,replace(held,objects=(M,X,B+0x100)),replace(held,objects=(M,X,B+0x100)))):
            self.assertEqual(n.classify(a,b,c), n.UNVERIFIED)

    def test_wrong_identity_layout_flags_or_indistinct_properties_refuse(self):
        for addr,val in (
            (n.EXIT_FIELD, n.FIELD_ENTRY.replace(b"Exit",b"Page")),
            (n.ALBUM_SLOT, ptr(n.PE_BASE)), (B, ptr(n.PANEL_VTABLE)),
            (B+0x2c, ptr(M)), (B+0x68, rect(470,434,60,14)),
            (B+0x24, b"\1\0"), (B+0x148, b"\2\0"), (B+0x14c, b"\0"*20),
            (B+0x51, b"\2"), (B+0x16d, b"\2"), (B+0x7c, ptr(4)),
        ):
            with self.subTest(field=addr):
                data={**memory(),addr:val}
                self.assertIsNone(n.sample(lambda a,_: data.get(a,b"")))

    def test_change_across_two_snapshot_reads_is_inconclusive(self):
        data = memory()
        def read(addr, _size):
            part = data.get(addr,b"")
            if addr == B+0x7c:
                data[addr] = ptr(1)
            return part
        self.assertIsNone(n.sample(read))
