"""Deterministic tests use generated pixels only."""
import unittest
from unittest.mock import patch

from PIL import Image

import album_common_weight as sidecar
import test_opening_album_exit as generated


NATIVE_MAX=(31,63,31)


def narrower(color):
    r,g,b=color
    return (r//8,g//4,b//8)


def x11_rgb(codes):
    # Independent implementation of checked Pillow BGR;16 expansion.
    return tuple(c*255//maximum for c,maximum in zip(codes,NATIVE_MAX))


def operation(a,b,n,model):
    if model=="packed":
        left,right=narrower(a),narrower(b)
    else:
        left,right=a,b
    out=tuple((x*(128-n)+y*n)//128 for x,y in zip(left,right))
    if model=="rgb888":
        return out
    return x11_rgb(out if model=="packed" else narrower(out))


class CommonWeight(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        generated.Album.setUpClass()
        cls.ref=generated.Album.ref
        # Only the standalone diagnostic is under test, not page-entry or
        # release authentication. No representational assumptions about
        # the observed role are injected via native state or time.
        cls.pts=set(cls.ref.points)|set(cls.ref.word)

    def images(self,w,model,*,heading=True,flat=None,paint=None):
        held=Image.new("RGB",(640,480))
        frame=held.copy()
        for p in self.pts:
            x,y=p
            raw=flat if flat is not None else (
                135+((x*3+y*7)%104),149+((x*5+y)%101),131+((x+y*9)%112))
            held.putpixel(p,x11_rgb(narrower(raw)) if model!="rgb888" else raw)
            target=self.ref.wait0.getpixel(p) if heading else (0,0,0)
            frame.putpixel(p,operation(raw,target,w,model))
        if paint is not None:
            for p in self.ref.word:
                frame.putpixel(p,paint)
        return held,frame

    def compare(self,original,port):
        return sidecar.classify(self.ref,*original,*port)

    def test_same_draw_565_and_888_at_identical_early_weights(self):
        for w in (16,24,40):
            for model in sidecar.NATIVE_MODELS:
                with self.subTest(w=w,model=model):
                    self.assertEqual(self.compare(self.images(w,model),self.images(w,"rgb888")),
                                     "both_heading")

    def test_late_heading_without_different_draw_phase_is_detectable(self):
        original=self.images(16,"packed",heading=False)
        port=self.images(16,"rgb888")
        self.assertEqual(self.compare(original,port),"original_heading_absent")
        self.assertEqual(self.compare(self.images(24,"packed"),self.images(24,"rgb888")),"both_heading")
        self.assertEqual(self.compare(self.images(24,"packed"),self.images(24,"rgb888",heading=False)),
                         "port_heading_absent")
        self.assertEqual(self.compare(self.images(24,"packed",heading=False),
                                      self.images(24,"rgb888",heading=False)),"both_heading_absent")

    def test_mismatch_stationary_invalid_and_ambiguous_are_not_evidence(self):
        p=self.images(16,"rgb888")
        self.assertEqual(self.compare(self.images(20,"packed"),p),"different_weight")
        self.assertEqual(self.compare(self.images(0,"packed"),p),"weight_unverified")
        self.assertEqual(self.compare(self.images(64,"packed"),self.images(64,"rgb888")),"weight_unverified")
        self.assertEqual(self.compare((Image.new("RGB",(1,1)),p[1]),p),"weight_unverified")
        self.assertEqual(self.compare(self.images(16,"packed",flat=(0,0,128)),p),"weight_ambiguous")
        self.assertEqual(self.compare(self.images(16,"packed",flat=(24,30,42)),p),"weight_unverified")
        self.assertEqual(self.compare(self.images(16,"packed",paint=(255,0,0)),p),"heading_unverified")

    def test_heading_pixels_never_participate_in_weight_inference(self):
        initial=self.images(16,"packed")
        alternative=self.images(16,"packed",paint=(255,0,0))
        ref=self.ref
        original=sidecar._phase
        def checked(held,frame,points,models):
            self.assertTrue(points)
            self.assertTrue(all(not(384<=x<624 and 392<=y<464) for x,y in points))
            return original(held,frame,points,models)
        with patch.object(sidecar,"_phase",side_effect=checked):
            self.assertEqual(self.compare(initial,self.images(16,"rgb888")),"both_heading")
            self.assertEqual(self.compare(alternative,self.images(16,"rgb888")),"heading_unverified")


if __name__=="__main__":
    unittest.main()
