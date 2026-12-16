"""Generated fixtures are not original game or dual live observations."""
import contextlib
import sys
from unittest import TestCase, mock

from PIL import Image

import opening_free_play_first_note as gameplay
import opening_free_play_pair as selection
import opening_letter_x11 as button
from opening_escape_stable import Interval, NS_MS, Unobserved
from opening_free_play_selector import FreePlaySelector
from test_opening_free_play_pair import Clock, frame, suite
from test_opening_free_play_selector import paint, references
from xrecord_escape import FROM_SERVER, PACKET


def texture(size, seed):
    return Image.frombytes("RGB", size, bytes(
        v for y in range(size[1]) for x in range(size[0])
        for v in (33+(x*3+y+seed)%128, 29+(x+y*5+seed)%146, 33+(x+y+seed)%125)
    ))


class Generated:
    def __init__(self):
        self.selector, (_, _, self.selected, _) = suite()
        _, wrong, empty, locked = references()
        for x in range(275, 309):
            for y in range(434, 453):
                self.selected.putpixel((x,y), (210+x*y%23, 185+y*11%30, 24+x*23%32))
        self.selector.selector = FreePlaySelector(self.selected,wrong,empty,locked)
        self.focuses = []
        for col in range(3):
            focus = self.selected.copy()
            paint(focus, gameplay.PLAY_CROP, (198+col*18, 210-col*36, 21+col))
            for x in range(275, 299):
                for y in range(434, 456):
                    focus.putpixel((x,y), (242-(x+col*y+x*y)%19, y*13%200, x*11%200))
            self.focuses.append(focus)
        self.art = texture((640,300),10)
        self.wrong = Image.new("RGB",(640,300),(211,12,239))
        self.staff = texture((486,180),2)
        self.key = (2,253,1)
        self.stem = Image.new("RGB",(135,132),self.key)
        self.letter = Image.new("RGB",(270,69),self.key)
        self.inks = []
        # An irregular non-chart invented glyph; colors differ in both passes.
        for im,u,v,part,width in ((self.stem,27,66,1,61),(self.letter,162,0,2,23)):
            cols = {}
            for h in range(width):
                for w in range(27):
                    if (w or h) and (w*h+w*5+h*3+part)%17 < 4:
                        c = (220 + (h+w)%34, 202 + (h+w*7)%34, 180 + (h*w)%53) if part == 1 else (
                            230 + (h+w*2)%25, (h*w)%79, 230 + (h+w)%25)
                        im.putpixel((u+w,v+h),c)
                        cols[w,h] = c
            self.inks.append(cols)
        self.ref = gameplay.References(self.selected,locked,self.focuses,self.art,self.wrong,
                                       self.staff,self.stem,self.letter)

    def sample(self, x=None, *, bg=gameplay.ART, sheet=True, rgb565=False, draws=(0,1)):
        out = Image.new("RGB",(640,480),(12,20,32))
        if bg == gameplay.ART:
            out.paste(self.art,(0,0))
        elif bg == gameplay.WRONG:
            out.paste(self.wrong,(0,0))
        elif bg == gameplay.OTHER:
            out.paste(texture((640,300),137),(0,0))
        if sheet:
            out.paste(self.staff,(154,300))
        if x is not None:
            for part in draws:
                for (u,v),color in self.inks[part].items():
                    if x+u < 640:
                        out.putpixel((x+u,345+v),color)
        return out.point([i&248 for i in range(256)]+[i&252 for i in range(256)]+
                         [i&248 for i in range(256)]) if rgb565 else out


