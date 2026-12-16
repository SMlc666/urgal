"""Real generated child/pipe/private file; injected owned X readback only."""
from dataclasses import replace
import os
from pathlib import Path
import secrets
import tempfile
import time
import unittest
from unittest.mock import patch

import check_a01_seed_private_channel as fixture
from hosted_port_room_route import RoomProjection
import opening_a01_actor_tail_bridge as bridge
from opening_escape_stable import Interval, NS_MS
import opening_a01_port_seed_transfer as host
from test_opening_a01_port_batch_readbacks import Rehearsal


class ChannelCase(unittest.TestCase):
    def run_case(self, fault, *, misplaced_receiver=False, redraw=False, nonce=None, tape=None, replay=None):
        with tempfile.TemporaryDirectory(prefix="urgal-seed-fixture-") as folder:
            path=Path(folder).resolve()/"letter-state"
            nonce=secrets.token_hex(16).encode("ascii") if nonce is None else nonce
            if replay is not None:
                self.assertEqual(fault,"replayed_ack")
                with os.fdopen(os.open(path.parent/"fixture-replayed-wire",os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600),
                               "wb") as file:
                    file.write(replay)
            # Build unrelated generated images before opening the 72 ms
            # freshness window; never extend a stale legacy generation.
            h=Rehearsal()
            app=fixture.spawn(path.parent,nonce,fault)
            try:
                self.assertEqual(fixture.read_line(app.stdout.fileno(),time.monotonic_ns()+3_000_000_000),
                                 b"READY 0\n")
                h.window.expected_pid=app.pid+int(misplaced_receiver)
                actual=RoomProjection(path,nonce.decode("ascii"),actor_motion=True,env12_enabled=True)
                self.assertEqual(actual.read("actor"),1162)
                now=time.monotonic_ns()
                anchor=replace(h.closed.terminal,interval=Interval(now-2*NS_MS,now-NS_MS))
                closed=replace(h.closed,projection=actual,terminal=anchor,done_ns=now)
                channel=fixture.SeedChannel(app,path,nonce,lambda row:row is closed)
                minted=[]
                read_line=fixture.read_line

                def record_wire(fd,end_ns):
                    data=read_line(fd,end_ns)
                    if tape is not None:
                        tape.append(data)
                    return data

                def ask(row):
                    result=channel.request(row)
                    minted.append(result)
                    if redraw: h.page=1
                    return result

                with (patch.object(host,"record_scope",h.win_scope),
                      patch.object(bridge,"checked_hierarchy",side_effect=h.hierarchy),
                      patch.object(h.owner,"check",h.owner_check),
                      patch.object(fixture,"read_line",side_effect=record_wire)):
                    score=host.qualify_seed(closed,ask,verify_transfer=channel.verifies,
                        verify_process=lambda:fixture.need(fixture.child_alive(app),"fixture_process"),
                        clock=time.monotonic_ns)
                self.assertIsNone(channel.request(closed),"no second request")
                self.assertTrue(minted)
                if minted[0] is not None:
                    self.assertTrue(channel.verifies(minted[0]))
                    self.assertFalse(channel.verifies(replace(minted[0])))
                channel.close()
                self.assertFalse(channel.verifies(minted[0]))
                self.assertEqual(h.r.issued,[])
                self.assertEqual(h.r.delivered,[])
                return score,h.path_log,path.read_bytes()
            finally:
                fixture.stop(app)

    def test_real_generated_child_and_scoped_private_stream(self):
        score,path,line=self.run_case("ok")
        self.assertEqual(score,{"status":"OBSERVED","stage":"port_seed_transfer"})
        self.assertEqual(path,["hierarchy","owned_app_rgb888","hierarchy"])
        self.assertTrue(line.endswith(b" 20 actor wait 1162"))

    def test_cannot_credit_same_text_or_competing_proof(self):
        for fault,stage in (("wrong_challenge","receipt"),("wrong_pid","receipt"),
                             ("duplicate_ack","receipt"),("stale_file","wait"),
                             ("wrong_file_nonce","wait")):
            with self.subTest(fault=fault):
                score,path,_=self.run_case(fault)
                self.assertEqual(score,{"status":"NOT_RUN","stage":f"seed_transfer_{stage}"})
                self.assertNotIn("owned_app_rgb888",path)

    def test_changed_visible_body_and_disparate_child_do_not_qualify(self):
        score,path,_=self.run_case("ok",redraw=True)
        self.assertEqual(score,{"status":"NOT_RUN","stage":"seed_transfer_optics"})
        self.assertIn("owned_app_rgb888",path)
        score,path,line=self.run_case("ok",misplaced_receiver=True)
        self.assertEqual(score,{"status":"NOT_RUN","stage":"seed_transfer_receipt"})
        self.assertEqual(path,[])
        self.assertTrue(line.endswith(b" 19 actor wait 1162"))


    def test_literal_prior_reply_replayed_from_new_real_child(self):
        # Reuse even the same fixture nonce and same generated legacy
        # packet/body. The second child really emits the *first child's*
        # exact reply bytes on its own inherited pipe and never rewrites
        # the stale file. The new request can mint no transfer proof.
        nonce=secrets.token_hex(16).encode("ascii")
        old=[]
        real,_,first_line=self.run_case("ok",nonce=nonce,tape=old)
        self.assertEqual(real["status"],"OBSERVED")
        self.assertTrue(first_line.endswith(b" 20 actor wait 1162"))
        self.assertEqual(len(old),1)
        new=[]
        result,path,stale=self.run_case("replayed_ack",nonce=nonce,replay=old[0],tape=new)
        self.assertEqual(new,old)
        self.assertTrue(stale.endswith(b" 19 actor wait 1162"))
        self.assertEqual(result,{"status":"NOT_RUN","stage":"seed_transfer_receipt"})
        self.assertEqual(path,[])
