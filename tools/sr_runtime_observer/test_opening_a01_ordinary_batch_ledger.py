"""Generated ledger model: independent mock sources, no launcher or input transport."""
from copy import deepcopy
from dataclasses import replace
import unittest

from PIL import ImageDraw

import opening_a01_ordinary_batch_ledger as model
from opening_a01_actor_tail import ClosedActorAperture, Wait
from opening_a01_env12 import Sample
from opening_escape_stable import Interval, NS_MS
from test_opening_a01_room_ordinary import Model as Room


def outline(start=1162, widths=(22,22,22,12,22)):
    source = start
    edges = []
    for i,width in enumerate(widths):
        fragments = [{"mode":"typewriter","full_width_cells":5+i}]
        if width == 22:
            fragments.append({"mode":"instant_prefix" if i%2 else "typewriter","full_width_cells":3})
        work = sum(fragment["full_width_cells"] for fragment in fragments if fragment["mode"]=="typewriter")
        edges.append({"from_wait_pc":source,"wait_opcode_pc":source+width-2,"next_wait_pc":source+width,
                      "grammar":"clear_one_row_wait" if width==12 else "clear_two_rows_wait",
                      "fragments":fragments,"typewriter_cells":work,"authored_calendar_units":work,
                      "authored_logical_reveal_units_max":work*150,"authored_calendar_ms":work*150,
                      "reached":"UNKNOWN"})
        source += width
    return {"evidence":"AUTHORED_ORDINARY_WINDOW_PLAN_ONLY","coverage":"UNKNOWN","coverage_credit":"NONE",
            "seed_wait_pc":start,"edges":edges,"last_wait_pc":source,"last_wait_click":"NOT_AUTHORIZED",
            "frontier":{"status":"unresolved","pc":source,"reason":"separate_owned_operation","scope":"actor_bank"},
            "provenance":"PINNED_SR01_A01"}


