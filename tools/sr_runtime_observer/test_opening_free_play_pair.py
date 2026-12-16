from struct import iter_unpack
from unittest import TestCase, mock

from PIL import Image

import opening_free_play_pair as pair
import opening_letter_x11 as xbutton
from opening_escape_stable import Interval, NS_MS, Unobserved
from opening_letter_x11 import BUTTON1_MASK, BUTTON_PRESS, BUTTON_RELEASE, FREE_PLAY, decode_button
from test_opening_free_play_selector import paint, references
from xrecord_escape import FROM_SERVER, PACKET


def suite():
    selected, wrong, empty, disabled = references()
    title = Image.frombytes("RGB", (640,480), bytes(
        v for y in range(480) for x in range(640)
        for v in (11 + x % 65, 35 + y % 55, 56 + (x+y) % 87)
    ))
    hover = title.copy()
    paint(hover, (36,187,145,207), (228,196,154))
    wind = Image.frombytes("L", (640,480),
                           bytes((2*x + 3*y) % 256 for y in range(480) for x in range(640))).convert("RGB")
    return pair.References(title, hover, selected, wrong, empty, disabled, wind), (title, hover, selected, wind)


def frame(ms, image, width=12):
    return pair.Shot(Interval(ms*NS_MS, (ms+width)*NS_MS), image)


