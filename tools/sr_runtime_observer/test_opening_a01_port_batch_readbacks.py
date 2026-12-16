"""Generated port adapter controls, real projection parser/RGB888 decoder, no X server."""
from contextlib import contextmanager
import ctypes as c
from dataclasses import replace
import io
import os
from pathlib import Path
import stat
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

from PIL import ImageDraw

from hosted_port_room_route import OwnedScope, RoomProjection
import opening_a01_actor_tail_bridge as shared
import opening_a01_ordinary_batch_ledger as model
import opening_a01_port_batch_readbacks as adapter
from opening_escape_stable import NS_MS
from opening_first_route import OwnedOpeningWindow
from sr_accept import XImage
from test_opening_a01_ordinary_batch_ledger import Generated, outline

NONCE = "a"*32


class Rehearsal:
    def __init__(self,plan=None,*,folder=None):
        self.r = Generated("port",plan)
        r = self.r
        self.window = object.__new__(OwnedOpeningWindow)
        self.window.role,self.window.depth,self.window.exact_focus = "port",24,True
        self.window.display,self.window.xid,self.window.expected_pid = ":91",3002,4002
        self.window.env = {"XAUTHORITY":"/fixture/auth"}
        self.api = Mock()
        self.api.XDefaultRootWindow.return_value = 3000
        self.api.XGetImage.side_effect = self.image
        self.owner = OwnedScope(self.api,171,self.window,33)
        file = Path("/__generated/letter-state") if folder is None else folder/"letter-state"
        self.folder = folder
        self.projection = RoomProjection(file,NONCE,
            wall=(lambda:r.now) if folder is None else lambda:file.stat().st_mtime_ns,
            env12_enabled=True,actor_motion=True)
        self.closed = shared.PassiveClose(self.window,r.lease.scope,
            replace(r.anchor.terminal,before=1162,after=1162),r.anchor.passive_done_ns,
            self.owner,self.projection)
        r.lease = model.Lease("port",r.lease.scope,self.window,r.lease.recorder)
        expected = (r.expected["seed_wait_pc"],*(edge["next_wait_pc"] for edge in r.expected["edges"]))
        self.bind = Mock(side_effect=lambda lease,p,waits:
                         lease is r.lease and p is self.projection and waits == expected)
        self.win_scope = Mock()
        self.owner_check = Mock()
        self.cover,self.bad_format = False,False
        self.page,self.seq,self.width_ms = 0,0,2
        self.path_log = []
        self.image_edge = None
        self.payload = b""
        self.written = None
        self.links,self.mode,self.missing = 1,0o600,False
        self.publish("actor wait 1162")

    def publish(self,label,*,nonce=NONCE,seq=None):
        self.seq = self.seq+1 if seq is None else seq
        self.payload = f"{nonce} {self.seq} {label}".encode()
        self.written = self.r.now
        if self.folder is not None:
            path = self.projection.path
            tmp = path.with_suffix(".next")
            tmp.write_bytes(self.payload)
            tmp.chmod(0o600)
            tmp.replace(path)

    def _open(self,path,flags):
        self.assert_fixture_path(path)
        assert flags & (os.O_NOFOLLOW|os.O_CLOEXEC|os.O_NONBLOCK) == (
            os.O_NOFOLLOW|os.O_CLOEXEC|os.O_NONBLOCK)
        if self.missing:
            raise FileNotFoundError
        return 2001

    def assert_fixture_path(self,path):
        assert path == self.projection.path

    def _fdopen(self,fd,mode):
        assert fd == 2001 and mode == "rb"
        s = io.BytesIO(self.payload)
        s.fileno = lambda:fd
        return s

    def _stat(self,fd):
        assert fd == 2001
        return SimpleNamespace(st_mode=stat.S_IFREG|self.mode,st_uid=os.getuid(),st_size=len(self.payload),
                               st_mtime_ns=self.written,st_nlink=self.links)

    def hierarchy(self,view,root,desktop,xid,*,depth):
        assert view is self.owner.view and (root,desktop,xid,depth) == (3000,None,3002,24)
        self.path_log.append("hierarchy")
        return self.cover

    def image(self,display,xid,x,y,w,h,_planes,fmt):
        assert (display,xid,x,y,w,h,fmt)==(171,3002,0,0,640,480,2)
        self.path_log.append("owned_app_rgb888")
        self.r.advance(self.width_ms)
        if self.image_edge is not None:
            self.image_edge()
        page = self.r.pages[self.page]
        data = c.create_string_buffer(page.tobytes("raw","BGRX"))
        src = XImage()
        src.width,src.height,src.xoffset,src.format,src.depth = 640,480,0,2,24
        src.byte_order,src.bits_per_pixel,src.bytes_per_line = 0,32,640*4
        src.red_mask,src.green_mask,src.blue_mask = (0xff0000,0xff00,0xff) if not self.bad_format else (0x1f,0x7e0,0xf800)
        src.data = c.cast(data,c.c_void_p)
        self.buffer = data
        return c.pointer(src)

    @contextmanager
    def open(self,*,verify=True,lease=None,boot=True):
        from contextlib import ExitStack
        with ExitStack() as scoped:
            if self.folder is None:
                for fname,fn in (("open",self._open),("fdopen",self._fdopen),("fstat",self._stat)):
                    scoped.enter_context(patch(f"hosted_story_clear_pair.os.{fname}",side_effect=fn))
            if boot:
                assert self.projection.read("actor") == 1162
            scoped.enter_context(patch.object(adapter,"record_scope",self.win_scope))
            scoped.enter_context(patch.object(shared,"checked_hierarchy",side_effect=self.hierarchy))
            scoped.enter_context(patch.object(self.owner,"check",self.owner_check))
            yield scoped.enter_context(adapter.port_batch_readbacks(self.closed,self.r.plan,
                self.r.lease if lease is None else lease,
                verify_plan=lambda plan:verify and plan == self.r.expected,
                verify_binding=self.bind,verify_trace=lambda t:any(row is t for row in self.r.traces),
                clock=lambda:self.r.now))

    def begin(self,batch):
        first = batch.readback()
        batch.ledger.open(batch.anchor,first,self.r.tape())

    def prepare(self,batch,index):
        r = self.r
        r.advance(80)
        label = (f"actor batch wait {r.plan['edges'][index]['from_wait_pc']}" if index else "actor wait 1162")
        self.publish(label)
        a = batch.readback()
        token = batch.ledger.authorize(a,r.tape())
        b = batch.readback()  # Same still-fresh generation for a distinct bracket is valid.
        batch.ledger.preflight(token,b,r.tape())
        r.issued.append(r.plan["edges"][index]["from_wait_pc"])
        return token

    def target(self,batch,index,token,*,paint=True,independent=True):
        r = self.r
        r.receive()
        label = f"actor batch wait {r.plan['edges'][index]['next_wait_pc']}"
        self.publish(label)
        if paint:
            self.page=index+1
        a=batch.readback()
        r.advance(80)
        self.publish(label)
        b=batch.readback()
        batch.ledger.settle(token,a,b,r.tape(attest=independent))


