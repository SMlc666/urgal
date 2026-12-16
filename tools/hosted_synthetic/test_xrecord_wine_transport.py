import struct
import sys
import unittest

from xrecord_wine_transport import COPY_PLANE, PUT_IMAGE, SHM_PUT_IMAGE, WIRE, Route, route


A, B, GC, SEG, SENDER = 0x200011, 0x200012, 0x400001, 0x400002, 0x400000
SHM, MASK = 141, 0xFFE00000
EXACT = (A, B, 60, 40, 60, 40, 32, 32)


class GeneratedTransfer(unittest.TestCase):
    def wire(self, kind, fields, words, *, expected=None, swapped=False, sender=SENDER, completion=None):
        order = ">" if (sys.byteorder == "big") ^ swapped else "<"
        header = struct.pack(order + WIRE[kind], *fields)
        result = route(header=header, words=words, swapped=swapped, client=sender,
                       owners=(0x200000, SENDER), mask=MASK, shm=SHM, exact=EXACT)
        self.assertEqual(result, Route(expected, completion) if expected is not None else None)

    def test_copyplane_keeps_exact_source_and_destination(self):
        for source, target, sx, label in ((A, B, 60, "copyplane_exact_direction"),
                                          (B, A, 60, None), (A, B, 59, None)):
            self.wire(COPY_PLANE, (COPY_PLANE, 0, 8, source, target, GC, sx, 40, 60, 40,
                                   32, 32, 1), 8, expected=label, swapped=True)

    def test_putimage_is_destination_only_and_validates_row_padding(self):
        self.wire(PUT_IMAGE, (PUT_IMAGE, 2, 518, B, GC, 32, 32, 60, 40, 0, 16, 0), 518,
                  expected="core_upload_exact_roi")
        self.wire(PUT_IMAGE, (PUT_IMAGE, 2, 534, B, GC, 33, 32, 60, 40, 0, 16, 0), 534,
                  expected=None)  # Incorrect 16bpp wire row length.
        self.wire(PUT_IMAGE, (PUT_IMAGE, 2, 550, B, GC, 33, 32, 60, 40, 0, 16, 0), 550,
                  expected="core_upload_covers_roi")
        self.wire(PUT_IMAGE, (PUT_IMAGE, 2, 518, A, GC, 32, 32, 60, 40, 0, 16, 0), 518)

    def test_shm_putimage_requires_current_geometry_and_owned_segment(self):
        self.wire("SHM", (SHM, SHM_PUT_IMAGE, 10, B, GC, 160, 120,
                          60, 40, 32, 32, 60, 40, 16, 2, 0, 0, SEG, 0), 10,
                  expected="shm_upload_exact_roi", completion=False)
        self.wire("SHM", (SHM, SHM_PUT_IMAGE, 10, B, GC, 160, 120,
                          0, 0, 160, 120, 0, 0, 16, 2, 0, 0, SEG, 0), 10,
                  expected="shm_upload_covers_roi", swapped=True, completion=False)
        self.wire("SHM", (SHM, SHM_PUT_IMAGE, 10, B, GC, 160, 120,
                          145, 40, 32, 32, 60, 40, 16, 2, 0, 0, SEG, 0), 10)
        self.wire("SHM", (SHM, SHM_PUT_IMAGE, 10, B, GC, 160, 120,
                          60, 40, 32, 32, 60, 40, 16, 2, 1, 0, SEG, 0), 10,
                  expected="shm_upload_exact_roi", completion=True)
        with self.assertRaises(ValueError):
            self.wire("SHM", (SHM, SHM_PUT_IMAGE, 10, B, GC, 160, 120,
                              60, 40, 32, 32, 60, 40, 16, 2, 0, 0, 0x600001, 0), 10)

    def test_not_an_approximate_extent_external_request_or_lied_length(self):
        self.wire(PUT_IMAGE, (PUT_IMAGE, 2, 518, B, GC, 32, 32, 61, 40, 0, 16, 0), 518)
        for words, sender in ((517, SENDER), (518, 0x600000)):
            with self.assertRaises(ValueError):
                self.wire(PUT_IMAGE, (PUT_IMAGE, 2, 518, B, GC, 32, 32, 60, 40, 0, 16, 0),
                          words, sender=sender)


if __name__ == "__main__":
    unittest.main()
