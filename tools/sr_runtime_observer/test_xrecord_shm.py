import ctypes
import struct
import sys
import unittest
from unittest.mock import Mock, patch

from opening_escape_x11 import Intercept, RECORD_END, RECORD_START
from xrecord_copyarea import COPY_AREA, FROM_CLIENT_TIME, NativeRequests
from x11_request_clock import Request
from xrecord_shm import SHM_PUT_IMAGE, Upload, decode, owned_extent


SHM, OWNER, WINDOW_BASE, MASK = 145, 0x400000, 0x200000, 0xFFE00000
WINDOW, GC, SEGMENT = 0x200001, 0x40000A, 0x40000B
DIMENSIONS = {WINDOW: (640, 480)}
OWNERS = (WINDOW_BASE, OWNER)


def header(*, swapped=False, major=SHM, minor=SHM_PUT_IMAGE, words=10,
           dest=WINDOW, gc=GC, iw=640, ih=480, sx=0, sy=0, w=640, h=480,
           dx=0, dy=0, depth=16, fmt=2, event=0, seg=SEGMENT, offset=0):
    order = ">" if (sys.byteorder == "big") ^ swapped else "<"
    return struct.pack(order + "BBHIIHHHHHHhhBBBBII", major, minor, words, dest, gc,
                       iw, ih, sx, sy, w, h, dx, dy, depth, fmt, event, 0, seg, offset)


def parse(data, *, words=10, swapped=False, client=OWNER):
    return decode(data, words=words, opcode=SHM, swapped=swapped, client=client,
                  clients=OWNERS, mask=MASK, depth=16)


class FixedMITSHM(unittest.TestCase):
    def test_complete_and_partial_headers_both_byte_orders(self):
        for other in (False, True):
            self.assertEqual(owned_extent(parse(header(swapped=other), swapped=other), DIMENSIONS),
                             "owned_full_upload_request")
        roi = parse(header(sx=60, sy=40, dx=60, dy=40, w=32, h=32, event=1))
        self.assertEqual(roi, Upload(WINDOW, 60, 40, 32, 32, True))
        self.assertEqual(owned_extent(roi, DIMENSIONS), "owned_partial_upload_request")
        self.assertFalse(parse(header(event=0)).completion_requested)
        self.assertTrue(parse(header(event=1, swapped=True), swapped=True).completion_requested)

    def test_refuses_foreign_resources_and_noncanonical_headers(self):
        for bad in (header(major=146), header(minor=4), header(words=11), header(gc=0x600003),
                    header(seg=0x600003), header(seg=0), header(event=2), header()[:-1]):
            with self.assertRaises(ValueError):
                parse(bad)
        with self.assertRaises(ValueError):
            parse(header(), client=0x600000)

    def test_mismatched_geometry_does_not_create_exact_destination_observation(self):
        for h in (header(depth=24), header(fmt=1), header(iw=641, sx=2), header(ih=4097),
                  header(sy=1), header(offset=2), header(w=0), header(h=0)):
            self.assertIsNone(parse(h))
        for h in (header(dest=0x200012), header(dx=-1), header(dy=1), header(dx=1)):
            self.assertIsNone(owned_extent(parse(h), DIMENSIONS))

    def test_no_native_putimage_subscription_or_payload_reads(self):
        rec = self.recorder()
        with patch("xrecord_shm.extension_opcode", return_value=SHM):
            self.assertEqual(rec._request_ranges(), ((COPY_AREA, None), (SHM, SHM_PUT_IMAGE)))
        with patch("xrecord_shm.extension_opcode", return_value=None):
            self.assertEqual(rec._request_ranges(), ((COPY_AREA, None),))
            rec.state = "closed"
            self.assertEqual(rec.shm_result(), {"status": "extension_unavailable"})
        with patch("xrecord_shm.extension_opcode", return_value=SHM):
            rec._request_ranges()
        rec.state = "ready"
        with patch("xrecord_copyarea.c.string_at", wraps=ctypes.string_at) as read:
            self.send(rec, header(), words=800)
            read.assert_not_called()
        self.assertTrue(rec.error)
        rec.state = "closed"
        self.assertEqual(rec.shm_result(), {"status": "unavailable"})

    def recorder(self):
        x, xtst = Mock(), Mock()
        xtst.XRecordIdBaseMask.return_value = MASK
        rec = NativeRequests(x, xtst, 5, 6, DIMENSIONS)
        rec.owners, rec.shm_opcode, rec.state = OWNERS, SHM, "starting"
        rec.callback(None, ctypes.pointer(Intercept(category=RECORD_START)))
        return rec

    def send(self, rec, data, words=10, stamp=200):
        b = ctypes.create_string_buffer(data)
        rec.callback(None, ctypes.pointer(Intercept(id_base=OWNER, category=1,
                                                     data=ctypes.addressof(b), data_len=words, server_time=stamp)))

    def test_receipt_requires_end_and_drops_all_counts_on_malformed(self):
        for invalid in (False, True):
            rec = self.recorder()
            self.send(rec, header())
            self.send(rec, header(dx=8, dy=9, w=32, h=32, event=1), stamp=201)
            self.send(rec, header(dest=0x200004, event=1))
            self.assertEqual(rec.shm_result(), {"status": "unavailable"})
            self.assertEqual(rec._datum_flags(), FROM_CLIENT_TIME)
            self.assertEqual(rec.requests, [Request(200, True), Request(201, False)])
            if invalid:
                self.send(rec, header(seg=0x600005))
            rec.state = "closing"
            rec.callback(None, ctypes.pointer(Intercept(category=RECORD_END)))
            if invalid:
                self.assertEqual(rec.shm_result(), {"status": "unavailable"})
            else:
                self.assertEqual(rec.shm_result(), {"status": "exact_target_requests_observed",
                                 "completion_event_requests": 1,
                                 "counts": {"owned_full_upload_request": 1,
                                            "owned_partial_upload_request": 1}})
