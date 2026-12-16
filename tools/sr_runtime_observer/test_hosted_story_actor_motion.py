"""Generated checks for the PC1162 original-only receiver and opt-in side evidence."""
import io
import struct
import unittest
from unittest.mock import Mock, patch
from contextlib import nullcontext

import hosted_story_actor_motion as m
import native_story_trigger as native_story
import opening_a01_first_actor as actor
from opening_escape_stable import Unobserved
from test_opening_a01_first_actor import Route
from test_native_story_trigger import NativeStoryFixture


class ActorMotion(unittest.TestCase):
    def test_exact_native_mode_and_placed_stages(self):
        avg,_,code,mem,pins = NativeStoryFixture().fixture(1,1162,1,0)
        stage,sub,tw = 0x731000,0x732000,0x733000
        p = lambda value: struct.pack("<I",value)
        mem.update({
            0x5E13D4:b"\0",0x5FD114:b"\0",0x5E093C:bytes((11,27,18,6)),
            m.BG:p(1260),m.ACTORS:struct.pack("<iii",-1,90,-1),
            avg+0x55:b"\x03",avg+0x88:b"\0"*8,avg+0x6c:p(stage),avg+0x74:p(sub),
            stage:p(m.STAGE_VTABLE),stage+0xa1:b"\1",stage+0xdc:p(265),
            stage+0x1b8:p(2),stage+0x1d0:p(5),
            sub:p(m.SUBWIN_VTABLE),sub+0xcc:p(tw),sub+0x1f8:p(1),
            tw:p(m.PANEL_VTABLE),tw+0x25:b"\1",tw+0x68:struct.pack("<4i",559,0,81,26),
        })
        with patch.object(native_story,"CODE_PIN",pins):
            self.assertEqual(m.stable_native(lambda addr,n:mem.get(addr,b"")),(avg,stage,sub,tw,bytes((11,27,18,6))))
            self.assertEqual(m.stable_native(lambda addr,n:mem.get(addr,b""),diagnostic=True),
                             (avg,stage,sub,tw,bytes((11,27,18,6))))
            for addr,bad,field in (
                (0x5E13D4,b"\1","novel"),(0x5FD114,b"\1","profile"),
                *((0x5E093C,bytes(wrong),"calendar") for wrong in (
                    (11,27,18,0),(11,27,18,5),(11,27,18,7),(11,27,18,60),(11,27,18,255),
                    (11,28,18,6),(10,27,18,6),(11,27,17,6),(11,27,19,6))),
                (m.BG,p(265),"stage_id"),
                (m.ACTORS,struct.pack("<iii",-2,90,-1),"actors"),(avg+0x55,b"\x02","avg_mode"),
                (avg+0x88,p(2)+p(2),"modal"),(avg+0x6c,p(avg),"stage_owner"),
                (avg+0x74,p(avg),"subwin_owner"),(sub+0xcc,p(avg),"timewin_owner"),
                (stage+0xa1,b"\3","stage_mode"),(stage+0xdc,p(264),"stage_art"),
                (stage+0x1b8,p(1),"place"),(stage+0x1d0,p(0),"weather"),
                (sub+0x1f8,p(0),"wait_panel"),(tw+0x25,b"\0","time_visible"),
                (tw+0x68,struct.pack("<4i",560,0,81,26),"time_geometry"),
            ):
                with self.subTest(field=field):
                    wrong = {**mem,addr:bad}
                    want = "actor_effect_native_" + field
                    self.assertEqual(m.stable_native(lambda a,n:wrong.get(a,b""),diagnostic=True),want)
                    self.assertIsNone(m.stable_native(lambda a,n:wrong.get(a,b"")))
                    wrong[code]=b"\0"*3584
                    self.assertEqual(m.stable_native(lambda a,n:wrong.get(a,b""),diagnostic=True),
                                     "actor_effect_native_wait_unverified")
            # First snapshot's calendar mismatch is not sufficient if the
            # pinned second snapshot hits a different gate.
            changed = {**mem,0x5E093C:bytes((11,27,18,1))}
            def torn(addr,size):
                if addr == code:
                    changed[0x5E093C]=mem[0x5E093C]
                    changed[avg+0x55]=b"\x02"
                return changed.get(addr,b"")
            self.assertEqual(m.stable_native(torn,diagnostic=True),"actor_effect_native_wait_unverified")
            for addr,bad in (
                (0x5E13D4,b"\1"),(0x5FD114,b"\1"),(0x5E093C,bytes((11,27,18,30))),
                (avg+0x55,b"\x02"),(avg+0x88,p(2)+p(2)),(stage+0xa1,b"\3"),
                (stage+0xdc,p(264)),(stage+0x1d0,p(0)),(tw+0x25,b"\0"),
                (tw+0x68,struct.pack("<4i",560,0,81,26)),(code,b"\0"*3584),
                (avg+0x6c,p(avg)),(m.ACTORS,struct.pack("<iii",-1,89,-1)),
            ):
                with self.subTest(addr=addr):
                    changed = {**mem,addr:bad}
                    self.assertIsNone(m.stable_native(lambda a,n:changed.get(a,b"")))

    def test_tail_has_two_cursors_and_does_not_widen_passive_reader(self):
        for pc in (1162,1184,1206):
            avg,vm,code,mem,pins = NativeStoryFixture().fixture(1,pc,1,0)
            stage,sub,tw = 0x731000,0x732000,0x733000
            p = lambda value: struct.pack("<I",value)
            mem.update({
                0x5E13D4:b"\0",0x5FD114:b"\0",0x5E093C:bytes((11,27,18,6)),
                m.BG:p(1260),m.ACTORS:struct.pack("<iii",-1,90,-1),
                avg+0x55:b"\x03",avg+0x88:b"\0"*8,avg+0x6c:p(stage),avg+0x74:p(sub),
                stage:p(m.STAGE_VTABLE),stage+0xa1:b"\1",stage+0xdc:p(265),
                stage+0x1b8:p(2),stage+0x1d0:p(5),
                sub:p(m.SUBWIN_VTABLE),sub+0xcc:p(tw),sub+0x1f8:p(1),
                tw:p(m.PANEL_VTABLE),tw+0x25:b"\1",tw+0x68:struct.pack("<4i",559,0,81,26),
            })
            read = lambda addr,n: mem.get(addr,b"")
            with patch.object(native_story,"CODE_PIN",pins):
                self.assertEqual(m.stable_native(read) is not None,pc == 1162)
                self.assertEqual(m.stable_native_actor_tail(read,pc) is not None,pc in (1162,1184))
                self.assertIsNone(m.stable_native_actor_tail(read,1184 if pc == 1162 else 1162))
                self.assertIsNone(m.stable_native_actor_tail(read,True))
                expected = (pc,(avg,stage,sub,tw,bytes((11,27,18,6)))) if pc != 1206 else "actor_tail_unexpected"
                self.assertEqual(m.native_actor_tail_witness(read),(expected,(1,avg,vm,code,len(mem[code]))))
                for addr,value in ((vm+0x68,p(pc+2)),(0x5E093C,bytes((11,27,18,7))),
                                   (m.ACTORS,struct.pack("<iii",-1,-1,-1)),(code,b"\0"*3584)):
                    changed = {**mem,addr:value}
                    self.assertIsNone(m.stable_native_actor_tail(lambda a,n:changed.get(a,b""),pc))

    def test_listener_end_receipt_is_mandatory_and_readonly(self):
        listener = object.__new__(m.PassiveActorInput)
        listener.ctrl,listener.context,listener.error,listener.state = 1,2,False,"ready"
        listener.x11,listener.xtst,listener.pair = Mock(),Mock(),Mock(invalid=False)
        listener.check_clear = Mock()
        def drain(_):
            self.assertIn(listener.state,("ending","ended"))
            listener.state = "ended"
        listener.pump = Mock(side_effect=drain)
        listener.finish()
        listener.xtst.XRecordDisableContext.assert_called_once_with(1,2)
        self.assertGreaterEqual(listener.pump.call_count,2)
        with self.assertRaisesRegex(Unobserved,"actor_effect_input"):
            listener.send(2)
        self.assertEqual(listener.delivered_types,(2,6))
        listener.state = "ready"
        listener.pump = Mock()
        with patch("hosted_story_actor_motion.time.monotonic_ns",side_effect=(0,200_000_000,201_000_000)):
            with self.assertRaisesRegex(Unobserved,"actor_effect_input"):
                listener.finish()

    def test_callback_only_receives_same_completed_route(self):
        for fault in (None,"suppress_actor","suppress_book"):
            r = Route(fault)
            side = Mock(return_value=m.refusal("actor_effect_native_wait_unverified"))
            def run():
                return actor.observe(r.proof,r.scope,r.acquire,r.click,lambda:None,
                                     clock=lambda:r.now,sleep=r.sleep,passive_effects=side)
            if fault:
                with self.assertRaises(Unobserved):
                    run()
                side.assert_not_called()
            else:
                row = run()
                self.assertEqual(row["stage"],actor.SUCCESS)
                self.assertEqual(row["effects"]["status"],"NOT_RUN")
                side.assert_called_once()
                self.assertEqual(r.steps,list(actor.WAITS[:-1]))
                event, = side.call_args.args
                self.assertIs(event.scope,r.scope)
                self.assertEqual((event.before,event.after),(1162,1162))

    def test_strict_scoped_report_defaults_and_rejects_payload(self):
        result = {**m.NOT_RUN,"status":"PARTIAL",
                  "effects":{**m.NOT_RUN["effects"],"blink":"OBSERVED"}}
        row = {"status":"OBSERVED","stage":actor.SUCCESS,"effects":result}
        path = Mock()
        path.open.side_effect = lambda *_: io.BytesIO()
        self.assertEqual(m.validate(result),result)
        self.assertIsNone(actor.published(2,path,lambda _:row))
        self.assertEqual(actor.published(2,path,lambda _:row,effects=True),row)
        self.assertIsNone(actor.published(0,path,lambda _:row,effects=True))
        old = {**row,"effects":actor.EFFECT_STATUS}
        self.assertEqual(actor.published(2,path,lambda _:old),old)
        self.assertIsNone(actor.published(2,path,lambda _:old,effects=True))
        for bad in ({**result,"path":"private"}, {**result,"matrix":"PASS"},
                    {**result,"status":"OBSERVED"}, {**result,"reason":"private"},
                    {**result,"effects":{**result["effects"],"phase":1}}):
            self.assertIsNone(m.validate(bad))

    def test_sidecar_requires_owned_uncovered_stable_receiver(self):
        r = Route()
        terminal = []
        actor.observe(r.proof,r.scope,r.acquire,r.click,lambda:None,clock=lambda:r.now,sleep=r.sleep,
                      passive_effects=lambda f:terminal.append(f) or m.NOT_RUN)
        frame, = terminal
        class Receiver:
            xid = 102
            desktop_binding = (100,101)
        window = Receiver()
        native = Mock()
        listen = Mock()
        def drain(_):
            r.now+=1_000_000
        listen.pump.side_effect=drain
        owner = Mock()
        with (patch.object(m,"VirtualOpeningWindow",Receiver),
              patch.object(m,"recorder",return_value=nullcontext(listen)),
              patch.object(m,"_bind"),
              patch.object(m,"Display") as display,
              patch.object(m,"checked_hierarchy",return_value=False) as hierarchy,
              patch.object(m,"stable_native",return_value=(1,2,3,4)) as stable):
            display.return_value.grab.return_value = frame.image.tobytes()
            run=lambda:m.capture_motion(window,native,r.scope,frame,lambda:None,owner,
                                        clock=lambda:r.now,sleep=r.sleep)
            out=run()
            self.assertEqual(out["effects"],dict.fromkeys(m.EFFECTS,"NOT_RUN"))  # Entire take frozen.
            self.assertEqual(out["status"],"NOT_RUN")
            self.assertEqual(owner.call_count,2)
            listen.finish.assert_called_once()
            hierarchy.return_value=True
            self.assertEqual(run()["reason"],"actor_effect_bracket")
            hierarchy.return_value=False
            identity=(1,2,3,4,bytes((11,27,18,6)))
            shifted=(1,2,3,4,bytes((11,27,18,7)))
            stable.side_effect=[identity]*8+[shifted]
            self.assertEqual(run()["reason"],"actor_effect_bracket")
            stable.side_effect=None
            stable.return_value=None
            self.assertEqual(run()["reason"],"actor_effect_native_wait_unverified")
            listen.send.assert_not_called()
