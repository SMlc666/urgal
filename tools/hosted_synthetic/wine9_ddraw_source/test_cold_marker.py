"""Generated, bounded PE marker controls; no Wine execution."""
import struct
import unittest

from cold_marker import MARKER, marker_rva


def image(*, section=b".rdata\0\0", flags=0x40000040, machine=0x14C, virt=128):
    data = bytearray(1024)
    data[:2] = b"MZ"
    struct.pack_into("<I",data,60,64)
    data[64:68] = b"PE\0\0"
    struct.pack_into("<HHIIIHH",data,68,machine,1,0,0,0,96,0x2000)
    struct.pack_into("<H",data,88,0x10B)
    struct.pack_into("<I",data,88+56,0x3000)
    data[184:192] = section
    struct.pack_into("<IIII",data,192,virt,0x2000,512,512)
    struct.pack_into("<I",data,220,flags)
    data[528:528+len(MARKER)] = MARKER
    return bytes(data)


class ColdPeTests(unittest.TestCase):
    def test_current_readonly_section(self):
        self.assertEqual(marker_rva(image()), 0x2010)

    def test_missing_or_ambiguous_marker_not_stock_acceptance(self):
        for data in (image().replace(MARKER,bytes(len(MARKER))), image()+MARKER, image()[:530]):
            with self.assertRaises(ValueError):
                marker_rva(data)

    def test_wrong_machine_or_section_refused(self):
        for data in (
            image(machine=0x8664), image(section=b".debug\0\0"),
            image(flags=0xC0000040), image(flags=0x60000040), image(virt=16),
        ):
            with self.assertRaises(ValueError):
                marker_rva(data)


if __name__ == "__main__":
    unittest.main()
