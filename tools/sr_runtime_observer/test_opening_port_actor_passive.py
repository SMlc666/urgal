"""Generated scoped actor optical controls. No original launch or PNG fixtures."""
import ctypes as c
from dataclasses import replace
import unittest
from unittest.mock import Mock, patch
from PIL import Image, ImageDraw

import opening_port_actor_passive as m
from hosted_story_actor_motion import NOT_RUN as ORIGINAL
from opening_actor_effects import EFFECTS, NATIVE_WAIT, evaluate
from opening_escape_stable import Unobserved
from sr_accept import XImage
from test_opening_actor_effects import scene


class PortActorOpticalTests(unittest.TestCase):
    def test_rgb888_received_window_format(self):
        api=Mock()
        raw=c.create_string_buffer(bytes((0,0,255,0,0,255,0,0)) + bytes(640*480*4-8))
        x=XImage()
        x.width,x.height,x.xoffset,x.format,x.depth,x.byte_order,x.bits_per_pixel=640,480,0,2,24,0,32
        x.red_mask,x.green_mask,x.blue_mask,x.bytes_per_line=0xff0000,0xff00,0xff,2560
        x.data=c.addressof(raw)
        ptr=c.pointer(x)
        api.XGetImage.return_value=ptr
        image=m._pixels(api,None,7)
        self.assertEqual(list(image.crop((0,0,2,1)).getdata()),[(255,0,0),(0,255,0)])
        api.XDestroyImage.assert_called_once_with(ptr)
        x.depth=16
        with self.assertRaisesRegex(Unobserved,"port_actor_image"):
            m._pixels(api,None,7)
        self.assertEqual(api.XDestroyImage.call_count,2)

    def test_book_requires_independent_recurring_pose(self):
        good=m.Book()
        stale=m.Book()
        dark=m.Book()
        image=Image.new("RGB",m.SIZE,(10,10,10))
        ImageDraw.Draw(image).rectangle((615,455,624,465),fill=(255,255,255))
        second=image.copy()
        ImageDraw.Draw(second).rectangle((625,456,627,458),fill=(255,255,255))
        for k in range(18):
            good.add(image if k%3 else second)
            stale.add(image)
            dark.add(Image.new("RGB",m.SIZE,(10,10,10)))
        self.assertTrue(good.live())
        self.assertFalse(stale.live())
        self.assertFalse(dark.live())

    def test_role_controls_static_detection_separately(self):
        for frozen in EFFECTS:
            orig=scene(missing=frozen)
            port=replace(orig,role="port")
            found=evaluate(port,verify_take=lambda x:x is port,classify_static=True)
            self.assertEqual(found["status"],"PARTIAL")
            self.assertEqual(found["effects"],{k:"STATIC" if k==frozen else "OBSERVED" for k in EFFECTS})
            orig=replace(orig,role="original",stage=NATIVE_WAIT,frames=tuple(
                replace(f,before=NATIVE_WAIT,after=NATIVE_WAIT) for f in orig.frames))
            self.assertEqual(evaluate(orig,verify_take=lambda x:x is orig,classify_static=True)["status"],"NOT_RUN")
        unknown=replace(scene(rain_noise=True),role="port")
        self.assertEqual(evaluate(unknown,verify_take=lambda x:x is unknown,classify_static=True)["effects"]["window_rain"],
                         "CHANGED_UNCLASSIFIED")

    def test_pair_never_equates_joint_presence_or_borrows_prior_scope(self):
        scope=object()
        def side(role,row):
            return m.OwnedSide(scope,role,{"status":"OBSERVED","stage":m.SUCCESS,"effects":row})
        a=side("original",{**ORIGINAL,"status":"OBSERVED","effects":dict.fromkeys(EFFECTS,"OBSERVED")})
        b=side("port",{**m.PORT_UNOBSERVED,"status":"PARTIAL","effects":{
            "blink":"STATIC","feather":"OBSERVED","window_rain":"CHANGED_UNCLASSIFIED","colon":"OBSERVED"}})
        row=m.summarize(a,b,scope)
        self.assertEqual(row["clock_policy"],"SAME_TYPED_VALUE_AT_ENDPOINT")
        self.assertEqual(row["coverage_credit"],"NONE")
        self.assertEqual(row["effects"],{"blink":"PORT_STATIC_IN_APERTURE","feather":"BOTH_OBSERVED_NOT_COMPARED",
                                         "window_rain":"PORT_CHANGED_UNCLASSIFIED","colon":"BOTH_OBSERVED_NOT_COMPARED"})
        for x,y in ((b,a),(replace(a,pair_scope=object()),b),(a,replace(b,route={**b.route,"scope":"x"})),
                    (a,replace(b,route={**b.route,"effects":m.PORT_UNOBSERVED}))):
            self.assertEqual(m.summarize(x,y,scope)["status"],"NOT_RUN")
