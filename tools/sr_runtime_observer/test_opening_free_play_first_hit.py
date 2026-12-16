"""Independent generated cases for a passive optical witness, not live timing."""
from unittest import TestCase

from PIL import Image

import opening_free_play_first_hit as hit
from opening_escape_stable import Interval, NS_MS, Unobserved
from test_opening_free_play_first_note import Generated, texture
from test_opening_free_play_pair import frame


class Pixels:
    def __init__(self):
        self.first = Generated()
        self.score_atlas = Image.new("RGB",(12,200))
        self.score_frame = texture((154,180),32)
        self.clef = Image.new("RGB",(64,160),(0,255,0))
        for digit in range(10):
            for y in range(20):
                for x in range(12):
                    ink = x > 1 and y > 2 and (x*3+y*(digit+3)+digit*11)%23 < 7
                    c = (238,209,177) if ink else (26,31,29)
                    self.score_atlas.putpixel((x,20*digit+y),c)
        # At a maximum phase this generated cel occludes part of the lane;
        # the optical witness may not count hidden cells in either pass.
        for y in range(15,139):
            for x in range(8,19):
                if y//9%3:
                    self.clef.putpixel((x,y),(1,1,1))
        self.ref = hit.References(self.first.ref,self.first.staff,self.first.stem,self.first.letter,
                                  self.clef,self.score_atlas,self.score_frame)

    def render(self, x=None, dy=0, value=0, *, rgb565=False, draws=(0,1), clef=True):
        result = self.first.sample()
        result.paste(self.score_frame, (0,300))
        for dx,v in ((123,value%10),(110,value//10)):
            if dx == 110 and v == 0:
                continue
            result.paste(self.score_atlas.crop((0,v*20,12,v*20+20)),(dx,360))
        if x is not None:
            for i in draws:
                for (u,w), color in self.first.inks[i].items():
                    if 163 <= x+u < 640:
                        result.putpixel((x+u,345+dy+w),color)
        if clef:
            # Independent scalar max-phase projection; not the tested helper.
            for yy in range(240):
                for xx in range(96):
                    color = self.clef.getpixel((int(xx*2/3),int(yy*2/3)))
                    if color != (0,255,0):
                        dest = (140+xx,270+yy)
                        if dest[1] < 480:
                            result.putpixel(dest,color)
        if rgb565:
            result = result.point([i&248 for i in range(256)]+[i&252 for i in range(256)]+
                                  [i&248 for i in range(256)])
        return result


class OpticalHit(TestCase):
    @classmethod
    def setUpClass(cls):
        cls.p = Pixels()

    def traces(self, offsets=(16,12,8,4,0,0,0), *, score=35, xs=(238,232,226,219,213,205,198),
               rgb565=False, draws=(0,1)):
        entry = [frame(t,self.p.first.sample(x,rgb565=rgb565)) for t,x in ((100,629),(162,616),(224,603))]
        approach = [frame(t,self.p.render(x,rgb565=rgb565)) for t,x in ((1810,258),(1853,247),(1886,241))]
        delivery = Interval(1905*NS_MS,1910*NS_MS)
        post = [frame(t,self.p.render(x,dy, score, rgb565=rgb565,draws=draws))
                for t,x,dy in zip((1916,1943,1975,2008,2040,2080,2114),xs,offsets,strict=True)]
        return entry,approach,delivery,post

    def test_exact_inclusive_source_bins_do_not_authorize_key(self):
        self.assertEqual(hit.cursor_bin(238),(869211,869651))
        self.assertEqual(hit.visible_window(242),"good_bin")
        self.assertEqual(hit.visible_window(241),"great_bin")
        self.assertEqual(hit.visible_window(235),"great_bin")
        self.assertEqual(hit.visible_window(234),"good_bin")
        self.assertEqual(hit.visible_window(255),"outside_scoring_bin")
        for wrong in (True,238.0,700,None):
            with self.assertRaisesRegex(Unobserved,"first_l_position"):
                hit.cursor_bin(wrong)

    def test_scored_bounce_requires_motion_intermediate_and_return(self):
        for score in (8,35):
            for quantized in (False,True):
                with self.subTest(score=score,quantized=quantized):
                    result = hit.measure(self.p.ref,*self.traces(score=score,rgb565=quantized))
                    self.assertEqual(result,hit.Result(hit.BOUNCE,score,"great_bin"))

    def test_vanish_flat_and_frozen_or_skipped_intermediate_are_distinct(self):
        disappear = self.traces(xs=(None,)*7)
        self.assertEqual(hit.measure(self.p.ref,*disappear).visual,hit.NO_NOTE)
        flat = self.traces(offsets=(0,)*7)
        self.assertEqual(hit.measure(self.p.ref,*flat).visual,hit.FROZEN_Y)
        for offsets in ((16,)*7,(16,16,16,0,0,0,0),(12,8,16,4,0,0,0)):
            self.assertEqual(hit.measure(self.p.ref,*self.traces(offsets)).visual,hit.INCOMPLETE_BOUNCE)
        fixed_x = self.traces(xs=(238,)*7)
        self.assertEqual(hit.measure(self.p.ref,*fixed_x).visual,hit.INCOMPLETE_BOUNCE)

    def test_stem_and_glyph_cannot_individually_claim_bounce(self):
        for blob in ((0,),(1,)):
            self.assertEqual(hit.measure(self.p.ref,*self.traces(draws=blob)).visual,hit.NO_NOTE)

    def test_no_score_wrong_score_early_bounce_or_score_switch_cannot_pass(self):
        self.assertEqual(hit.measure(self.p.ref,*self.traces((0,)*7,score=0)).visual,hit.NO_SCORE)
        with self.assertRaisesRegex(Unobserved,"first_hit_bounce_before_score"):
            hit.measure(self.p.ref,*self.traces(score=0))
        with self.assertRaisesRegex(Unobserved,"first_hit_score_order"):
            hit.measure(self.p.ref,*self.traces(score=36))
        entry,lead,edge,after = self.traces()
        after[4] = frame(2040,self.p.render(213,value=8))
        with self.assertRaisesRegex(Unobserved,"first_hit_score_order"):
            hit.measure(self.p.ref,entry,lead,edge,after)

    def test_earlier_different_note_late_or_missing_capture_is_ineligible(self):
        entry,lead,edge,after = self.traces()
        with self.assertRaisesRegex(Unobserved,"first_hit_entry"):
            hit.measure(self.p.ref,entry[:2]+[frame(224,self.p.first.sample(616))],lead,edge,after)
        with self.assertRaisesRegex(Unobserved,"first_hit_capture_clock"):
            hit.measure(self.p.ref,entry,lead,Interval(1920*NS_MS,1924*NS_MS),after)
        with self.assertRaisesRegex(Unobserved,hit.NEED_MORE):
            hit.measure(self.p.ref,entry,lead,edge,after[:4])
        lead[-1] = frame(1886,self.p.render(255))
        with self.assertRaisesRegex(Unobserved,"first_hit_baseline"):
            hit.measure(self.p.ref,entry,lead,edge,after)

    def test_non_gameplay_pixels_cannot_substitute_for_missing_note(self):
        entry,lead,edge,after = self.traces()
        after[3] = frame(2008,Image.new("RGB",(640,480)))
        with self.assertRaisesRegex(Unobserved,"first_hit_gameplay_context"):
            hit.measure(self.p.ref,entry,lead,edge,after)