def wipe(src, dst, mask, phase, rgb565=False):
    # Separate scalar construction of fake samples, not the observer's mix helper.
    ramps = bytes((1+17*max(0,min(15,i+phase*8-240)))//2 for i in range(256))
    pixels = bytearray()
    for i, (a,b) in enumerate(zip(iter_unpack("BBB", src.tobytes()), iter_unpack("BBB", dst.tobytes()))):
        x, y = i % 640, i // 640
        w = ramps[mask.getpixel((x,y))[0]]
        values = [start + ((end-start)*w)//128 for start,end in zip(a,b)]
        if rgb565:
            values = [(v//(8 if c!=1 else 4))*(8 if c!=1 else 4) for c,v in enumerate(values)]
        pixels.extend(values)
    return Image.frombytes("RGB", src.size, bytes(pixels))


class PureObserver(TestCase):
    @classmethod
    def setUpClass(cls):
        cls.ref, (cls.title, cls.hover, cls.selected, cls.mask) = suite()
        cls.wipe_a = wipe(cls.title, cls.selected, cls.mask, 8, True)
        cls.wipe_b = wipe(cls.title, cls.selected, cls.mask, 19, True)
        cls.down, cls.up = Interval(46*NS_MS, 52*NS_MS), Interval(104*NS_MS, 110*NS_MS)

    def receipt(self, shots):
        return pair.measure(self.ref, frame(30,self.hover), self.down, self.up, shots)

    def test_cursor_cannot_fake_hover_and_hover_is_exact(self):
        modified = self.title.copy()
        x,y = FREE_PLAY
        paint(modified,(x,y,x+31,y+32),(228,196,154))
        self.assertTrue(self.ref.title(modified, hovered=False))
        self.assertFalse(self.ref.title(modified, hovered=True))
        self.assertTrue(self.ref.title(self.hover, hovered=True))
        self.assertFalse(self.ref.title(self.selected, hovered=True))

    def test_two_ordered_windmill_interiors_then_stable_selector(self):
        self.assertEqual(self.ref.winding(self.wipe_a), (8,))
        self.assertEqual(self.ref.winding(self.wipe_b), (19,))
        ready = [frame(t,self.selected) for t in (259,310,361,412)]
        self.assertEqual(self.receipt([frame(116,self.title),frame(160,self.wipe_a),
                                       frame(210,self.wipe_b)]+ready), pair.OBSERVED)
        self.assertEqual(self.receipt([frame(116,self.title),frame(160,self.wipe_b),
                                       frame(210,self.wipe_a)]+ready), pair.NO_WINDMILL)
        self.assertEqual(self.receipt([frame(116,self.selected),frame(160,self.wipe_a),
                                       frame(210,self.wipe_b)]+ready), pair.NO_WINDMILL)

    def test_direct_or_uniform_or_wrong_rule_are_not_observed(self):
        stable = [frame(t,self.selected) for t in (116,168,220,272)]
        self.assertEqual(self.receipt(stable), pair.DIRECT)
        later = [frame(t,self.selected) for t in (230,281,339,391)]
        wrong_mask = self.mask.transpose(Image.Transpose.FLIP_LEFT_RIGHT)
        wrong_frame = wipe(self.title,self.selected,wrong_mask,11)
        uniform = Image.blend(self.title,self.selected,.5)
        for img in (wrong_frame, uniform, Image.new("RGB",(640,480))):
            self.assertFalse(self.ref.winding(img))
            self.assertEqual(self.receipt([frame(116,self.title),frame(180,img)]+later), pair.NO_WINDMILL)

    def test_no_terminal_and_covered_art_are_distinct(self):
        # Repeat the last sampled appearance to the capture horizon without
        # introducing a settled, enabled SR01 selector.
        row = [frame(t,self.wipe_b) for t in range(220,4070,80)]
        self.assertEqual(self.receipt([frame(116,self.wipe_a), frame(167,self.wipe_b)]+row), pair.NO_TERMINAL)
        covered = self.selected.copy()
        paint(covered,(193,218,447,405),(22,22,22))
        self.assertTrue(self.ref.selector.context(covered))
        self.assertEqual(self.receipt([frame(t,covered) for t in range(116,4070,80)]), pair.COVERED)
        self.assertEqual(self.receipt([frame(116,self.wipe_a), frame(167,self.wipe_b)]
                                      + [frame(t,covered) for t in range(220,4070,80)]),
                         pair.WINDMILL_COVERED)

    def test_reject_overlapping_postup_long_gap_scope_and_summary_forgery(self):
        for time in (107, 270):
            with self.assertRaisesRegex(Unobserved, "capture_clock"):
                self.receipt([frame(time,self.selected)])
        self.assertEqual(pair.paired(pair.OBSERVED,pair.DIRECT)["status"], "NOT_RUN")
        self.assertEqual(pair.paired(pair.OBSERVED,pair.OBSERVED)["status"], "OBSERVED")
        with self.assertRaises(ValueError):
            pair.paired("unchecked",pair.OBSERVED)


class PacketChecks(TestCase):
    def test_exact_free_play_only_not_play_or_wrong_window(self):
        for kind, state in ((BUTTON_PRESS,0),(BUTTON_RELEASE,BUTTON1_MASK)):
            def decode(coords, receiver=7, target=FREE_PLAY):
                import sys
                raw = PACKET[sys.byteorder == "big"].pack(
                    kind,1,0,100,5,receiver,0,*coords,*coords,state,1,0,
                )
                return decode_button(category=FROM_SERVER,client_base=9,swapped=False,words=8,
                                     raw=raw,owner=9,window=7,root=5,target=target)
            self.assertIsNotNone(decode(FREE_PLAY)[0])
            self.assertIsNone(decode((321,445),target=(321,445))[0])
            self.assertIsNone(decode((94,198))[0])
            self.assertIsNone(decode(FREE_PLAY,receiver=8)[0])


class PreDownFreshness(TestCase):
    def test_stale_approval_stops_before_xtest_down(self):
        import contextlib
        pointer = mock.Mock()
        now = 100*NS_MS
        example = frame(5, Image.new("RGB", (640, 480)))
        with mock.patch.object(xbutton, "recorder", return_value=contextlib.nullcontext(pointer)), \
                mock.patch.object(xbutton, "record_scope"), mock.patch.object(xbutton.time, "monotonic_ns", return_value=now):
            with self.assertRaisesRegex(Unobserved, "input_scope"):
                xbutton.actuate(object(), lambda: example, lambda: None, target=FREE_PLAY)
        pointer.send.assert_not_called()
        pointer._send_unchecked.assert_not_called()


class Clock:
    def __init__(self):
        self.now = 10*NS_MS

    def monotonic_ns(self):
        return self.now

    def monotonic(self):
        return self.now/1_000_000_000

    def sleep(self, seconds):
        self.now += round(seconds*1_000_000_000)


class RouteAdapter(TestCase):
    def test_one_release_on_current_hover_then_no_further_input(self):
        ref, (neutral, hover, selected, _) = suite()
        clock = Clock()
        moves, clicks = [], []

        class Owned:
            role = "port"
            image = neutral
            def check(self):
                pass
            def grab(self):
                clock.sleep(.007)
                return self.image

        window = Owned()

        def move(receiver, verb, x, y):
            self.assertIs(receiver, window)
            self.assertEqual(verb,"mousemove")
            moves.append((int(x),int(y)))
            if moves[-1] == FREE_PLAY:
                window.image = hover

        def actuate(receiver, approve, checkpoint, sample, *, target):
            self.assertIs(receiver,window)
            self.assertEqual(target,FREE_PLAY)
            before = approve()
            clicks.append(target)
            n = clock.now//NS_MS
            press = Interval(clock.now+NS_MS,clock.now+3*NS_MS)
            release = Interval(clock.now+60*NS_MS,clock.now+62*NS_MS)
            clock.sleep(.065)
            self.assertGreater(clock.now, n*NS_MS)
            window.image = selected
            return before, (press,release), [sample()]

        with mock.patch.object(pair,"time",clock), mock.patch.object(pair,"record_scope"), \
                mock.patch.object(pair.Window,"command",move), mock.patch.object(pair,"actuate",actuate):
            self.assertEqual(pair.route(window,ref,"port",lambda:None),pair.DIRECT)
            self.assertEqual(moves,[(639,479),FREE_PLAY])
            self.assertEqual(clicks,[FREE_PLAY])

    def test_refusal_does_not_send_input(self):
        ref, (title, _, _, _) = suite()
        clock = Clock()
        window = mock.Mock(role="port")

        def grab():
            clock.sleep(.009)
            return title

        window.grab = grab
        with mock.patch.object(pair,"time",clock), mock.patch.object(pair,"record_scope"), \
                mock.patch.object(pair.Window,"command"), mock.patch.object(pair,"actuate") as send:
            with self.assertRaisesRegex(Unobserved, "title_freeplay_hover"):
                pair.route(window,ref,"port",lambda:None)
            send.assert_not_called()
