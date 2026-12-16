import struct
import sys
import unittest

import xrecord_escape as route


KEY=9
WINDOW=0x400003
BASE=0x400000
ROOT=0x51
NS=route.NS_MS


def packet(kind=2, *, state=0, win=WINDOW, code=KEY, tick=12, swapped=False):
    layout = ">" if (sys.byteorder == "big") ^ swapped else "<"
    return struct.pack(layout+"BBHIIIIhhhhHBB", kind, code, 34, tick, ROOT, win, 0,
                       0,0,0,0,state,1,0)


def event(raw, **overrides):
    return route.decode(**{**dict(category=0,client_base=BASE,swapped=False,words=8,raw=raw,
                                 expected_base=BASE,expected_window=WINDOW,expected_root=ROOT,
                                 expected_code=KEY), **overrides})


class Record(unittest.TestCase):
    def test_only_server_delivered_key_on_the_owned_drawable_qualifies(self):
        self.assertEqual(event(packet()).code, KEY)
        self.assertEqual(event(packet(swapped=True), swapped=True), event(packet()))
        for sample in (packet(win=0x400007), packet(state=4), packet(code=10),
                       packet(kind=0x82), packet(kind=4), packet()[:-1]):
            self.assertIsNone(event(sample))
        self.assertIsNone(event(packet(), category=1))
        self.assertIsNone(event(packet(), client_base=0))
        self.assertIsNone(event(packet(), words=7))

    def test_verified_pair_accepts_timestamp_wrap_but_not_duplicates(self):
        pair = route.EdgePair()
        self.assertTrue(pair.arm(2, 30*NS))
        pair.event(event(packet(tick=0xfffffffa)), 40*NS)
        self.assertTrue(pair.arm(3, 80*NS))
        pair.event(event(packet(kind=3,tick=0x2b)), 89*NS)
        self.assertEqual(pair.result(), (route.Interval(30*NS,40*NS),route.Interval(80*NS,89*NS)))
        pair.event(event(packet(kind=3)), 91*NS)
        self.assertIsNone(pair.result())

    def test_unverified_or_late_key_never_gets_a_timing(self):
        for pressed, release in ((140*NS, 180*NS), (40*NS, 260*NS), (40*NS, 41*NS)):
            pair=route.EdgePair()
            pair.arm(2, 30*NS)
            # For the last case the optional receiver proof is intentionally absent.
            pair.event(event(packet()) if release != 41*NS else None, pressed)
            pair.arm(3, 80*NS)
            pair.event(event(packet(kind=3,tick=39)), release)
            self.assertIsNone(pair.result())