class Optical(TestCase):
    @classmethod
    def setUpClass(cls):
        cls.g = Generated()

    def make(self, before=None):
        before = self.g.selected if before is None else before
        return gameplay.Scorer(self.g.ref,self.g.selector.selector,frame(30,before),
                               Interval(46*NS_MS,52*NS_MS),Interval(104*NS_MS,110*NS_MS))

    def prime(self, score, image=None):
        image = self.g.sample() if image is None else image
        for t in (125,180,232,284):
            self.assertIsNone(score.push(frame(t,image)))
        self.assertTrue(score.armed)

    def timeout(self, score, from_ms, image):
        for t in range(from_ms,27000,110):
            self.assertIsNone(score.push(frame(t,image)))
        return score.finish()

    def note(self, score, x_values=(631,622,612), *, bg=gameplay.ART, start=345, rgb565=False,
             draws=(0,1), interval=60):
        for i,x in enumerate(x_values):
            result = score.push(frame(start+i*interval,self.g.sample(x,bg=bg,rgb565=rgb565,draws=draws)))
            if result:
                return result
        return None

    def test_clipped_entry_followed_by_two_ordered_interior_moves(self):
        for rgb565 in (False,True):
            with self.subTest(rgb565=rgb565):
                score = self.make()
                self.assertIsNone(score.push(frame(113,self.g.selected,width=8)))
                self.prime(score,self.g.sample(rgb565=rgb565))
                self.assertEqual(self.note(score,(634,631,622,612),rgb565=rgb565),gameplay.RESULTS[gameplay.ART])
                self.assertEqual(score.finish(),gameplay.RESULTS[gameplay.ART])
                with self.assertRaisesRegex(Unobserved,"gameplay_capture_clock"):
                    score.push(frame(600,self.g.sample()))

    def test_note_proof_without_correct_above_staff_art_separate_outcome(self):
        for bg in (gameplay.BLANK, gameplay.WRONG, gameplay.OTHER):
            with self.subTest(bg=bg):
                score = self.make()
                self.prime(score,self.g.sample(bg=bg))
                self.assertEqual(self.note(score,bg=bg),gameplay.RESULTS[bg])

    def test_stem_glyph_staff_and_note_activity_are_independent(self):
        for draw in ((0,), (1,)):
            score = self.make()
            self.prime(score)
            self.assertIsNone(self.note(score,(631,622,612,603,595),draws=draw))
            self.assertEqual(self.timeout(score,650,self.g.sample()), gameplay.WRONG_NOTE_ORDER)
        no_note = self.make()
        self.prime(no_note)
        self.assertEqual(self.timeout(no_note,350,self.g.sample()),gameplay.NO_NOTE)
        no_sheet = self.make()
        no_sheet.push(frame(125,self.g.sample(623,sheet=False)))
        self.assertEqual(self.timeout(no_sheet,230,self.g.sample(610,sheet=False)),gameplay.NO_STAFF)

    def test_unverified_first_ingress_does_not_later_approve_second_or_static_l(self):
        for xs in ((624,624,624), (613,622,630), (575,565,555)):
            score = self.make()
            self.prime(score)
            self.assertIsNone(self.note(score,xs))
            score.push(frame(530,self.g.sample()))
            self.assertIsNone(self.note(score,(631,622,612),start=590))
            self.assertEqual(self.timeout(score,780,self.g.sample()),gameplay.WRONG_NOTE_ORDER)

    def test_wrong_foreground_just_before_an_otherwise_correct_track_is_not_ignored(self):
        score = self.make()
        self.prime(score)
        wrong = self.g.sample()
        paint(wrong,(619,349,638,401),(231,20,244))
        score.push(frame(350,wrong))
        self.assertTrue(score.bad)
        self.assertIsNone(self.note(score,start=406))
        self.assertEqual(self.timeout(score,610,self.g.sample()),gameplay.WRONG_NOTE_ORDER)

    def test_black_after_arming_and_blind_intervals_cannot_be_reinterpreted(self):
        score = self.make()
        self.prime(score)
        score.push(frame(350,Image.new("RGB",(640,480))))
        self.assertIsNone(self.note(score,(631,622,612),start=400))
        self.assertEqual(self.timeout(score,610,self.g.sample()),gameplay.WRONG_NOTE_ORDER)
        for ms in (105, 270):
            score = self.make()
            with self.assertRaisesRegex(Unobserved,"gameplay_capture_clock"):
                score.push(frame(ms,self.g.sample()))
        score = self.make()
        self.prime(score)
        with self.assertRaisesRegex(Unobserved,"gameplay_capture_clock"):
            score.finish()

    def test_partial_setup_cover_and_gap_never_supply_note_evidence(self):
        score = self.make()
        score.push(frame(305,self.g.selected))
        cover = self.g.sample()
        paint(cover,(571,428,639,454),(15,9,31))
        score.push(frame(365,cover))
        self.assertFalse(score.armed)
        self.assertFalse(score.bad)
        for t in (430,485,545,605):
            score.push(frame(t,self.g.sample()))
        self.assertTrue(score.armed)
        self.assertEqual(self.note(score,start=665),gameplay.RESULTS[gameplay.ART])
        score = self.make()
        score.push(frame(305,self.g.selected))
        with self.assertRaisesRegex(Unobserved,"gameplay_capture_clock"):
            score.push(frame(500,self.g.sample()))
        score = self.make()
        self.prime(score)
        with self.assertRaisesRegex(Unobserved,"gameplay_capture_clock"):
            score.push(frame(470,self.g.selected))

    def test_play_art_is_current_enabled_and_card_specific(self):
        for i in range(3):
            self.make(before=self.g.focuses[i])
        for art in references()[1:]:
            with self.assertRaisesRegex(Unobserved,"play_unverified"):
                self.make(before=art)


