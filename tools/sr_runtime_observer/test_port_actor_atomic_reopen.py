"""Real Linux atomic replacement with generated PC1162 images/owned-receiver controls."""
from contextlib import nullcontext
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock, patch

import hosted_port_room_route as room
import opening_port_actor_passive as port
from opening_escape_stable import NS_MS, Unobserved, valid
from test_opening_a01_actor_tail_bridge import PrivateRole


NONCE = "a"*32


class AtomicReopen(unittest.TestCase):
    def run_case(self, *, fault=None, side="before"):
        job = PrivateRole("port")
        listener = Mock(state="ready")
        listener.pump.side_effect = lambda _: job.g.advance(1)
        seen = []
        with tempfile.TemporaryDirectory() as root:
            folder = Path(root)/"port"
            folder.mkdir(mode=0o700)
            node = folder.stat()
            path = folder/"letter-state"
            replacement, again = folder/"next", folder/"again"
            wall = 1_000_000_000_000

            def write(p, seq, *, nonce=NONCE, stamp="1162", when=wall):
                p.write_text(f"{nonce} {seq} actor wait {stamp}")
                p.chmod(0o600)
                os.utime(p, ns=(when,when))

            write(path,1)
            if fault == "symlink":
                write(again,2)
                replacement.symlink_to(again)
            else:
                write(replacement,1 if fault=="same_sequence" else 2,
                      nonce="b"*32 if fault=="wrong_nonce" else NONCE,
                      stamp="1112" if fault=="wrong_wait" else "1162",
                      when=wall-72*NS_MS-1 if fault=="stale" else wall)
                write(again,3)
            p = room.RoomProjection(path,NONCE,wall=lambda:wall,env12_enabled=True,actor_motion=True,
                                    actor_reopen_dir=(node.st_dev,node.st_ino))
            self.assertEqual(p.read("actor"),1162)

            real_open = os.open
            outer = []
            reopen = []
            checks = []
            def open_and_publish(target, flags, **kw):
                if target == path:
                    fd = real_open(target,flags,**kw)
                    outer.append(fd)
                    if len(outer) == (1 if side=="before" else 2):
                        replacement.replace(path)
                        self.assertEqual(os.fstat(fd).st_nlink,0)
                    elif fault=="twice_one_sample" and len(outer)==2:
                        again.replace(path)
                        self.assertEqual(os.fstat(fd).st_nlink,0)
                    return fd
                if target == path.name and "dir_fd" in kw:
                    reopen.append(target)
                    fd = real_open(target,flags,**kw)
                    if fault=="again":
                        again.replace(path)
                        self.assertEqual(os.fstat(fd).st_nlink,0)
                    return fd
                return real_open(target,flags,**kw)

            def owner_check():
                checks.append(1)
                if fault == "lost_owner" and len(checks)==2:
                    raise Unobserved("fixture scope dropped")
                if fault == "budget" and len(checks)==2:
                    job.g.advance(56)
                if fault == "lost_dir" and len(checks)==2:
                    folder.rename(folder.with_name("retired"))
                    folder.mkdir(mode=0o700)
                    write(path,3)
                if fault == "late_replace" and len(checks)==3:
                    again.replace(path)

            def collector(endpoint,*_,**__):
                # Called only if the actual adapter admitted the anchor and
                # the production classifier will validate exactly this span.
                seen.append(valid(endpoint.interval,55))
                return {**port.PORT_UNOBSERVED,"reason":"actor_effect_scope"}

            with patch.object(port,"recorder",return_value=nullcontext(listener)), \
                    patch.object(port,"checked_hierarchy",return_value=False), \
                    patch.object(port,"_pixels",return_value=job.g.pages[0]) as pixels, \
                    patch.object(port,"passive",side_effect=collector), \
                    patch.object(room.OwnedScope,"check",side_effect=owner_check), \
                    patch("hosted_story_clear_pair.os.open",side_effect=open_and_publish):
                row=port.capture_motion(job.window,p,job.owner,job.g.scope,job.closed.terminal,
                                        lambda:None,job.verify,clock=lambda:job.g.now,sleep=job.g.sleep)
            listener.send.assert_not_called()
            self.assertEqual(row["status"],"NOT_RUN")
            return seen,pixels.call_count,len(reopen),p.previous

    def test_fresh_authenticated_successor_keeps_both_sides_of_same_bracket(self):
        for side in ("before","after"):
            with self.subTest(side=side):
                self.assertEqual(self.run_case(side=side),([True],1,1,2))

    def test_recovery_never_admits_unverified_generation_or_owner(self):
        for fault,reads in (("same_sequence",1),("stale",1),("wrong_nonce",1),
                            ("symlink",1),("wrong_wait",1),("again",1),("late_replace",1),
                            ("lost_owner",0),("lost_dir",0),("budget",0)):
            with self.subTest(fault=fault):
                seen,pixels,reopens,gen=self.run_case(fault=fault)
                self.assertEqual((seen,pixels,reopens),([],0,reads))
                # A correctly authenticated, but different *typed* actor
                # stage is never optical evidence; decode rejects it.
                self.assertEqual(gen,2 if fault=="wrong_wait" else 1)

    def test_second_race_in_one_bracket_never_opens_twice(self):
        self.assertEqual(self.run_case(fault="twice_one_sample"),([],1,1,2))
