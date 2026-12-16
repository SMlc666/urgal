"""Generated old/new identity, projection and optical controls; no X or input."""
from contextlib import ExitStack
from dataclasses import replace
import unittest
from unittest.mock import Mock, patch

import opening_a01_actor_tail_bridge as shared
import opening_a01_port_seed_transfer as m
from opening_escape_stable import Interval
from test_opening_a01_port_batch_readbacks import Rehearsal


class SeedTransfer(unittest.TestCase):
    def run_case(self,fault=None):
        h=Rehearsal()
        r=h.r
        check_process=Mock(return_value=None)
        issued=[]
        gate_state=True

        def bind(closed):
            nonlocal gate_state
            assert closed is h.closed
            start=r.now
            r.advance(1)
            proof=m.TransferProof(closed,h.seq,h.seq+1,Interval(start,r.now))
            if fault=="foreign_receipt":
                proof=replace(proof,closed=replace(closed))
            elif fault=="same_generation":
                proof=replace(proof,first_new=proof.legacy_last)
            elif fault=="skipped_generation":
                proof=replace(proof,first_new=proof.legacy_last+2)
            elif fault=="old":
                proof=replace(proof,interval=Interval(start-1,r.now))
            elif fault=="unattested":
                gate_state=False
            elif fault=="prior_rewind":
                proof=replace(proof,legacy_last=0)
            if fault != "retained_old_packet":
                h.publish("actor wait 1162",nonce="b"*32 if fault=="wrong_nonce" else h.projection.nonce.decode("ascii"))
            issued.append(proof)
            if fault=="wrong_body":
                h.page=1
            elif fault=="torn":
                h.image_edge=lambda:h.publish("actor batch wait 1184")
            elif fault=="uncovered":
                h.cover=True
            elif fault=="ownership_lost":
                def lose():
                    nonlocal gate_state
                    gate_state=False
                h.image_edge=lose
            return proof

        report=lambda:m.qualify_seed(h.closed,bind,verify_transfer=lambda row:
                 gate_state and any(row is a for a in issued),
                 verify_process=check_process,clock=lambda:r.now)
        with ExitStack() as stack:
            for fname,fn in (("open",h._open),("fdopen",h._fdopen),("fstat",h._stat)):
                stack.enter_context(patch(f"hosted_story_clear_pair.os.{fname}",side_effect=fn))
            self.assertEqual(h.projection.read("actor"),1162)
            stack.enter_context(patch.object(m,"record_scope",h.win_scope))
            stack.enter_context(patch.object(shared,"checked_hierarchy",side_effect=h.hierarchy))
            stack.enter_context(patch.object(h.owner,"check",h.owner_check))
            if fault=="previous":
                h.projection.previous_raw=b"unbound"
            row=report()
            # Single-use PassiveClose even if the transfer fails.
            self.assertEqual(report()["status"],"NOT_RUN")
        self.assertEqual(r.issued,[])
        self.assertEqual(r.delivered,[])
        h.api.XOpenDisplay.assert_not_called()
        return row,h.path_log,len(issued)

    def test_same_receiver_new_generation_and_unchanged_pixels(self):
        score,path,calls=self.run_case()
        self.assertEqual(score,{"status":"OBSERVED","stage":"port_seed_transfer"})
        self.assertEqual(path,["hierarchy","owned_app_rgb888","hierarchy"])
        self.assertEqual(calls,1)

    def test_refuses_before_capture_without_owned_transfer(self):
        for fault,stage,called in (("previous","previous",0),("unattested","owner",1),
            ("same_generation","receipt",1),("skipped_generation","receipt",1),("old","receipt",1),
            ("foreign_receipt","receipt",1),("prior_rewind","receipt",1)):
            with self.subTest(fault=fault):
                self.assertEqual(self.run_case(fault),
                    ({"status":"NOT_RUN","stage":f"seed_transfer_{stage}"},[],called))

    def test_new_packet_is_independently_read_and_optics_not_inferred(self):
        for fault,stage in (("retained_old_packet","wait"),("wrong_body","optics"),
                            ("torn","wait"),("uncovered","capture"),("ownership_lost","owner"),
                            ("wrong_nonce","wait")):
            with self.subTest(fault=fault):
                row,path,calls=self.run_case(fault)
                self.assertEqual(row,{"status":"NOT_RUN","stage":f"seed_transfer_{stage}"})
                self.assertEqual(calls,1)
                self.assertEqual("owned_app_rgb888" in path,fault not in ("uncovered","retained_old_packet","wrong_nonce"))
