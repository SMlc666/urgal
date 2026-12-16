import unittest

from PIL import Image, ImageDraw

from opening_escape_stable import Acquired, Interval, NS_MS, Unobserved
from opening_letter_route import Bracket
from opening_story_clear import LABEL, observe, valid_receipt


def span(a,b):
    return Interval(a*NS_MS,b*NS_MS)


def pictures():
    clear=Image.new("L",(640,480),70)
    ink=clear.copy()
    pen=ImageDraw.Draw(ink)
    for x in (87,161,310):
        for y in (175,204):
            pen.rectangle((x,y,x+12,y+4),fill=235)
    return ink,clear


def shot(a,b,image,first=LABEL,last=LABEL):
    return Bracket(Acquired(span(a,b),image),first,last)


class ClearTests(unittest.TestCase):
    def witness(self, immediate, source, *, initial=70, base=None):
        ink,_=pictures()
        clock=[initial*NS_MS]

        def get():
            at=clock[0]//NS_MS
            clock[0]+=2*NS_MS
            frame=source(at)
            return shot(at,at+2,*frame)

        return observe(shot(1,8,ink if base is None else base),span(10,12),span(65,68),
                       immediate,get,lambda:None,clock=lambda:clock[0],
                       sleep=lambda seconds:clock.__setitem__(0,clock[0]+round(1000*seconds)*NS_MS))

    def test_first_erase_bounds_are_for_a_sample_not_a_later_confirmation(self):
        _,clear=pictures()
        first=shot(20,24,clear)
        found=self.witness([first],lambda _:(clear,LABEL,LABEL))
        self.assertEqual(found,{"first_sample_from_down_ms":[8,14],
                                "first_sample_from_up_ms":[-48,-41],"relation":"held"})
        self.assertTrue(valid_receipt(found))

    def test_release_straddle_and_post_release_are_distinct_without_guessing(self):
        _,clear=pictures()
        for initially,relation in ((shot(61,69,clear),"release_bracket"),(shot(69,70,clear),"after_release")):
            with self.subTest(relation=relation):
                self.assertEqual(self.witness([initially],lambda _:(clear,LABEL,LABEL))["relation"],relation)

    def test_black_wrong_art_old_ink_and_torn_owner_never_qualify(self):
        ink,clear=pictures()
        for image,before,after in ((Image.new("L",ink.size),LABEL,LABEL),
                                   (Image.new("L",ink.size,90),LABEL,LABEL),
                                   (ink,LABEL,LABEL),(clear,LABEL,None),(clear,None,None)):
            with self.subTest(kind=image.getextrema(),before=before,after=after):
                with self.assertRaisesRegex(Unobserved,"^story_clear_(optical_unobserved|timing_unverified)$"):
                    self.witness([],lambda _:(image,before,after))

    def test_single_false_erase_and_stale_clock_cannot_qualify(self):
        ink,clear=pictures()
        with self.assertRaisesRegex(Unobserved,"^story_clear_(optical_unobserved|timing_unverified)$"):
            self.witness([shot(20,24,clear)],lambda _:(ink,LABEL,LABEL))
        with self.assertRaisesRegex(Unobserved,"^story_clear_timing_unverified$"):
            self.witness([shot(5,8,clear)],lambda _:(clear,LABEL,LABEL))
        with self.assertRaisesRegex(Unobserved,"^story_clear_old_ink_unobserved$"):
            self.witness([],lambda _:(clear,LABEL,LABEL),base=clear)

    def test_serialized_receipt_is_finite_and_relation_agrees_with_release(self):
        row={"first_sample_from_down_ms":[5,15],"first_sample_from_up_ms":[-70,-50],"relation":"held"}
        self.assertTrue(valid_receipt(row))
        for bad in (dict(row, relation="after_release"),dict(row, first_sample_from_down_ms=[True,15]),
                    dict(row, first_sample_from_up_ms=[-200,15]),dict(row, private="/tmp/frame")):
            self.assertFalse(valid_receipt(bad))
