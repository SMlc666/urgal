"""Synthetic receiver and planner, real private Unix pipes, generated XRecord."""
from contextlib import contextmanager
import os
import struct
import unittest
from unittest.mock import patch

import opening_a01_port_first_graphical as first_graphical

from opening_a01_ordinary_batch_ledger import Ledger, _outline
from opening_a01_port_batch_wire import BatchWire, Binding
from opening_a01_port_five_diagnostic import Failure, parse
import opening_a01_port_five_graphical as g
from opening_escape_stable import NS_MS, Unobserved
from test_opening_a01_batch_pointer_trace import FakeServer
from xrecord_escape import KEY_PRESS, KEY_RELEASE


class Session:
    def __init__(self,fault=None):
        self.h=FakeServer("late_extra" if fault=="extra" else None)
        self.r=self.h.r
        self.bind=Binding(b"a"*32,b"b"*32,19,99,-27,41)
        self.current=(41,b"actor wait 1162")
        self.frames=[]
        self.sent=[]
        self.writes=[]
        self.retired=False
        self.phase=None
        self.fault=fault
        self.edges=_outline(self.r.plan)
        self.active=None,None
        self.diagnostic=Failure()
        self.armed_images=0
        self.pending_reads=0
        self.settled_reads=0
        self.edge1_image_reads=[]

    def model_event(self,kind,check):
        self.h.tap.prepare_dispatch(kind)
        if self.fault=="approval" and len(self.sent)==2:
            self.r.advance(200)
        check()
        self.sent.append(kind)
        if self.fault=="ack_channel" and len(self.sent)==2:
            self.wire.verify=lambda *_:False
        if self.fault=="missing" and len(self.sent)==4:
            return
        if self.fault in ("same_tick","old_tick") and len(self.sent)==3:
            delta=0 if self.fault=="same_tick" else -1
            self.h.queue.append(lambda:self.h.pointer(kind,tick=(self.h.tap._expected[2]+delta)&0xffffffff))
        else:
            self.h.queue.append(lambda:self.h.pointer(kind))

    def read_projection(self):
        if self.fault!="pending" and self.wire.phase=="acknowledged" and self.phase!="pending" and self.phase!="settled":
            ordinal,src,target,seq=self._drain(b"ACK")
            self.active=(ordinal,target)
            self.current=(seq+1,b"other")
            self.phase="pending"
            self.started=self.r.now
            self.pending_reads=0
        if self.phase=="pending" and self.active[0]==1 and (self.fault or "").startswith("within_"):
            self.pending_reads+=1
            placement=3 if self.fault=="within_before_inner" else 4
            if self.pending_reads==placement:
                increment=2 if self.fault=="within_wrong_generation" else 1
                target=self.active[1]+2 if self.fault=="within_wrong_target" else self.active[1]
                self.current=(self.current[0]+increment,b"actor batch wait %d"%target)
                if self.fault=="within_late":
                    self.r.advance(g.POST_MS+1)
            if self.fault=="within_foreign" and self.pending_reads==6:
                return b"%s %d %s"%(b"c"*32,*self.current)
        if self.phase=="pending" and self.active[0]==4:
            self.pending_reads+=1
            placement={"tear_before_inner":3,"tear_within_inner":4,"tear_after_inner":5,
                       "tear_unknown":5}.get(self.fault)
            if self.pending_reads==placement:
                increment=2 if self.fault=="tear_unknown" else 1
                self.current=(self.current[0]+increment,b"actor batch wait %d"%self.active[1])
        if self.phase=="pending" and self.active[0]==3 and (self.fault or "").startswith("join_"):
            self.pending_reads+=1
            if self.pending_reads==5:
                self.current=(self.current[0]+1,b"actor batch wait %d"%self.active[1])
                if self.fault=="join_late":
                    self.r.advance(g.POST_MS+1)
            if (self.fault=="join_generation" and self.pending_reads==6
                    or self.fault=="join_second_tear" and self.pending_reads==8):
                self.current=(self.current[0]+1,self.current[1])
            if self.fault=="join_foreign" and self.pending_reads==6:
                return b"%s %d %s"%(b"c"*32,*self.current)
        if self.phase=="settled" and self.active[0]==4 and self.fault=="tear_target_heartbeat":
            self.settled_reads+=1
            if self.settled_reads==3:
                self.current=(self.current[0]+1,self.current[1])
        return b"%s %d %s"%(self.bind.nonce,*self.current)

    def image(self):
        self.r.advance(2)
        if self.active[0]==1:
            self.edge1_image_reads.append((self.phase,self.pending_reads))
        if self.phase=="armed":
            self.armed_images+=1
            if self.fault=="source_span" and self.armed_images==1:
                self.r.advance(60)
            if self.fault=="approval_age" and self.armed_images==2:
                self.r.advance(52)
        index=len(self.wire.seen)//2
        if self.phase=="pending" and self.current[1]==b"other":
            index-=1
        if self.fault=="join_old_body" and self.active[0]==3:
            index=2
        return self.r.pages[index].copy()

    def _drain(self,kind):
        n,=struct.unpack("<I",os.read(self.rfd,4))
        row=os.read(self.rfd,n).split()
        assert row[:2]==[b"BA01",kind] and tuple(row[2:4])==(self.bind.challenge,self.bind.nonce),row
        i,src,target,seq=map(int,row[-4:])
        self.writes.append((kind,i,seq))
        return i,src,target,seq

    def marker(self, kind, i,src,target,seq):
        b=self.bind
        return b"BA01 %s %s %s %d %d %d %d %d %d %d %d"%(kind,b.challenge,b.nonce,b.pid,b.window,b.vm,b.seed,
                                                       i,src,target,seq)

    def arm_cue(self):
        i,src,target,seq=self._drain(b"ARM")
        self.phase="armed"
        self.armed_images=0
        if self.fault=="direction" and i==2:
            src,target=target,src
        if self.fault=="generation" and i==2:
            seq-=1
        if self.fault=="stale" and i==2:
            self.r.advance(1601)
        return self.marker(b"ARMED",i,src,target,seq)

    def target_cue(self):
        if self.phase=="pending" and self.fault=="join_early_marker" and self.active[0]==3 and self.pending_reads==1:
            i,target=self.active
            return self.marker(b"SETTLED",i,self.edges[i-1].source,target,self.current[0]+1)
        if self.phase=="pending" and self.r.now-self.started>=15*NS_MS:
            i,target=self.active
            step=self.edges[i-1]
            if self.current[1]==b"other":
                self.current=(self.current[0]+1,b"actor batch wait %d"%target)
            self.phase="settled"
            marker_gen=self.current[0]+int(self.fault=="join_bad_marker" and i==3)
            return self.marker(b"SETTLED",i,step.source,target,marker_gen)
        return None

    def retired_cue(self):
        i,src,target,seq=self._drain(b"END")
        assert os.read(self.rfd,1)==b""
        self.current=(seq+(2 if self.fault=="broken_retire" else 1),b"other")
        self.retired=True
        return self.marker(b"RETIRED",i,src,target,seq+1)

    @contextmanager
    def handle(self):
        lease=self.r.lease
        self.rfd,wfd=os.pipe()
        try:
            with self.h.open(5,port_five_barrier=True) as tap,os.fdopen(wfd,"wb",buffering=0) as out:
                if self.fault=="arm":
                    def refuse_arm(_kind):
                        tap._stop("batch_trace_not_ready")
                    tap.arm=refuse_arm
                self.wire=BatchWire(out,self.bind,tap,lambda *_:True,lambda:self.r.now)
                rows=g.BatchRows(lease,self.bind.nonce,self.bind.seed,self.edges,self.read_projection,
                                 lambda:None,lambda:None,self.image,lambda:self.r.now)
                ledger=Ledger(self.r.plan,lease,verify_plan=lambda p:p is self.r.plan,
                    verify_owner=lambda e:e is lease,verify_anchor=lambda a:a is self.r.anchor,
                    verify_readback=rows.verifies,verify_trace=tap.verifies,clock=lambda:self.r.now)
                yield lambda:g.drive(rows,ledger,self.r.anchor,tap,self.wire,self.model_event,
                                      self.arm_cue,self.target_cue,self.retired_cue,lambda:None,
                                      clock=lambda:self.r.now,sleep=lambda n:self.r.advance(int(n*1000)),
                                      failure=self.diagnostic)
        finally:
            os.close(self.rfd)


