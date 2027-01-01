#!/usr/bin/env python3
"""Generated host-only controls; never claims an APK/device run."""
import struct
import unittest
from PIL import Image
from check_generated_apk import check_elf
from observe_generated_avd import Event, parse_log, texture_box, validate_trace, verify_avd_name


def elf(machine=183, align=16384, kind=3, ph_kind=1):
    raw = bytearray(128)
    raw[:7] = b'\x7fELF\x02\x01\x01'
    struct.pack_into('<HH', raw, 16, kind, machine)
    struct.pack_into('<Q', raw, 32, 64)
    struct.pack_into('<HHH', raw, 52, 64, 56, 1)
    struct.pack_into('<IIQQQQQQ', raw, 64, ph_kind, 5, 0, 0, 0, 128, 128, align)
    return raw


def trace():
    def e(kind, *fields):
        return Event(kind, 1, fields)
    return [e('PRESENTED', 1, 0, 320, 180), e('READY', 1, 99), e('PRESENTED', 1, 1, 320, 180),
            e('INVALIDATED', 1), e('RETIRED', 1), e('PRESENTED', 2, 0, 480, 270),
            e('INVALIDATED', 2), e('RETIRED', 2), e('PRESENTED', 3, 0, 480, 270),
            e('INVALIDATED', 3), e('RETIRED', 3), e('CLOSED', 1)]


class GeneratedControls(unittest.TestCase):
    def test_exact_avd_name_refuses_other_guest_or_bad_receipt(self):
        verify_avd_name("urgal2-generated-ABC123\r\nOK\r\n", "urgal2-generated-ABC123")
        for wrong in ("different\nOK\n", "urgal2-generated-ABC123\nKO\n", "urgal2-generated-ABC123\nOK\nextra\n"):
            with self.assertRaises(RuntimeError):
                verify_avd_name(wrong, "urgal2-generated-ABC123")

    def test_elf_two_explicit_abis(self):
        check_elf('arm64-v8a', elf(), 'generated header')
        check_elf('x86_64', elf(machine=62), 'generated header')

    def test_elf_refuses_wrong_geometry_abi_kind_and_interpreter(self):
        for raw in [elf(align=4096), elf(machine=62), elf(kind=2), elf(ph_kind=3), elf()[:100]]:
            with self.assertRaises(ValueError):
                check_elf('arm64-v8a', raw, 'generated rejected header')

    def test_log_and_native_trace(self):
        self.assertEqual(parse_log('I/UrgalGenerated( 123): PRESENTED session=1 epoch=2 confirm=0 width=320 height=180\n',123),[Event('PRESENTED',1,(2,0,320,180))])
        self.assertEqual(validate_trace(trace(),1),12)
        with self.assertRaises(RuntimeError):
            parse_log('E/UrgalGenerated( 123): failure\n',123)

    def test_refuses_stale_overlap_unretired_and_unclean(self):
        for candidate in [trace()[:5]+[Event('PRESENTED',1,(1,0,320,180))]+trace()[5:], trace()[:3]+[Event('PRESENTED',1,(2,0,480,270))]+trace()[3:], trace()[:-2]+trace()[-1:], trace()[:-1]+[Event('CLOSED',1,(0,))]]:
            with self.assertRaises(RuntimeError):
                validate_trace(candidate,1)

    def test_observed_color_halves_independent_of_log(self):
        img=Image.new('RGB',(500,400),'#e5e5e5')
        img.paste('#00ff00',(30,90,190,270)); img.paste('#ff0000',(190,90,350,270))
        self.assertEqual(texture_box(img,False,(320,180)),(30,90,350,270))
        self.assertIsNone(texture_box(img,True,(320,180)))
        self.assertIsNone(texture_box(img,False,(200,180)))
        img.paste('#ff0000',(30,90,190,270));img.paste('#00ff00',(190,90,350,270))
        self.assertEqual(texture_box(img,True,(320,180)),(30,90,350,270))
        img.paste('#e5e5e5',(40,100,140,250))
        self.assertIsNone(texture_box(img,True,(320,180)))


if __name__=='__main__':
    unittest.main()
