import unittest
from unittest.mock import patch
from dataclasses import replace
from PIL import Image
from opening_actor_effects import EFFECTS, MS, NATIVE_WAIT, WAIT, evaluate
from opening_a01_env12 import Sample
from opening_escape_stable import Interval
import test_opening_actor_effects as effects_test
import opening_native_actor_passive as mod
def run(case=None, *, verified_cohort=None, **scene_opts):
  with patch.object(effects_test,"REGIONS",mod.REGIONS):
    take=effects_test.scene(**scene_opts)
  if case=="cross_talk":
    def paint(box, marks):
      x,y,r,b=box
      a=bytearray(bytes((42,51,62))*((r-x)*(b-y)))
      for px,py in marks:
        i=3*(py*(r-x)+px)
        a[i:i+3]=b"\xe1\xe1\xe1"
      return bytes(a)
    def cotoggle(frame,n):
      on=n%28 in range(8,12)
      blink=[(x,5) for x in range(2,10)] if on else []
      rain=[(x,y) for x in (5,13,21) for y in range(8,25)] if on else []
      c=frame.crops
      return replace(frame,crops=(paint(mod.REGIONS[0],blink),c[1],paint(mod.REGIONS[2],rain),*c[3:]))
    take=replace(take,frames=tuple(cotoggle(f,n) for n,f in enumerate(take.frames)))
  t=take.frames
  scope=object()
  now=[50*MS]
  index=[0]
  anchor=mod.Endpoint(scope,Interval(49*MS,50*MS))
  def sample():
    n=index[0]
    index[0]+=1
    row=t[n%len(t)]
    frame=Image.new("RGB",(640,480))
    for box,crop in zip(mod.REGIONS,row.crops):
      x,y,r,b=box
      frame.paste(Image.frombytes("RGB",(r-x,b-y),crop),(x,y))
    start=now[0]
    now[0]+=MS
    return Sample(object() if case=="wrong_lease" and n==7 else scope,
        Interval(start,now[0]),NATIVE_WAIT,
        (None if case=="torn" and n==7 else WAIT if case=="port_clock" and n==7 else NATIVE_WAIT),frame)
  def sleep(_): now[0]+=32*MS
  return mod.passive(anchor,sample,lambda lease:lease is anchor and (case!="identity_lost" or index[0]==0),lambda:None,clock=lambda:now[0],sleep=sleep,verified_cohort=verified_cohort)
class NativePassiveAdapterTest(unittest.TestCase):
    def test_independent_generated_samples(self):
        self.assertEqual(run()["effects"],dict.fromkeys(EFFECTS,"OBSERVED"))

    def test_frozen_channel_is_not_absent(self):
        for key in EFFECTS:
            with self.subTest(channel=key):
                out=run(missing=key)
                self.assertEqual(out["status"],"PARTIAL")
                self.assertEqual(out["effects"],{x:"NOT_RUN" if x==key else "OBSERVED" for x in EFFECTS})

    def test_cohort_witness_only_for_qualified_checked_result_identity(self):
        witnessed=[]
        verify=lambda endpoint,result:witnessed.append((endpoint,result))
        result=run(missing="feather",verified_cohort=verify)
        self.assertEqual(result["status"],"PARTIAL")
        self.assertIs(witnessed[0][1],result)
        for case,args in (("identity_lost",{}),("torn",{}),(None,{"global_flash":True})):
            witnessed.clear()
            self.assertEqual(run(case,verified_cohort=verify,**args)["status"],"NOT_RUN")
            self.assertEqual(witnessed,[])

    def test_role_and_stage_are_bracketed(self):
        self.assertEqual(run("wrong_lease")["reason"],"actor_effect_scope")
        self.assertEqual(run("identity_lost")["reason"],"actor_effect_scope")
        self.assertEqual(run("torn")["reason"],"actor_effect_bracket")
        self.assertEqual(run("port_clock")["reason"],"actor_effect_bracket")
        port_timed = replace(effects_test.scene(), role="original")
        self.assertEqual(evaluate(port_timed,verify_take=lambda _:True)["reason"],
                         "unverified_passive_cohort")

    def test_morphology_and_controls(self):
        self.assertEqual(run(global_flash=True)["reason"],"changed_control_regions")
        self.assertEqual(run(rain_noise=True)["effects"]["window_rain"],"NOT_RUN")
        self.assertEqual(run(colon_noise=True)["effects"]["colon"],"NOT_RUN")

    def test_cross_talk_does_not_credit_blink_or_rain(self):
        out=run("cross_talk")
        self.assertEqual(out["effects"],{"blink":"NOT_RUN","feather":"OBSERVED",
                                         "window_rain":"NOT_RUN","colon":"OBSERVED"})