class PortBatchGraphicalTest(unittest.TestCase):
    def test_single_record_context_five_pairs_no_terminal_click_and_one_end_eof(self):
        f=Session()
        with f.handle() as run:
            self.assertEqual(run(),{"status":"OBSERVED","stage":"port_five_retired","verified_pairs":5,"preseed":"MODELED"})
        self.assertEqual(f.sent,[KEY_PRESS,KEY_RELEASE]*5)
        self.assertEqual([(kind,ord) for kind,ord,_ in f.writes],
                         [(kind,i) for i in range(1,6) for kind in (b"ARM",b"ACK")]+[(b"END",5)])
        self.assertTrue(f.retired)
        f.h.conn.assert_called_once()
        f.h.xt.XTestFakeButtonEvent.assert_not_called()

    def test_final_end_plus_inconsistent_private_revocation_is_not_success(self):
        f=Session("broken_retire")
        with f.handle() as run,self.assertRaisesRegex(Unobserved,"port_batch_retirement"):
            run()
        self.assertEqual(f.sent,[KEY_PRESS,KEY_RELEASE]*5)
        self.assertEqual(f.writes[-1][:2],(b"END",5))

    def test_wrong_order_stale_and_missing_or_extra_never_retry_or_finish(self):
        for fault,why,count in (("direction","port_batch_arm_echo",2),("generation","port_batch_arm_echo",2),
                                ("stale","source_cohort_unverified",2),("missing","batch_trace_late",4),
                                ("extra","batch_trace_unexpected",10)):
            with self.subTest(fault=fault):
                f=Session(fault)
                with f.handle() as run,self.assertRaisesRegex(ValueError,why):
                    run()
                self.assertEqual(len(f.sent),count)
                self.assertFalse(any(kind==b"END" for kind,_,_ in f.writes))
                self.assertFalse(f.retired)


    def test_edge_four_projection_promotion_is_never_stable_or_another_click(self):
        for fault,reason in (
            ("tear_before_inner","target_publish_before_inner"),
            ("tear_unknown","target_bracket_torn_unclassified"),
            ("tear_target_heartbeat","target_generation_advanced"),
        ):
            with self.subTest(fault=fault):
                f=Session(fault)
                with f.handle() as run,self.assertRaisesRegex(Unobserved,"^port_live_torn$"):
                    run()
                self.assertEqual(f.sent,[KEY_PRESS,KEY_RELEASE]*4)
                self.assertEqual(f.writes[-1][:2],(b"ACK",4))
                self.assertIs(f.retired,False)
                self.assertEqual(f.wire.phase,"acknowledged")
                self.assertEqual(len(f.wire.seen),8)
                self.assertEqual(f.diagnostic.detail,parse((f.diagnostic.child_row()+"\n").encode())[1])
                self.assertEqual((f.diagnostic.detail.phase,f.diagnostic.detail.edge,
                                  f.diagnostic.detail.reason),("target_pixels",4,reason))

    def test_exact_edge_three_pending_publication_can_join_without_input_or_deadline_retry(self):
        f=Session("join_positive")
        with f.handle() as run:
            self.assertEqual(run(),{"status":"OBSERVED","stage":"port_five_retired",
                                    "verified_pairs":5,"preseed":"MODELED"})
        self.assertEqual(f.sent,[KEY_PRESS,KEY_RELEASE]*5)
        self.assertEqual([(kind,i) for kind,i,_ in f.writes],
                         [(kind,i) for i in range(1,6) for kind in (b"ARM",b"ACK")]+[(b"END",5)])
        self.assertTrue(f.retired)
        self.assertIsNone(f.diagnostic.detail)

    def test_join_disagrees_or_cannot_settle_no_fourth_input(self):
        for fault,why in (
            ("join_generation","port_batch_target_packet"),
            ("join_second_tear","port_live_torn"),
            ("join_foreign","port_live_projection"),
            ("join_late","port_live_torn"),
            ("join_old_body","port_batch_target_lost"),
            ("join_early_marker","port_live_torn"),
            ("join_bad_marker","port_batch_settled_echo"),
        ):
            with self.subTest(fault=fault):
                f=Session(fault)
                with f.handle() as run,self.assertRaisesRegex(Unobserved,f"^{why}$"):
                    run()
                self.assertEqual(f.sent,[KEY_PRESS,KEY_RELEASE]*3)
                self.assertEqual(f.writes[-1][:2],(b"ACK",3))
                self.assertFalse(f.retired)

    def test_exact_edge_one_publication_within_inner_requires_fresh_target_pixels(self):
        f=Session("within_positive")
        with f.handle() as run:
            self.assertEqual(run(),{"status":"OBSERVED","stage":"port_five_retired",
                                    "verified_pairs":5,"preseed":"MODELED"})
        # The two inner projections disagree at reads 3/4. In production
        # that bracket sees None first and never even asks for X pixels.
        # Only later independently stable samples qualified the first edge.
        self.assertNotIn(("pending",3),f.edge1_image_reads)
        self.assertNotIn(("pending",4),f.edge1_image_reads)
        self.assertGreaterEqual(len(f.edge1_image_reads),2)
        self.assertEqual(f.sent,[KEY_PRESS,KEY_RELEASE]*5)
        self.assertEqual([(kind,i) for kind,i,_ in f.writes],
                         [(kind,i) for i in range(1,6) for kind in (b"ARM",b"ACK")]+[(b"END",5)])
        self.assertTrue(f.retired)

    def test_edge_one_other_inner_placements_and_bad_packets_still_refuse(self):
        for fault,why,reason in (
            ("within_before_inner","port_live_torn","target_publish_before_inner"),
            ("within_wrong_generation","port_live_torn","target_bracket_torn_unclassified"),
            ("within_wrong_target","port_batch_projection",None),
            ("within_foreign","port_live_projection",None),
            ("within_late","port_live_torn","target_publish_within_inner"),
            ("within_forged_pixels","port_live_torn","target_publish_within_inner"),
        ):
            with self.subTest(fault=fault):
                f=Session(fault)
                bracket=first_graphical._bracket

                def insert_inadmissible_image(*args):
                    r=bracket(*args)
                    if fault=="within_forged_pixels" and r.before is None and r.after==g.Wait(f.edges[0].target):
                        from dataclasses import replace
                        return replace(r,image=f.r.pages[1])
                    return r

                with patch.object(first_graphical,"_bracket",insert_inadmissible_image):
                    with f.handle() as run,self.assertRaisesRegex(Unobserved,f"^{why}$"):
                        run()
                self.assertEqual(f.sent,[KEY_PRESS,KEY_RELEASE])
                self.assertEqual(f.writes[-1][:2],(b"ACK",1))
                self.assertFalse(f.retired)
                if reason is not None:
                    detail=f.diagnostic.detail
                    self.assertEqual((detail.phase,detail.edge,detail.reason),("target_pixels",1,reason))

    def test_phase_exact_before_cleanup_and_no_inferred_input(self):
        controls=(
            ("same_tick","down_receipt","trace_same_marker_tick",2,3),
            ("old_tick","down_receipt","trace_order",2,3),
            ("approval","down_send","permission_before_send",2,2),
            ("direction","app_arm_echo","cue_unverified",2,2),
            ("missing","up_receipt","trace_late",2,4),
            ("arm","down_arm","trace_not_ready",1,0),
            ("source_span","fresh_authorize","sample_span_unverified",1,0),
            ("approval_age","fresh_preflight","approval_age_unverified",1,0),
            ("ack_channel","app_ack","transport_unverified",1,2),
            ("pending","target_pending","pending_unverified",1,2),
            ("extra","record_end","trace_order",None,10),
            ("broken_retire","app_retirement","retirement_unverified",None,10),
        )
        for fault,phase,reason,ordinal,sent in controls:
            with self.subTest(fault=fault):
                fixture=Session(fault)
                with fixture.handle() as run,self.assertRaises(ValueError):
                    run()
                first=fixture.diagnostic.detail
                fixture.diagnostic.at("role_teardown")
                fixture.diagnostic.record(OSError("private cleanup data"))
                self.assertIs(fixture.diagnostic.detail,first)
                row=parse((fixture.diagnostic.child_row()+"\n").encode())
                self.assertEqual(row[1],first)
                self.assertEqual((first.phase,first.reason,first.edge),(phase,reason,ordinal))
                self.assertEqual(len(fixture.sent),sent)


if __name__=="__main__":
    unittest.main()