class Generated:
    def __init__(self, role="original", plan=None, *, verify=True):
        self.plan = outline() if plan is None else plan
        self.expected = deepcopy(self.plan)
        self.lease = model.Lease(role,object(),object(),object())
        self.now = 10000*NS_MS
        self.origin = self.now
        self.owner = True
        self.event_id = 300
        self.frame_id = 3
        self.delivered = []
        self.issued = []
        self.frames,self.traces = [],[]
        room = Room()
        self.pages = []
        for i in range(6):
            image = room.pages[0].copy()
            pen = ImageDraw.Draw(image)
            pen.rectangle((63,333,540,389),fill=(30,49,89))
            pen.rectangle((80+i*65,345,110+i*65,355),fill=(245,245,245))
            self.pages.append(image)
        first = Wait(self.plan.get("seed_wait_pc",1162))
        self.anchor = ClosedActorAperture(role,self.lease.scope,
            Sample(self.lease.scope,Interval(self.now-200*NS_MS,self.now-198*NS_MS),first,first,self.pages[0]),self.now)
        self.ledger = model.Ledger(self.plan,self.lease,verify_plan=(
            (lambda p:p==self.expected) if verify else lambda _:False),
            verify_owner=lambda lease:self.owner and lease is self.lease,
            verify_anchor=lambda a:a is self.anchor,
            verify_readback=lambda f:any(f is e for e in self.frames),
            verify_trace=lambda t:any(t is e for e in self.traces),clock=lambda:self.now)

    def advance(self, ms):
        self.now += ms*NS_MS

    def frame(self, pc, page, *, fault=None, lease=None):
        begin = self.now
        self.advance(2)
        lease = self.lease if lease is None else lease
        self.frame_id += 1
        stamp = Wait(pc)
        image = self.pages[page]
        if fault == "clock_changed":
            stamp = replace(stamp,calendar=(11,27,18,7))
        if fault == "actor_changed":
            stamp = replace(stamp,actors=(-1,91,-1))
        if fault == "stale_capture":
            begin -= 300*NS_MS
        if fault == "no_book":
            image = image.copy()
            ImageDraw.Draw(image).rectangle((612,452,632,472),fill=0)
        if fault == "room_support":
            image = image.copy()
            ImageDraw.Draw(image).rectangle((460,150,499,194),fill=0)
        data = Sample(lease.scope,Interval(begin,self.now),stamp,None if fault=="torn" else stamp,image)
        frame = model.Readback(lease,self.frame_id,data)
        if fault != "no_attestation":
            self.frames.append(frame)
        return frame

    def tape(self, *, sealed=False, continuous=True, attest=True, lease=None, begin=None, deliveries=None):
        row = model.Trace(self.lease if lease is None else lease,
                          Interval(self.origin if begin is None else begin,self.now),
                          tuple(self.delivered if deliveries is None else deliveries),continuous,sealed)
        if attest:
            self.traces.append(row)
        return row

    def open(self):
        first = self.frame(self.plan["seed_wait_pc"],0)
        self.ledger.open(self.anchor,first,self.tape())

    def prepare(self,index):
        source = self.plan["edges"][index]["from_wait_pc"]
        self.advance(80)  # two independently acquired stable sources at the first wait
        row = self.frame(source,index)
        handle = self.ledger.authorize(row,self.tape())
        return handle

    def preflight(self,index,handle):
        source = self.plan["edges"][index]["from_wait_pc"]
        row = self.frame(source,index)
        self.ledger.preflight(handle,row,self.tape())
        self.issued.append(source)  # Not an input receipt.

    def receive(self, *, fault=None):
        lease = replace(self.lease,receiver=object()) if fault=="foreign" else self.lease
        self.event_id += 8  # May be sparse, must be unique and strictly increasing.
        number = self.delivered[-1].sequence if fault=="reused" and self.delivered else self.event_id
        down = model.Delivery(lease,number,"button1_down",Interval(self.now,self.now+NS_MS))
        self.advance(59 if fault!="overlong" else 132)
        self.event_id += 7
        kind = "keyboard" if fault=="competing" else "button1_up"
        up = model.Delivery(lease,self.event_id,kind,Interval(self.now,self.now+NS_MS))
        self.advance(2)
        self.delivered.extend((down,up))

    def settle(self,index,handle,*,fault=None):
        pc = self.plan["edges"][index]["next_wait_pc"]
        page = index+1 if fault!="old_text" else index
        if fault == "skipped_wait":
            pc += 12
        if fault == "stale_target":
            self.advance(9101)
        old = self.frame(pc,page,fault=fault)
        self.advance(80 if fault!="too_short" else 50)
        new = self.frame(pc,(index+2)%6 if fault=="unstable" else page,fault=fault)
        self.ledger.settle(handle,old,new,self.tape(attest=fault!="no_trace_attestation"))

    def edge(self,index):
        handle = self.prepare(index)
        self.preflight(index,handle)
        self.receive()
        self.settle(index,handle)

    def all(self):
        self.open()
        for index in range(5):
            self.edge(index)


