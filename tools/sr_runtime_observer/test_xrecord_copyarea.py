from contextlib import contextmanager
import ctypes
import sys
import unittest
from unittest.mock import Mock, patch

from opening_escape_x11 import Intercept, RECORD_END, RECORD_START
import xrecord_copyarea as tap
from xres_copy_clients import select_owner
from opening_escape_stable import Unobserved


A, B, C, GC = 0x200011, 0x200012, 0x200013, 0x200001
OWNER, MASK = 0x200000, 0xFFE00000


def raw(*, swapped=False, op=tap.COPY_AREA, n=7, src=A, dst=B, gc=GC, sx=0, sy=0,
        dx=0, dy=0, width=640, height=480):
    return tap.PACKET[(sys.byteorder == "big") ^ swapped].pack(
        op, 23, n, src, dst, gc, sx, sy, dx, dy, width, height)


def classify(packet, *, swapped=False, base=OWNER, exact=None):
    return tap.decode(client_base=base, expected_base=OWNER, mask=MASK, swapped=swapped,
                      raw=packet, dimensions={B: (640, 480)}, exact=exact)


class CopyArea(unittest.TestCase):
    def test_uses_client_endianness_and_full_exact_destination(self):
        for other in (False, True):
            self.assertEqual(classify(raw(swapped=other), swapped=other),
                             (B, "owned_full_copy_request"))
        for packet in (raw(dx=-1), raw(dy=1), raw(width=32), raw(height=700)):
            self.assertEqual(classify(packet), (B, "owned_partial_copy_request"))
        for packet in (raw(dst=C), raw(dx=640), raw(dy=-480), raw(width=0)):
            self.assertEqual(classify(packet), (None, None))

    def test_other_client_input_and_gc_are_not_owned(self):
        for packet in (raw(src=1), raw(gc=0x400001)):
            self.assertEqual(classify(packet), (B, "other_source_copy_request"))

    def test_wrong_opcode_size_owner_or_false_exact_correlation(self):
        for packet in (raw(op=61), raw(n=0), raw()[:-1], raw(gc=0)):
            with self.assertRaises(ValueError):
                classify(packet)
        with self.assertRaises(ValueError):
            classify(raw(), base=0x400000)
        self.assertEqual(classify(raw(), exact=(A, B, 0, 1, 0, 0, 640, 480)), (None, None))

    @contextmanager
    def make(self):
        x, record = Mock(), Mock()
        record.XRecordIdBaseMask.return_value = MASK
        fixture = tap.CopyRecorder(x, record, 1, 2, {B: (640, 480)})
        fixture.owners = (OWNER,)
        fixture.state = "starting"
        start = Intercept(category=RECORD_START)
        fixture.callback(None, ctypes.pointer(start))
        self.assertEqual(fixture.state, "ready")
        yield fixture

    def record(self, fixture, packet, words=7, category=tap.FROM_CLIENT):
        data = ctypes.create_string_buffer(packet)
        event = Intercept(id_base=OWNER, category=category, data=ctypes.addressof(data), data_len=words)
        fixture.callback(None, ctypes.pointer(event))

    def test_no_partial_counts_before_terminal_end_then_fixed_receipt_only(self):
        with self.make() as fixture:
            self.record(fixture, raw())
            self.record(fixture, raw(src=5))
            self.assertEqual(fixture.result(), {"status": "unavailable"})
            fixture.state = "closing"
            end = Intercept(category=RECORD_END)
            fixture.callback(None, ctypes.pointer(end))
            self.assertEqual(fixture.result(), {"status": "exact_target_requests_observed", "counts":
                             {"owned_full_copy_request": 1, "other_source_copy_request": 1}})

    def test_budget_and_malformed_drop_all_counts(self):
        for mode in ("too_many", "wrong_size", "wrong_category"):
            with self.make() as fixture, patch.object(tap, "REQUESTS_MAX", 2):
                self.record(fixture, raw())
                self.record(fixture, raw(), words=99 if mode == "wrong_size" else 7,
                            category=0 if mode == "wrong_category" else tap.FROM_CLIENT)
                self.record(fixture, raw())
                self.assertTrue(fixture.error)
                fixture.state = "closed"
                self.assertEqual(fixture.result(), {"status": "unavailable"})

    def test_separate_gdi_connection_must_be_authenticated_to_the_same_pid(self):
        gdi, another = 0x400000, 0x600000
        bases = {OWNER, gdi, another}
        for rows, allow in (
            ([(OWNER, 77), (gdi, 77), (another, 99)], (OWNER, gdi)),
            ([(OWNER, 77), (gdi, 88)], (OWNER,)),
        ):
            self.assertEqual(select_owner(bases, rows, expected_pid=77, window_bases={OWNER},
                                          mask=MASK), allow)
        for rows in ([(gdi, 77)], [(OWNER, 88), (gdi, 77)],
                     [(OWNER, 77), (OWNER, 77)], [(OWNER, 77), (0x800000, 77)]):
            with self.assertRaises(Unobserved):
                select_owner(bases, rows, expected_pid=77, window_bases={OWNER}, mask=MASK)
        packet = raw(gc=gdi | 1)
        exact = (A, B, 0, 0, 0, 0, 640, 480)
        kwargs = dict(client_base=gdi, expected_base=OWNER, mask=MASK, swapped=False,
                      dimensions={B: (640, 480)}, exact=exact)
        self.assertEqual(tap.decode(raw=packet, owner_bases=(OWNER, gdi), **kwargs),
                         (B, "owned_full_copy_request"))
        with self.assertRaises(ValueError):
            tap.decode(raw=packet, owner_bases=(OWNER,), **kwargs)
        self.assertEqual(tap.decode(raw=raw(gc=another | 1), owner_bases=(OWNER, gdi), **kwargs),
                         (B, "other_source_copy_request"))

    def test_exact_package_not_version_string_alone(self):
        module = Mock()
        module.is_symlink.return_value = False
        module.stat.return_value.st_size = 543900
        module.read_bytes.return_value = b"fixture"
        with (patch.object(tap, "WINEX11", module),
              patch.object(tap.subprocess, "run") as run,
              patch.object(tap.hashlib, "sha256") as sha):
            run.return_value.stdout = (tap.VERSION + b":ii \n") * 2
            sha.return_value.hexdigest.return_value = tap.WINEX11_SHA256
            self.assertTrue(tap.verify_package({}))
            sha.return_value.hexdigest.return_value = "different"
            self.assertFalse(tap.verify_package({}))
            sha.return_value.hexdigest.return_value = tap.WINEX11_SHA256
            run.return_value.stdout = b"wine-9.0\n"
            self.assertFalse(tap.verify_package({}))
