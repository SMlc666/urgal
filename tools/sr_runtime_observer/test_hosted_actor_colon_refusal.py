"""Generated port-only colon refusal receipts, with no actual X/child/game."""
from contextlib import contextmanager
from types import SimpleNamespace
import unittest
from unittest.mock import Mock,patch

import hosted_story_actor_colon as pub
import hosted_story_actor_motion as native_status
import opening_port_actor_passive as port
import hosted_port_room_route as room
import opening_live_actor_cadence as live
from opening_actor_cadence import MODE
from opening_a01_first_actor import SUCCESS
from opening_escape_stable import Unobserved
from test_opening_a01_actor_tail_bridge import PrivateRole


class Refusals(unittest.TestCase):
    def run_case(self,cause,*,exited=True):
        r=PrivateRole("port")
        clock=lambda:r.g.now
        session=live.ColonSession(clock=clock,mode=MODE,quantum_ns=0)
        with session.role("original") as slot:
            original={"status":"OBSERVED","stage":SUCCESS,"effects":native_status.NOT_RUN}
            live._route(slot,original)
        self.assertTrue(session.complete(slot,original,exited=True))
        listener=Mock(state="ready",context=9,error=False,pair=SimpleNamespace(invalid=False))
        listener.pump.side_effect=lambda _:r.g.advance(1)
        def finish():
            if cause=="record_end":
                raise Unobserved("independent fixture")
            if cause!="end_no_receipt":
                listener.state="ended"
        listener.finish.side_effect=finish

        @contextmanager
        def recorder(*_,**__):
            if cause=="recorder":
                raise RuntimeError("private string")
            try:
                yield listener
            finally:
                listener.context=0
                listener.error=cause=="cleanup"
        verify=Mock(side_effect=(None,OSError("private string")) if cause=="post_owner" else None)
        count=0
        def typed():
            nonlocal count
            count+=1
            if count==3 and cause=="sample_before":
                return None,"stale"
            if count==4 and cause=="sample_after":
                return None,"unlinked_inode"
            return 1162,None
        real=port.passive
        def collector(*a,**kw):
            if cause=="fallback":
                return {"arbitrary":"content"}
            return real(*a,**kw)

        with session.role("port") as slot:
            with patch.object(port,"recorder",recorder), \
                    patch.object(port,"checked_hierarchy",return_value=False), \
                    patch.object(port,"_pixels",return_value=r.g.pages[0]), \
                    patch.object(room.RoomProjection,"read_actor_diagnostic",side_effect=typed), \
                    patch.object(room.RoomProjection,"read",return_value=None if cause=="post_wait" else 1162), \
                    patch.object(room.OwnedScope,"check"),patch.object(port.Book,"live",return_value=cause!="book"), \
                    patch.object(port,"passive",side_effect=collector):
                effects=port.capture_motion(r.window,r.projection,r.owner,r.g.scope,r.closed.terminal,
                                            lambda:None,verify,clock=clock,sleep=r.g.sleep,cadence=slot)
            route={"status":"OBSERVED","stage":SUCCESS,"effects":effects}
            live._route(slot,route)
        self.assertEqual(session.complete(slot,route,exited=exited),exited)
        listener.send.assert_not_called()
        summary=session.summary()
        self.assertEqual(summary["colon"]["comparison"],"UNKNOWN")
        if cause!="clean":
            self.assertEqual(summary["colon"]["port"],live.MISSING)
        return summary,effects

    def test_actual_passive_paths_distinguish_samples_verify_and_fallback(self):
        for cause,why in (("sample_before","port_sample_wait_before_stale"),
                          ("sample_after","port_sample_wait_after_unlinked_inode"),
                          ("recorder","port_adapter_recorder"),
                          ("record_end","port_passive_record_end_unverified"),
                          ("end_no_receipt","port_passive_record_end_unverified"),
                          ("book","port_actor_book"),
                          ("post_owner","port_passive_post_end_owner"),
                          ("post_wait","port_passive_post_end_wait"),
                          ("cleanup","port_passive_recorder_cleanup"),
                          ("fallback","port_adapter_presence_fallback")):
            with self.subTest(cause=cause):
                summary,effects=self.run_case(cause)
                self.assertEqual(summary["port_diagnostic"],why)
                self.assertNotIn("private",str(summary))
                if cause in ("sample_before","sample_after","fallback","recorder","post_owner","record_end"):
                    self.assertIn(effects["reason"],("actor_effect_bracket","port_actor_image","port_actor_bracket"))
        clean,_=self.run_case("clean")
        self.assertNotIn("port_diagnostic",clean)

    def test_uncommitted_or_wrong_role_cannot_leak_even_fixed_detail(self):
        dropped,_=self.run_case("sample_before",exited=False)
        self.assertNotIn("port_diagnostic",dropped)
        session=live.ColonSession(mode=MODE)
        with session.role("original") as slot:
            live._port_failure(slot,"port_sample_wait_before_stale")
            self.assertIsNone(slot.failure)

    def test_public_allowlist_requires_unknown_and_verified_port_route(self):
        row=pub.fallback()
        self.assertIsNone(pub.fixed(dict(row,port_diagnostic="port_sample_wait_before_stale")))
        row["port"]={"status":"OBSERVED","stage":SUCCESS,"effects":dict(port.PORT_UNOBSERVED)}
        row["port_diagnostic"]="port_sample_wait_before_stale"
        self.assertEqual(pub.fixed(row),row)
        for value in ("port_sample_wait_before_123",None,True,{"age":73},"port_passive_sampling"):
            self.assertIsNone(pub.fixed(dict(row,port_diagnostic=value)))
        row["colon"]["port"]="CONTROL_CHANGED"
        self.assertIsNone(pub.fixed(row))