class Actuation(TestCase):
    def test_default_rejects_exact_play_and_dedicated_decoder_accepts_only_exact_owner(self):
        for kind,state in ((button.BUTTON_PRESS,0),(button.BUTTON_RELEASE,button.BUTTON1_MASK)):
            def decode(coords, *, enabled, receiver=7, client=9, target=button.FREE_PLAY_START):
                raw = PACKET[sys.byteorder == "big"].pack(
                    kind,1,0,100,5,receiver,0,*coords,*coords,state,1,0,
                )
                return button.decode_button(category=FROM_SERVER,client_base=client,swapped=False,words=8,
                                            raw=raw,owner=9,window=7,root=5,target=target,
                                            free_play_continuation=enabled)[0]
            self.assertIsNone(decode((321,445),enabled=False))
            self.assertIsNone(decode((321,445),enabled=1))
            self.assertIsNone(decode((320,445),enabled=True))
            self.assertIsNone(decode((321,445),enabled=True,receiver=8))
            self.assertIsNone(decode((321,445),enabled=True,client=8))
            self.assertIsNone(decode(button.FREE_PLAY,target=button.FREE_PLAY,enabled=True))
            self.assertIsNotNone(decode((321,445),enabled=True))

    def test_stale_exact_play_approval_sends_no_down_or_cleanup(self):
        pointer = mock.Mock()
        old = frame(5,Image.new("RGB",(640,480)))
        with mock.patch.object(button,"recorder",return_value=contextlib.nullcontext(pointer)), \
                mock.patch.object(button,"record_scope"), \
                mock.patch.object(button.time,"monotonic_ns",return_value=100*NS_MS):
            with self.assertRaisesRegex(Unobserved,"input_scope"):
                button.actuate(object(),lambda:old,lambda:None,target=button.FREE_PLAY_START,
                                free_play_continuation=True)
        pointer.send.assert_not_called()
        pointer._send_unchecked.assert_not_called()

    def test_opt_in_and_successful_same_role_selector_required_before_moving_pointer(self):
        owned = mock.Mock(role="port")
        with mock.patch.object(gameplay,"selector_route") as selector, \
                mock.patch.object(gameplay,"record_scope"), mock.patch.object(gameplay,"actuate") as press, \
                mock.patch.object(gameplay.Window,"command") as move:
            with self.assertRaisesRegex(Unobserved,"input_scope"):
                gameplay.route(owned,None,None,"port",lambda:None)
            selector.assert_not_called()
            selector.return_value = selection.DIRECT
            self.assertEqual(gameplay.route(owned,None,None,"port",lambda:None,continuation=True),
                             (selection.DIRECT,"play_not_armed"))
            press.assert_not_called()
            move.assert_not_called()

    def test_route_once_then_pure_observation(self):
        g = Generated()
        clock = Clock()
        clock.now = 100*NS_MS
        moves, clicks = [], []

        class Owned:
            role = "port"

            def check(self):
                pass

            def grab(self):
                clock.sleep(.006)
                now = clock.now/NS_MS
                if not clicks:
                    return g.selected if not moves else g.focuses[1]
                elapsed = now-clicks[0]
                if elapsed < 280:
                    return g.sample()
                return g.sample(max(514,634-round((elapsed-280)/4)))

        owned = Owned()

        def move(receiver, verb, x, y):
            self.assertIs(receiver,owned)
            moves.append((verb,x,y))

        def press(receiver, approve, checkpoint, sample, *, target, free_play_continuation):
            self.assertIs(owned,receiver)
            self.assertTrue(free_play_continuation)
            self.assertEqual(target,(321,445))
            before = approve()
            n = clock.monotonic_ns()
            down, up = Interval(n+NS_MS,n+2*NS_MS),Interval(n+65*NS_MS,n+66*NS_MS)
            clock.sleep(.068)
            clicks.append(clock.now/NS_MS)
            return before,(down,up),[sample()]

        with mock.patch.object(gameplay,"selector_route",return_value=selection.OBSERVED), \
                mock.patch.object(gameplay,"record_scope"), mock.patch.object(gameplay,"time",clock), \
                mock.patch.object(gameplay.Window,"command",move), mock.patch.object(gameplay,"actuate",press):
            self.assertEqual(gameplay.route(owned,g.selector,g.ref,"port",lambda:None,continuation=True),
                             (selection.OBSERVED,gameplay.RESULTS[gameplay.ART]))
        self.assertEqual(moves,[("mousemove","321","445")])
        self.assertEqual(len(clicks),1)
