"""Generated owned transport and real temp RoomProjection files; no live X11."""
from contextlib import ExitStack, contextmanager
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock, patch

from PIL import Image
import opening_port_natural_pc134 as gate
import opening_port_natural_start as start
from opening_escape_stable import NS_MS, Unobserved
from test_opening_pair import PAUSE, REFS, REVEAL
from test_opening_port_natural_start import GeneratedStart


NONCE="d"*32
ROW="wait 134 520 240"


class GeneratedPause:
    def __init__(self,stack,fault=None,*,retain_room=False,natural_actor=False):
        self.run=Path(stack.enter_context(tempfile.TemporaryDirectory())).resolve()
        (self.run/"port").mkdir(mode=0o700)
        (self.run/"pair").mkdir(mode=0o700)
        self.path=self.run/"port"/"letter-state"
        self.fault=fault
        self.start=GeneratedStart("no_end" if fault=="before_end" else None)
        self.start.hook._window=None
        self.gate=gate.PortNaturalFirstPause(self.start.hook,self.run,NONCE,retain_room=retain_room,
                                            natural_actor=natural_actor)
        self.clock_ms,self.seq=1000,4
        self.base=1_000_000_000_000_000
        self.window=self.start.window
        self.image=PAUSE.copy()
        self.reads=0
        self.check=Mock()
        self.writer_enabled=True

    def clock(self):
        return self.clock_ms*NS_MS

    def wall(self):
        return self.base+self.clock()

    def write(self,row=ROW,*,nonce=NONCE,age=0,mode=0o600):
        tmp=self.path.parent/"next"
        tmp.write_bytes(f"{nonce} {self.seq} {row}".encode())
        tmp.chmod(mode)
        stamp=self.wall()-age*NS_MS
        os.utime(tmp,ns=(stamp,stamp))
        tmp.replace(self.path)

    def sleep(self,seconds):
        self.clock_ms+=int(seconds*1000)
        if self.writer_enabled:
            self.seq+=1
            self.write()

    def capture(self,root,role,env,*,paired_port_factory):
        assert role=="port" and root==self.run/"pair"
        assert paired_port_factory.__self__ is self.start.hook
        self.start.hook._window=self.window
        self.window.click((80,48))
        return {"status":"RECORDED_PRIVATE_VISUAL","side":"port"}

    @contextmanager
    def ownership(self,w):
        assert w is self.window
        yield Mock()

    def grab(self,view,w):
        assert w is self.window
        self.reads+=1
        self.clock_ms+=56 if self.fault=="wide" else 3
        if self.fault=="target_after":
            self.seq+=1
            self.write("wait 210 420 48")
        if self.fault=="new_epoch_after":
            self.start.verifier.return_value=object()
        return self.image

    def start_pass(self):
        with (self.start.run(),patch.object(start.opening,"capture",side_effect=self.capture),
              patch.object(start.opening,"opening_refs"),
              patch.object(start.opening_pair,"inspect")):
            return self.start.hook.capture_opening(self.run/"pair",{"SR_OPENING_VIRTUAL_PAIR":"1"})

    def observe(self,proof):
        with (patch.object(gate,"opening_refs",return_value=REFS),
              patch.object(gate,"_owner_scope",side_effect=self.ownership),
              patch.object(gate,"_same_window",side_effect=(Unobserved("tail_capture_cover") if self.fault=="covered" else None)),
              patch.object(gate,"_app_image",side_effect=self.grab),patch.object(gate,"record_scope")):
            return self.gate._observe(proof,self.check,clock=self.clock,sleep=self.sleep,wall=self.wall)


