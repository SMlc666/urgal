import io
import json
import struct
import unittest

from adapters import hy_sr_native as sr
from bind_hy_letter_profile import TEMPLATE, bind_port_tree
from compare import Refused, compare, load_profile

BASE = sr.IMAGE_BASE
SNAP = BASE + sr.SNAPSHOT_RVA
PORT_TREE = "0123456789abcdef0123456789abcdef01234567"


def stream(*records):
    return io.BytesIO("".join(json.dumps(r) + "\n" for r in records).encode())


class GeneratedState:
    def __init__(self):
        self.avg, self.sub, self.panel, self.marker = range(0x700000, 0x704000, 0x1000)
        self.reads = []
        self.data = {
            SNAP + 0x95C: b"a01\0",
            SNAP + 0xDA4: struct.pack("<IIiBB", 1, 0x306B85E3, 134, 0, 0),
            SNAP: b"\x01",
            BASE + sr.AVG_SLOT_RVA: self.word(self.avg),
            self.avg: self.word(BASE + sr.AVG_VTABLE_RVA),
            self.avg + 0x54: b"\x01",
            self.avg + 0x74: self.word(self.sub),
            self.sub: self.word(BASE + sr.SUBWIN_VTABLE_RVA),
            self.sub + 0xA8: self.word(self.panel),
            self.sub + 0xFC: self.word(self.marker),
            self.panel: self.word(BASE + sr.PANEL_VTABLE_RVA),
            self.marker: self.word(BASE + sr.BUTTON_VTABLE_RVA),
            self.marker + 0x2C: self.word(self.panel),
            self.panel + 0x24: b"\x01\x01",
            self.marker + 0x24: b"\x01\x01",
        }

    @staticmethod
    def word(n):
        return struct.pack("<I", n)

    def read(self, addr, size):
        self.reads.append((addr, size))
        return self.data[addr][:size]

    def sample(self, read=None):
        return sr.observe_letter_wait(read or self.read, base=BASE, exe_sha256=sr.EXE_SHA256)


class HyLetterTests(unittest.TestCase):
    def test_exact_wait_and_typed_visible_novel_controls_emit_one_fixed_row(self):
        s = GeneratedState()
        self.assertEqual(s.sample(), {"event": "dialogue.waiting", "t_us": 0,
                                     "fields": {"style": "letter"}})
        self.assertLessEqual(len(s.reads), 35)
        self.assertLessEqual(max(n for _, n in s.reads), 14)

    def test_wait_identity_and_visibility_negative_controls(self):
        for i, changes in enumerate([
            (SNAP + 0x95C, b"t01\0"), (SNAP, b"\0"),
            *((SNAP + 0xDA4, struct.pack("<IIiBB", *bad))
              for bad in ((2, 0x306B85E3, 134, 0, 0), (1, 0, 134, 0, 0),
                          (1, 0x306B85E3, -1, 0, 0), (1, 0x306B85E3, 136, 0, 0),
                          (1, 0x306B85E3, 134, 1, 0), (1, 0x306B85E3, 134, 0, 1))),
        ]):
            with self.subTest(i=i):
                s = GeneratedState()
                s.data[changes[0]] = changes[1]
                self.assertIsNone(s.sample())
                self.assertTrue(all(a < BASE + sr.AVG_SLOT_RVA or a >= SNAP for a, _ in s.reads))
        s = GeneratedState()
        for address, invalid in ((s.marker + 0x24, b"\x00\x01"),
                                 (s.avg + 0x54, b"\0"),
                                 (s.marker + 0x2C, s.word(s.sub)),
                                 (s.marker, s.word(BASE + sr.PANEL_VTABLE_RVA)),
                                 (s.sub + 0xFC, s.word(BASE + 0x10000))):
            with self.subTest(address=address):
                old = s.data[address]
                s.data[address] = invalid
                self.assertIsNone(s.sample())
                s.data[address] = old

    def test_torn_cursor_and_control_binding_do_not_qualify(self):
        for address, changed, hit in (
            (SNAP + 0xDA4, struct.pack("<IIiBB", 1, 0x306B85E3, 136, 0, 0), 2),
            (0x703000 + 0x24, b"\0\x01", 2),
        ):
            s = GeneratedState()
            calls = 0
            def read(a, n):
                nonlocal calls
                if a == address:
                    calls += 1
                    if calls == hit:
                        return changed
                return s.read(a, n)
            self.assertIsNone(s.sample(read))

    def test_foreign_build_no_reads_and_short_read_not_a_match(self):
        s = GeneratedState()
        with self.assertRaisesRegex(sr.EvidenceUnavailable, "unsupported_build"):
            sr.observe_letter_wait(s.read, base=BASE + 0x1000, exe_sha256=sr.EXE_SHA256)
        with self.assertRaisesRegex(sr.EvidenceUnavailable, "unsupported_build"):
            sr.observe_letter_wait(s.read, base=BASE, exe_sha256="unknown")
        self.assertEqual(s.reads, [])
        with self.assertRaisesRegex(sr.EvidenceUnavailable, "short_native_read"):
            s.sample(lambda _a, _n: b"")

    def test_separate_profile_binding_and_same_comparator(self):
        with TEMPLATE.open("rb") as source:
            with self.assertRaisesRegex(Refused, "profile_identity"):
                load_profile(source)
        with self.assertRaises(ValueError):
            bind_port_tree("unverified")
        p = load_profile(stream(bind_port_tree(PORT_TREE)))
        left = GeneratedState().sample()
        right = {"event": "dialogue.waiting", "t_us": 0, "fields": {"style": "letter"}}
        port_header = {"schema": 1, "status": "ready", **p["right"]}
        def run(*rows):
            return compare(p, stream(sr.header(True), left, {"end": True}), stream(port_header, *rows))
        self.assertEqual(run(right, {"end": True})["status"], "pass")
        self.assertEqual(run({"end": True})["first"]["kind"], "missing_event")
        self.assertEqual(run(right)["first"]["kind"], "trace_missing_end")
        self.assertEqual(run({**right, "fields": {"style": "room"}}, {"end": True})["first"]["kind"],
                         "wrong_payload")