class BatchTest(unittest.TestCase):
    def failed(self, r, stage, operation, *, ordinal, count=None):
        with self.assertRaisesRegex(model.Refused,f"^{stage}$"):
            operation()
        row = r.ledger.summary()
        self.assertEqual(row["stage"],stage)
        self.assertEqual(row["failure_ordinal"],ordinal)
        if count is not None:
            self.assertEqual(row["checked_prefix_edges"],count)
        n = len(r.issued)
        # Refusal is terminal; no retry of even a previously valid operation.
        with self.assertRaisesRegex(model.Refused,f"^{stage}$"):
            r.ledger.authorize(None,None)
        self.assertEqual(len(r.issued),n)


    def test_fixed_freshness_subtypes_keep_old_reason_and_stop_before_input(self):
        for fault,wanted in (
            ("span","sample_span_unverified"),("order","sample_order_unverified"),
            ("age","sample_age_unverified"),("approval","approval_age_unverified"),
            ("cohort","settled_cohort_age_unverified"),
        ):
            with self.subTest(fault=fault):
                r=Generated("port")
                r.open()
                if fault in ("approval","cohort"):
                    if fault=="cohort":
                        r.advance(model.PRE_MS-4)
                        token=r.ledger.authorize(r.frame(1162,0),r.tape())
                        r.advance(1)
                    else:
                        token=r.prepare(0)
                        r.advance(model.FRESH_MS-1)
                    operation=lambda:r.preflight(0,token)
                else:
                    if fault!="order":
                        r.advance(model.STABLE_MS)
                    frame=r.frame(1162,0,fault="stale_capture" if fault=="span" else None)
                    if fault=="order":
                        frame=replace(frame,sample=replace(frame.sample,
                            interval=Interval(frame.sample.interval.begin-NS_MS,frame.sample.interval.end)))
                        r.frames.append(frame)
                    if fault=="age":
                        r.advance(model.FRESH_MS+1)
                    operation=lambda:r.ledger.authorize(frame,r.tape())
                with self.assertRaisesRegex(model.Refused,"^readback_stale$") as rejection:
                    operation()
                self.assertEqual(rejection.exception.readback_freshness,wanted)
                self.assertEqual(r.ledger.summary()["stage"],"readback_stale")
                self.assertEqual((r.issued,r.delivered),([],[]))
                with self.assertRaisesRegex(model.Refused,"^readback_stale$"):
                    r.ledger.authorize(None,None)

    def test_five_receipts_derived_from_both_canonical_shape_and_other_positions(self):
        for role in ("original","port"):
            for plan in (outline(),outline(620,(12,22,12,22,12))):
                with self.subTest(role=role,seed=plan["seed_wait_pc"]):
                    r = Generated(role,plan)
                    r.all()
                    self.assertEqual(r.issued,[edge["from_wait_pc"] for edge in plan["edges"]])
                    self.assertNotIn(plan["last_wait_pc"],r.issued)
                    self.assertEqual(len(r.delivered),10)
                    self.assertEqual(r.ledger.finish(r.tape(sealed=True)),
                                     {"checked_prefix_edges":5,"failure_ordinal":None,"stage":"MODEL_SEALED"})
                    with self.assertRaises(model.Refused):
                        r.ledger.authorize(None,None)
                    self.assertEqual(len(r.issued),5)

    def test_planner_provenance_and_shape_before_receiving_any_input(self):
        def mutate(row, fault):
            if fault == "summary":
                del row["edges"]
            elif fault == "order":
                row["edges"][1:3] = reversed(row["edges"][1:3])
            elif fault == "owner_change":
                row["frontier"]["scope"] = "message_panel_owner"
            elif fault == "last_authorized":
                row["last_wait_click"] = "AUTHORIZE"
            elif fault == "budget":
                row["edges"][1]["authored_logical_reveal_units_max"] += 1
            elif fault == "bad_fragment":
                row["edges"][0]["fragments"][0]["mode"] = "text_animation"
            elif fault == "pretend_runtime":
                row["edges"][0]["reached"] = "OBSERVED"
            elif fault == "bool":
                row["edges"][0]["fragments"][0]["full_width_cells"] = True
        for fault in ("summary","order","owner_change","last_authorized","budget","bad_fragment","pretend_runtime","bool",
                      "certificate"):
            with self.subTest(fault=fault):
                data = outline()
                mutate(data,fault)
                r = Generated(plan=data,verify=fault!="certificate")
                self.failed(r,"outline_unverified",r.open,ordinal=0,count=0)
                self.assertEqual(r.issued,[])

    def test_independent_anchor_and_no_input_record_are_mandatory(self):
        for fault in ("wrong_anchor","prior_gap","attestation"):
            with self.subTest(fault=fault):
                r = Generated()
                frame = r.frame(1162,0)
                anchor = replace(r.anchor) if fault=="wrong_anchor" else r.anchor
                tape = r.tape(begin=r.origin-NS_MS if fault=="prior_gap" else r.origin,
                              attest=fault!="attestation")
                want = "anchor_unverified" if fault=="wrong_anchor" else "input_trace_unverified"
                self.failed(r,want,lambda:r.ledger.open(anchor,frame,tape),ordinal=0,count=0)
                self.assertEqual(r.issued,[])

    def test_reauthenticate_source_before_next_edge_in_same_continuous_recorder(self):
        for fault in ("different_body","torn","receiver_replaced","other_epoch","old_trace_origin",
                      "trace_gap","stale_capture","no_attestation","naked_expected_event"):
            with self.subTest(fault=fault):
                r = Generated("port")
                r.open()
                r.edge(0)
                before = r.plan["edges"][1]["from_wait_pc"]
                r.advance(85)
                r.owner = fault!="receiver_replaced"
                frame = r.frame(before,0 if fault=="different_body" else 1,
                                fault=fault if fault in ("stale_capture","torn","no_attestation") else None)
                tape = r.tape(lease=replace(r.lease,recorder=object()) if fault=="other_epoch" else r.lease,
                              begin=r.origin+1 if fault=="old_trace_origin" else r.origin,
                              continuous=fault!="trace_gap",attest=fault!="naked_expected_event")
                stage = {"different_body":"source_body_changed","torn":"typed_wait_unverified",
                         "receiver_replaced":"receiver_unverified","stale_capture":"readback_stale",
                         "no_attestation":"readback_unverified"}.get(fault,"input_trace_unverified")
                self.failed(r,stage,lambda:r.ledger.authorize(frame,tape),ordinal=2,count=1)
                self.assertEqual(r.issued,[1162])

    def test_capability_identity_freshness_and_duplicate_preflight_before_any_second_send(self):
        for fault in ("substitute","duplicate","expired","competing_before_down"):
            with self.subTest(fault=fault):
                r = Generated()
                r.open()
                token = r.prepare(0)
                if fault=="duplicate":
                    r.preflight(0,token)
                if fault=="expired":
                    r.advance(56)
                if fault=="competing_before_down":
                    r.receive()
                sample = r.frame(1162,0)
                stage = {"duplicate":"wrong_order","substitute":"permission_unverified",
                         "expired":"readback_stale","competing_before_down":"input_trace_unverified"}[fault]
                self.failed(r,stage,lambda:r.ledger.preflight(
                    replace(token) if fault=="substitute" else token,sample,r.tape()),ordinal=1,count=0)
                self.assertEqual(len(r.issued),int(fault=="duplicate"))

    def test_no_ack_foreign_replayed_competing_and_overlong_deliveries(self):
        for fault in ("no_ack","foreign","reused","competing","overlong","foreign_receipt",
                      "rewritten_prefix","duplicate_pair","unattested_tape"):
            with self.subTest(fault=fault):
                r = Generated()
                r.open()
                r.edge(0)
                token = r.prepare(1)
                r.preflight(1,token)
                if fault!="no_ack":
                    r.receive(fault=fault)
                if fault=="rewritten_prefix":
                    r.delivered[0] = replace(r.delivered[0],sequence=1)
                if fault=="duplicate_pair":
                    r.receive()
                pc = r.plan["edges"][1]["next_wait_pc"]
                first = r.frame(pc,2)
                r.advance(80)
                second = r.frame(pc,2,lease=replace(r.lease) if fault=="foreign_receipt" else r.lease)
                stage = ("readback_unverified" if fault=="foreign_receipt" else "delivery_unverified"
                         if fault in ("foreign","reused","competing","overlong") else "input_trace_unverified")
                self.failed(r,stage,lambda:r.ledger.settle(token,first,second,
                            r.tape(attest=fault!="unattested_tape")),ordinal=2,count=1)
                self.assertEqual(len(r.issued),2)

    def test_new_stable_body_and_same_role_layers_before_another_authorization(self):
        for fault in ("no_book","room_support","old_text","unstable","actor_changed","clock_changed",
                      "skipped_wait","too_short","stale_target","torn"):
            with self.subTest(fault=fault):
                r = Generated("port")
                r.open()
                token = r.prepare(0)
                r.preflight(0,token)
                r.receive()
                stage = ("typed_wait_unverified" if fault in ("skipped_wait","actor_changed","clock_changed","torn")
                         else "target_cohort_unverified" if fault in ("too_short","stale_target")
                         else "target_body_unstable" if fault=="unstable" else "target_optical_unverified")
                self.failed(r,stage,lambda:r.settle(0,token,fault=fault),ordinal=1,count=0)
                self.assertEqual(r.issued,[1162])

    def test_early_finish_no_end_outside_terminal_click_and_terminal_forbidden(self):
        for fault in ("unfinished","unsealed","late_input","terminal_attempt"):
            with self.subTest(fault=fault):
                r = Generated()
                if fault=="unfinished":
                    r.open()
                    self.failed(r,"unfinished_batch",lambda:r.ledger.finish(r.tape(sealed=True)),ordinal=1,count=0)
                    continue
                r.all()
                if fault=="late_input":
                    r.receive()
                if fault=="terminal_attempt":
                    expected = "terminal_wait"
                    action = lambda:r.ledger.authorize(None,None)
                else:
                    expected = "input_trace_unverified"
                    action = lambda:r.ledger.finish(r.tape(sealed=fault!="unsealed"))
                self.failed(r,expected,action,ordinal=5,count=5)
                self.assertNotIn(1262,r.issued)
                self.assertEqual(len(r.issued),5)
