"""Generated PC1162 reader refusals; no protected session or game launch."""
from contextlib import nullcontext
import io
import os
from pathlib import Path
import stat
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import Mock,patch

import hosted_port_room_route as room
import hosted_story_next_line_pair as report
import opening_port_actor_passive as port
from opening_escape_stable import NS_MS
from test_opening_a01_actor_tail_bridge import PrivateRole


NONCE="a"*32


class ActorReadFactors(unittest.TestCase):
    def test_same_typed_wait_can_become_stale_if_no_draw_refreshes_file(self):
        now=[100*NS_MS]
        p=room.RoomProjection(Path("/__generated_actor__"),NONCE,wall=lambda:now[0],
                              env12_enabled=True,actor_motion=True,actor_tail=True)
        def read(payload,*,seq=1,written=100,links=1,mode=0o600,fault=None,nonce=NONCE):
            raw=f"{nonce} {seq} {payload}".encode()
            stream=io.BytesIO(raw)
            stream.fileno=lambda:81
            node=SimpleNamespace(st_size=len(raw),st_uid=os.getuid(),st_mode=stat.S_IFREG|mode,
                                 st_mtime_ns=written*NS_MS,st_nlink=links)
            with patch("hosted_story_clear_pair.os.open",return_value=81,side_effect=fault), \
                    patch("hosted_story_clear_pair.os.fdopen",return_value=stream), \
                    patch("hosted_story_clear_pair.os.fstat",return_value=node):
                return p.read_actor_diagnostic()
        self.assertEqual(read("actor wait 1162"),(1162,None))
        now[0]=172*NS_MS
        self.assertEqual(read("actor wait 1162"),(1162,None))
        now[0]+=1
        # Same valid bytes/VM label with no producer refresh now refuses.
        self.assertEqual(read("actor wait 1162"),(None,"stale"))
        self.assertEqual(read("actor wait 1162",seq=2,written=172),(1162,None))
        self.assertEqual(read("actor wait 1162",seq=1,written=172),(None,"sequence"))
        self.assertEqual(read("actor wait 1162",seq=2,written=171),(None,"sequence"))
        self.assertEqual(read("actor wait 1162",seq=3,written=173),(None,"future"))
        self.assertEqual(read("actor wait 1162",seq=3,written=172,links=0),(None,"unlinked_inode"))
        self.assertEqual(read("actor wait 1162",seq=3,written=172,links=2),(None,"file_rejected"))
        self.assertEqual(read("actor wait 1162",seq=3,written=172,mode=0o644),(None,"file_rejected"))
        self.assertEqual(read("actor wait 1162",seq=3,written=172,nonce="b"*32),(None,"protocol"))
        self.assertEqual(read("actor wait 1162",fault=FileNotFoundError()),(None,"missing"))
        self.assertEqual(read("actor wait 1162",fault=OSError()),(None,"read_error"))
        self.assertEqual(read("other",seq=3,written=172),(None,"not_actor"))
        self.assertEqual(read("actor tail wait 1184",seq=4,written=172),(None,"not_actor"))
        self.assertEqual(read("actor wait 1112",seq=5,written=172),(1112,None))

    def test_atomic_writer_replace_after_open_exposes_an_unlinked_inode(self):
        with tempfile.TemporaryDirectory() as folder:
            path=Path(folder)/"letter-state"
            replacement=path.with_suffix(".next")
            for p,seq in ((path,1),(replacement,2)):
                p.write_text(f"{NONCE} {seq} actor wait 1162")
                p.chmod(0o600)
            # Synthetic fixed wall means wall-clock scheduling is not the subject.
            projection=room.RoomProjection(path,NONCE,wall=lambda:path.stat().st_mtime_ns,
                                            env12_enabled=True,actor_motion=True)
            real_open=os.open
            calls=[]
            def open_then_publish(target,flags):
                fd=real_open(target,flags)
                replacement.replace(path)
                calls.append(os.fstat(fd).st_nlink)
                return fd
            with patch("hosted_story_clear_pair.os.open",side_effect=open_then_publish):
                self.assertEqual(projection.read_actor_diagnostic(),(None,"unlinked_inode"))
            self.assertEqual(calls,[0])
            self.assertEqual(projection.previous,0)
            self.assertEqual(projection.read("actor"),1162)
            self.assertEqual(projection.previous,2)

    def test_actor_read_failure_is_categorical_pre_down_and_scoped(self):
        for controls, expected, grabs in (
            ([(None,"stale")],"port_sample_wait_before_stale",0),
            ([(1112,None)],"port_sample_wait_before_wrong_cursor",0),
            ([(1162,None),(None,"unlinked_inode")],"port_sample_wait_after_unlinked_inode",1),
            ([(1162,None),(None,"not_actor")],"port_sample_wait_after_not_actor",1),
        ):
            with self.subTest(expected=expected):
                job=PrivateRole("port")
                listener=Mock(state="ready")
                mark=report.Attempt("port",Mock(),7)
                with patch.object(port,"recorder",return_value=nullcontext(listener)), \
                        patch.object(port,"checked_hierarchy",return_value=False), \
                        patch.object(port,"_pixels",return_value=job.g.pages[0]) as pixels, \
                        patch.object(room.RoomProjection,"read_actor_diagnostic",side_effect=controls) as read, \
                        patch.object(room.OwnedScope,"check"):
                    row=port.capture_motion(job.window,job.projection,job.owner,job.g.scope,job.closed.terminal,
                                            lambda:None,job.verify,clock=lambda:job.g.now,sleep=job.g.sleep,
                                            after_close=mark,tail_diagnostic=mark.note_passive)
                self.assertEqual(row["reason"],"port_actor_image")
                self.assertEqual(pixels.call_count,grabs)
                self.assertEqual(read.call_count,len(controls))
                self.assertFalse(mark.started)
                listener.send.assert_not_called()
                route={"status":"OBSERVED","stage":"a01_first_actor_through_1162","effects":row}
                fixed=mark.after_teardown(object(),route).row
                self.assertEqual(fixed,report.refusal("port","passive_unqualified",expected))
                self.assertIsNone(report.fixed("port",dict(fixed,diagnostic="port_sample_wait_before_1234")))