class PC134Tests(unittest.TestCase):
    def test_retained_same_start_with_real_new_projection_generations_and_optics(self):
        with ExitStack() as st:
            f=GeneratedPause(st)
            proof=f.start_pass()
            self.assertEqual((f.start.tap.state,f.start.tap.context),("closing",0))
            f.write()
            result=f.observe(proof)
            self.assertIs(result.window,f.window)
            self.assertGreaterEqual(f.reads,2)
            self.assertEqual(f.start.actuations,1)
            with self.assertRaisesRegex(Unobserved,"natural_pc134_consumed"):
                f.observe(proof)

    def test_requires_both_bracketed_pc134_and_pause_optics_not_any_white_pixels(self):
        for fault,reason in (
            ("visual_only","natural_pc134_wait"),
            ("later","natural_pc134_wait"),
            ("marker_drift","natural_pc134_wait"),
            ("target_after","natural_pc134_wait"),
            ("typed_only","natural_pc134_visual"),
            ("no_book","natural_pc134_book"),
            ("new_epoch_after","natural_pc134_scope"),
            ("wrong_window","natural_pc134_scope"),
            ("wide","natural_pc134_clock"),
            ("covered","tail_capture_cover"),
        ):
            with self.subTest(fault=fault), ExitStack() as st:
                f=GeneratedPause(st,fault)
                proof=f.start_pass()
                row={"visual_only":"other","later":"wait 210 420 48","marker_drift":"wait 134 500 240"}.get(fault,ROW)
                f.write(row)
                if fault=="wrong_window":
                    f.window.xid+=1
                if fault=="typed_only":
                    image=REVEAL.copy()
                    image.paste(PAUSE.crop((520,240,540,260)),(520,240))
                    f.image=image
                    self.assertEqual(REFS.observe(image)[0],"reveal")
                if fault=="no_book":
                    image=PAUSE.copy()
                    image.paste(REVEAL.crop((520,238,540,262)),(520,238))
                    f.image=image
                with self.assertRaisesRegex(Unobserved,f"^{reason}$"):
                    f.observe(proof)
                with self.assertRaisesRegex(Unobserved,"natural_pc134_consumed"):
                    f.observe(proof)

    def test_final_fresh_read_cannot_borrow_a_previous_settled_optical_cohort(self):
        for late in (False,True):
            with self.subTest(late=late), ExitStack() as st:
                f=GeneratedPause(st)
                proof=f.start_pass()
                f.write()
                def checkpoint():
                    if f.check.call_count==5:
                        f.seq+=1
                        if late:
                            f.clock_ms+=56
                        f.write(ROW if late else "wait 210 420 48")
                f.check.side_effect=checkpoint
                with self.assertRaisesRegex(Unobserved,"natural_pc134_clock" if late else "natural_pc134_wait"):
                    f.observe(proof)
                self.assertEqual(f.reads,4)

    def test_private_projection_rejects_wrong_nonce_staleness_unlink_or_directory_retarget(self):
        for fault in ("wrong_nonce","stale","future","mode","symlink","hardlink","unlinked","replace","directory","frozen","same_seq"):
            with self.subTest(fault=fault), ExitStack() as st:
                f=GeneratedPause(st,fault)
                proof=f.start_pass()
                f.write(nonce="e"*32 if fault=="wrong_nonce" else NONCE,
                        age=73 if fault=="stale" else -1 if fault=="future" else 0,
                        mode=0o644 if fault=="mode" else 0o600)
                reason="natural_pc134_projection"
                if fault in ("symlink","hardlink"):
                    clone=f.run/"copy"
                    f.path.rename(clone)
                    if fault=="symlink":
                        f.path.symlink_to(clone)
                    else:
                        os.link(clone,f.path)
                if fault=="directory":
                    (f.run/"port").rename(f.run/"old")
                    (f.run/"port").mkdir(mode=0o700)
                    f.write()
                    reason="natural_pc134_directory"
                if fault=="frozen":
                    f.writer_enabled=False
                if fault=="same_seq":
                    def touched(seconds):
                        f.clock_ms+=int(seconds*1000)
                        f.write()
                    f.sleep=touched
                if fault in ("unlinked","replace"):
                    actual=gate.RoomProjection.read

                    def rewrite(projection,*args,**kwargs):
                        value=actual(projection,*args,**kwargs)
                        f.path.unlink()
                        if fault=="replace":
                            f.seq+=1
                            f.write()
                        return value
                    st.enter_context(patch.object(gate.RoomProjection,"read",rewrite))
                with self.assertRaisesRegex(Unobserved,f"^{reason}$"):
                    f.observe(proof)

    def test_one_forward_atomic_replacement_needs_an_independent_settled_read(self):
        # The live 38ms writer is free to rename while the observer is between
        # its two stats. Force both boundaries using real files and the same
        # reader; no mocked packet, nonce, sequence, or age.
        for boundary in ("before_read", "after_read", "opened"):
            with self.subTest(boundary=boundary), ExitStack() as st:
                f=GeneratedPause(st)
                f.write()
                projection=gate.RoomProjection(f.path,NONCE,wall=f.wall)
                self.assertEqual(f.gate._wait(projection),(gate.MARKER,4))
                f.seq+=1
                f.clock_ms+=1
                f.write()
                read=gate.RoomProjection.read
                calls=0

                def advance():
                    f.seq+=1
                    f.clock_ms+=1
                    f.write()

                def read_during_replace(instance,*args,**kwargs):
                    nonlocal calls
                    calls+=1
                    if calls==1 and boundary=="before_read":
                        advance()
                    result=read(instance,*args,**kwargs)
                    if calls==1 and boundary=="after_read":
                        advance()
                    return result

                real_fstat=os.fstat
                opened_inode=f.path.stat().st_ino
                collided=False

                def fstat_during_replace(fd):
                    nonlocal collided
                    node=real_fstat(fd)
                    if boundary=="opened" and calls==1 and not collided and node.st_ino==opened_inode:
                        collided=True
                        advance()
                        node=real_fstat(fd)
                        self.assertEqual(node.st_nlink,0)
                    return node

                with (patch.object(gate.RoomProjection,"read",read_during_replace),
                      patch.object(os,"fstat",fstat_during_replace)):
                    self.assertEqual(f.gate._wait(projection),(gate.MARKER,6))
                self.assertEqual(calls,2)
                self.assertEqual(collided,boundary=="opened")

    def test_replacement_does_not_grant_a_malformed_or_unstable_successor(self):
        # A new inode or newer timestamp alone is not evidence. A valid
        # independently decoded future state and a stable snapshot are needed.
        for fault in ("foreign","stale","same_sequence","regressed_sequence",
                      "different_state","same_inode","continuous"):
            with self.subTest(fault=fault), ExitStack() as st:
                f=GeneratedPause(st)
                f.write()
                projection=gate.RoomProjection(f.path,NONCE,wall=f.wall)
                self.assertEqual(f.gate._wait(projection),(gate.MARKER,4))
                f.seq+=1
                f.clock_ms+=1
                f.write()
                read=gate.RoomProjection.read
                calls=0

                def replaced(instance,*args,**kwargs):
                    nonlocal calls
                    calls+=1
                    result=read(instance,*args,**kwargs)
                    if calls==1 or fault=="continuous":
                        f.seq+=1
                        f.clock_ms+=1
                        if fault=="same_inode":
                            f.path.write_bytes(f"{NONCE} {f.seq} {ROW}".encode())
                            now=f.wall()
                            os.utime(f.path,ns=(now,now))
                        else:
                            if fault=="same_sequence":
                                f.seq-=1
                            elif fault=="regressed_sequence":
                                f.seq-=2
                            f.write("wait 210 420 48" if fault=="different_state" else ROW,
                                    nonce="e"*32 if fault=="foreign" else NONCE,
                                    age=73 if fault=="stale" else 0)
                    return result

                with patch.object(gate.RoomProjection,"read",replaced):
                    with self.assertRaisesRegex(Unobserved,"^natural_pc134_(projection|wait)$"):
                        f.gate._wait(projection)
                self.assertEqual(calls,1 if fault in ("same_inode","stale") else 2)

    def test_unlinked_recovery_neither_credits_bad_successor_nor_other_rejected_file(self):
        for fault in ("foreign","same_sequence","hardlinked"):
            with self.subTest(fault=fault), ExitStack() as st:
                f=GeneratedPause(st)
                f.write()
                projection=gate.RoomProjection(f.path,NONCE,wall=f.wall)
                self.assertEqual(f.gate._wait(projection),(gate.MARKER,4))
                f.seq+=1
                f.clock_ms+=1
                f.write()
                real_fstat=os.fstat
                opened_inode=f.path.stat().st_ino
                collided=False
                read=gate.RoomProjection.read
                calls=0

                def counted(instance,*args,**kwargs):
                    nonlocal calls
                    calls+=1
                    return read(instance,*args,**kwargs)

                def fstat_during_replace(fd):
                    nonlocal collided
                    node=real_fstat(fd)
                    if not collided and node.st_ino==opened_inode:
                        collided=True
                        if fault=="hardlinked":
                            os.link(f.path,f.run/"hardlink")
                            node=real_fstat(fd)
                            self.assertEqual(node.st_nlink,2)
                        f.seq=4 if fault=="same_sequence" else 6
                        f.clock_ms+=1
                        f.write(nonce="e"*32 if fault=="foreign" else NONCE)
                        if fault!="hardlinked":
                            node=real_fstat(fd)
                            self.assertEqual(node.st_nlink,0)
                    return node

                with (patch.object(gate.RoomProjection,"read",counted),
                      patch.object(os,"fstat",fstat_during_replace)):
                    with self.assertRaisesRegex(Unobserved,"^natural_pc134_projection$"):
                        f.gate._wait(projection)
                self.assertTrue(collided)
                self.assertEqual(calls,1 if fault=="hardlinked" else 2)

    def test_start_proof_is_exact_one_use_and_not_available_before_end_or_from_direct_take(self):
        for fault in ("before_end","direct_take","spoofed","unbound"):
            with self.subTest(fault=fault), ExitStack() as st:
                f=GeneratedPause(st,fault)
                if fault=="before_end":
                    with self.assertRaises(Unobserved):
                        f.start_pass()
                    proof=None
                elif fault=="direct_take":
                    with f.start.run() as w:
                        f.start.hook._window=w
                        w.click((80,48))
                        proof=f.start.hook._take(w)
                        self.assertIsNotNone(proof)
                elif fault=="spoofed":
                    actual=f.start_pass()
                    proof=type(actual)(actual.key,actual.window)
                else:
                    proof={"status":"RECORDED_PRIVATE_VISUAL","side":"port"}
                with self.assertRaisesRegex(Unobserved,"^natural_pc134_start$"):
                    f.observe(proof)
                self.assertEqual(f.reads,0)

    def test_only_one_registered_gate_and_before_start(self):
        with ExitStack() as st:
            f=GeneratedPause(st)
            with self.assertRaisesRegex(Unobserved,"natural_pc134_scope"):
                gate.PortNaturalFirstPause(f.start.hook,f.run,NONCE)
            proof=f.start_pass()
            with self.assertRaisesRegex(Unobserved,"natural_pc134_scope"):
                gate.PortNaturalFirstPause(f.start.hook,f.run,NONCE)
            self.assertIsNotNone(proof)


if __name__=="__main__":
    unittest.main()