class PortBatch(unittest.TestCase):
    def test_five_from_reviewed_orders_rgb888_and_no_terminal_authorization(self):
        for plan in (outline(), outline(1162,(12,12,22,12,22))):
            h=Rehearsal(plan)
            with self.subTest(plan=plan["last_wait_pc"]),h.open() as batch:
                h.begin(batch)
                for index in range(5):
                    h.target(batch,index,h.prepare(batch,index))
                self.assertEqual(batch.ledger.finish(h.r.tape(sealed=True)),
                    {"checked_prefix_edges":5,"failure_ordinal":None,"stage":"MODEL_SEALED"})
                with self.assertRaises(model.Refused):
                    batch.readback()
            self.assertEqual(h.r.issued,[e["from_wait_pc"] for e in plan["edges"]])
            self.assertNotIn(plan["last_wait_pc"],h.r.issued)
            self.assertEqual(h.path_log,["hierarchy","owned_app_rgb888","hierarchy"]*21)
            self.assertEqual(h.api.XDestroyImage.call_count,21)
            h.api.XOpenDisplay.assert_not_called()
            h.api.XCloseDisplay.assert_not_called()

    def test_refusal_before_capture_and_consumed_anchor(self):
        for fault,stage in (("forged","outline_unverified"),("role","port_batch_receiver"),
                            ("binding","port_batch_receiver"),("stale","port_batch_receipt"),
                            ("seed","port_batch_receiver")):
            h=Rehearsal()
            lease=replace(h.r.lease,receiver=object()) if fault=="role" else h.r.lease
            if fault=="binding":
                h.bind.side_effect=None
                h.bind.return_value=False
            elif fault=="stale":
                h.r.advance(151)
                h.publish("actor wait 1162")
            with self.subTest(fault=fault),self.assertRaisesRegex(model.Refused,stage),h.open(
                verify=fault!="forged",lease=lease,boot=fault!="seed"):
                self.fail("no eligible prior proof")
            self.assertEqual(h.path_log,[])
        h=Rehearsal()
        with h.open() as batch:
            h.begin(batch)
        with self.assertRaisesRegex(model.Refused,"receiver_unverified"):
            batch.ledger.authorize(None,None)
        with self.assertRaisesRegex(model.Refused,"port_batch_receipt"),h.open():
            self.fail("passive close is one-use")

    def test_pending_missing_stale_replay_wrong_role_nonce_and_cover(self):
        for fault,stage in (
            ("other","port_batch_unsettled"),("missing","port_batch_unsettled"),
            ("stale","port_batch_unsettled"),("unlinked","port_batch_unsettled"),
            ("replay","port_batch_projection"),("replay_reader_reset","port_batch_projection"),
            ("duplicate_refresh","port_batch_projection"),
            ("nonce","port_batch_projection"),("outside","port_batch_projection"),
            ("old_one_edge_token","port_batch_projection"),("skip","port_batch_cursor"),
            ("cover","port_batch_capture"),("bad_rgb888","port_batch_capture"),
            ("overrun","port_batch_readback_clock"),("replaced_view","port_batch_receiver"),
            ("torn","port_batch_unsettled"),("lost_binding_mid_frame","port_batch_receiver")):
            h=Rehearsal()
            with self.subTest(fault=fault),h.open() as batch:
                h.begin(batch)
                if fault=="other":
                    h.publish("other")
                elif fault=="missing":
                    h.missing=True
                elif fault=="stale":
                    h.r.advance(73)
                elif fault=="unlinked":
                    h.links=0
                elif fault in ("replay","replay_reader_reset"):
                    h.publish("actor wait 1162")
                    batch.readback()
                    h.publish("actor wait 1162",seq=1)
                    if fault=="replay_reader_reset":
                        h.projection.previous=0  # Adapter's independent generation floor still holds.
                elif fault=="duplicate_refresh":
                    h.publish("actor wait 1162",seq=1)
                elif fault=="nonce":
                    h.publish("actor wait 1162",nonce="b"*32)
                elif fault=="outside":
                    h.publish("actor batch wait 1294")
                elif fault=="old_one_edge_token":
                    h.publish("actor tail wait 1184")
                elif fault=="skip":
                    h.publish("actor batch wait 1206")
                elif fault=="cover":
                    h.cover=True
                elif fault=="bad_rgb888":
                    h.bad_format=True
                elif fault=="replaced_view":
                    h.owner.view=replace_view(h.owner.view)
                elif fault=="overrun":
                    h.width_ms=56
                elif fault=="torn":
                    h.image_edge=lambda:h.publish("actor batch wait 1184")
                elif fault=="lost_binding_mid_frame":
                    def lost():
                        h.bind.side_effect=None
                        h.bind.return_value=False
                    h.image_edge=lost
                with self.assertRaisesRegex(model.Refused,stage):
                    batch.readback()
                with self.assertRaisesRegex(model.Refused,stage):
                    batch.ledger.authorize(None,None)
                self.assertEqual(h.r.issued,[])

    def test_pixel_and_recorder_attestations_are_separate(self):
        for fault,stage in (("forged","readback_unverified"),("mutated","readback_unverified"),
                            ("missing_new_body","target_optical_unverified"),
                            ("unattested_tape","input_trace_unverified"),("wrong_pid","port_batch_receiver")):
            h=Rehearsal()
            with self.subTest(fault=fault),h.open() as batch:
                h.begin(batch)
                with self.assertRaisesRegex(model.Refused,stage):
                    if fault in ("missing_new_body","unattested_tape"):
                        h.target(batch,0,h.prepare(batch,0),paint=fault!="missing_new_body",
                                 independent=fault!="unattested_tape")
                    else:
                        h.r.advance(80)
                        h.publish("actor wait 1162")
                        a=batch.readback()
                        if fault=="mutated":
                            ImageDraw.Draw(a.sample.image).point((4,4),fill=(255,0,0))
                        if fault=="wrong_pid":
                            h.window.expected_pid+=1
                        batch.ledger.authorize(replace(a) if fault=="forged" else a,h.r.tape())
                self.assertEqual(batch.ledger.summary()["checked_prefix_edges"],0)
                self.assertLessEqual(len(h.r.issued),1)

    def test_replayed_readback_identity_is_refused_even_with_same_visible_body(self):
        h=Rehearsal()
        with h.open() as batch:
            a=batch.readback()
            batch.ledger.open(batch.anchor,a,h.r.tape())
            h.r.advance(80)
            with self.assertRaisesRegex(model.Refused,"readback_unverified"):
                batch.ledger.authorize(a,h.r.tape())
        self.assertEqual(h.r.issued,[])

    def test_existing_tail_projection_does_not_recognize_batch_family(self):
        # Exact same frozen protocol but the existing method was not edited.
        h=Rehearsal()
        with h.open():
            h.projection.actor_tail=True
            h.publish("actor batch wait 1184")
            self.assertIsNone(h.projection.read("actor_tail"))
            h.publish("actor tail wait 1184")
            self.assertEqual(h.projection.read("actor_tail"),1184)


class PortBatchFilesystem(unittest.TestCase):
    def test_actual_private_file_rename_changes_cursor_during_application_capture(self):
        with tempfile.TemporaryDirectory() as directory:
            h=Rehearsal(folder=Path(directory))
            with h.open() as batch:
                h.begin(batch)
                # A distinct authenticated generation lands while the old
                # application pixels are being copied. It cannot mint a
                # readback for either typed cursor.
                h.image_edge=lambda:h.publish("actor batch wait 1184")
                with self.assertRaisesRegex(model.Refused,"port_batch_unsettled"):
                    batch.readback()
                self.assertEqual(h.r.issued,[])


def replace_view(old):
    return type(old)(old.api,old.display)
