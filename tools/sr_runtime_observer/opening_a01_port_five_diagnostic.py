"""Failure-only diagnostics for the private graphical port batch.

A detail identifies the operation that refused, not a delivered-input count.
No exception text, timestamps, capture data or process identifiers are exported.
"""
from contextlib import contextmanager
from dataclasses import dataclass
import re
import subprocess

from opening_a01_ordinary_batch_ledger import Refused
from opening_escape_stable import Unobserved


EDGE_PHASES = frozenset(("source_approval","app_arm_write","app_arm_echo","fresh_approval",
                         "fresh_authorize","fresh_preflight",
                         "down_arm","down_send","down_receipt","hold","up_arm","up_send","up_receipt",
                         "ack_prefix","app_ack","target_pending","target_pixels","target_settle","target_echo"))
PHASES = EDGE_PHASES | {"setup","display_start","app_ready","role_binding","seed_anchor",
                       "record_start","sender_open","record_end","app_retirement","process_exit","role_teardown"}
ERRORS = (OSError,ValueError,TypeError,RuntimeError,subprocess.SubprocessError)
MAX_REPORT = 224
ROW = re.compile(rb"PORT_A01_FIVE_LIVE=NOT_RUN stage=([a-z_]{2,75})"
                 rb"(?: phase=([a-z_]{2,25})(?: edge=([1-5]))? reason=([a-z_]{2,40}))?\n")
_GROUPS = {
    "operation_unverified": ("port_batch_setup",),
    "display_unverified": ("fixture_x_start","fixture_x_owner","fixture_x_display_occupied","fixture_x_empty_cookie"),
    "role_unverified": ("live_setup_owner","live_setup_window","port_batch_setup_scope","port_batch_setup_server",
                        "port_batch_owner","port_batch_role"),
    "route_unverified": ("port_batch_plan","port_batch_route","original_five_plan","outline_unverified","anchor_unverified"),
    "source_unverified": ("port_batch_source","port_batch_source_changed","source_cohort_unverified",
                          "typed_wait_unverified","source_body_changed","source_optical_unverified"),
    "readback_unverified": ("port_live_torn","port_live_drawable","port_live_projection","readback_unverified",
                            "port_batch_projection"),
    "approval_unverified": ("permission_unverified","readback_stale","port_batch_hold_stale"),
    "sender_unverified": ("native_five_sender",),
    "trace_scope": ("batch_trace_fixture","batch_trace_receiver","batch_trace_start","batch_trace_foreign",
                    "batch_trace_not_live","batch_trace_packet"),
    "trace_not_ready": ("batch_trace_not_ready",),
    "trace_marker_unverified": ("batch_trace_marker_packet","batch_trace_marker_target","batch_trace_marker_preceding_sequence",
                               "batch_trace_marker_sequence","batch_trace_marker_clock","batch_trace_marker_geometry",
                               "batch_trace_marker_shape","batch_trace_marker_request_count","batch_trace_marker_missing"),
    "trace_order": ("batch_trace_order","batch_trace_unexpected","batch_trace_hold","batch_trace_partial","batch_trace_clock"),
    "trace_late": ("batch_trace_late",),
    "trace_tick_progress_unverified": ("batch_trace_tick_barrier_unobserved",),
    "trace_dispatch_unverified": ("batch_trace_tick_barrier_dispatch",),
    "trace_before_dispatch": ("batch_trace_tick_barrier_early_delivery",),
    "trace_before_tick_floor": ("batch_trace_tick_barrier_stale_delivery",),
    "trace_end_unverified": ("batch_trace_end",),
    "transport_unverified": ("port_batch_order","port_batch_channel","port_batch_frame","port_batch_pair",
                             "port_batch_tape","input_trace_unverified","delivery_unverified"),
    "cue_unverified": ("port_batch_arm_echo","port_batch_marker","port_batch_marker_identity",
                       "port_batch_cue_limit","port_batch_setup_eof","port_batch_settled_echo"),
    "pending_unverified": ("port_batch_pending",),
    "target_unverified": ("port_batch_target","port_batch_target_lost","port_batch_target_clock",
                          "port_batch_target_unobserved","port_batch_target_packet","target_cohort_unverified",
                          "target_optical_unverified","target_body_unstable"),
    "retirement_unverified": ("port_batch_retirement","port_batch_ledger","port_batch_process_exit",
                              "port_batch_process_tail","port_batch_owned_cleanup"),
    "app_refused": ("port_batch_app_refused",),
}
BY_TAG = {tag: reason for reason, tags in _GROUPS.items() for tag in tags}
_TARGET_BRACKET = frozenset(("target_bracket_torn_unclassified","target_publish_before_inner",
                            "target_publish_within_inner","target_publish_after_inner","target_generation_advanced"))
_SAMPLE_FRESHNESS = frozenset(("sample_span_unverified","sample_order_unverified","sample_age_unverified"))
_FRESHNESS = {
    "fresh_authorize": _SAMPLE_FRESHNESS,
    "fresh_preflight": _SAMPLE_FRESHNESS | {"approval_age_unverified","preflight_sample_age_unverified",
                                          "settled_cohort_age_unverified"},
}


@dataclass(frozen=True)
class Detail:
    tag: str
    phase: str
    edge: int | None
    reason: str

    def fields(self, key=str):
        suffix = " "+key("phase")+"="+self.phase
        if self.edge is not None:
            suffix += " "+key("edge")+"="+str(self.edge)
        return suffix+" "+key("reason")+"="+self.reason


def fixed(tag,phase,edge,reason):
    if (phase not in PHASES or tag not in BY_TAG
            or (phase in EDGE_PHASES and (type(edge) is not int or not 1<=edge<=5))
            or (phase not in EDGE_PHASES and edge is not None)):
        return None
    expected = BY_TAG[tag]
    if tag in _GROUPS["approval_unverified"] and phase in ("down_send","up_send"):
        expected = "permission_before_send"
    scoped_freshness = tag=="readback_stale" and reason in _FRESHNESS.get(phase,())
    scoped_bracket = tag=="port_live_torn" and phase=="target_pixels" and reason in _TARGET_BRACKET
    if (reason!=expected and not scoped_freshness and not scoped_bracket and not (tag=="batch_trace_order"
            and phase in ("down_receipt","up_receipt") and reason=="trace_same_marker_tick")):
        return None
    return Detail(tag,phase,edge,reason)


def parse(report):
    row = ROW.fullmatch(report)
    if row is None:
        return None
    tag,phase,edge,reason = (p.decode("ascii") if p is not None else None for p in row.groups())
    if phase is None:
        return tag,None  # exact legacy private refusal format
    detail = fixed(tag,phase,int(edge) if edge is not None else None,reason)
    return (tag,detail) if detail is not None else None


class Failure:
    def __init__(self):
        self.at("setup")
        self.detail = None

    def at(self,phase,edge=None):
        self.phase,self.edge = phase,edge

    def record(self,exc,tap=None):
        if self.detail is not None:
            return
        tag = str(exc) if isinstance(exc,ValueError) else "port_batch_setup"
        if tag not in BY_TAG:
            tag = "port_batch_setup"
        reason = BY_TAG[tag]
        if tag in _GROUPS["approval_unverified"] and self.phase in ("down_send","up_send"):
            reason = "permission_before_send"
        if tag=="readback_stale" and type(exc) is Refused:
            freshness = getattr(exc,"readback_freshness",None)
            if type(freshness) is str and freshness in _FRESHNESS.get(self.phase,()):
                reason = freshness
        if tag=="port_live_torn" and self.phase=="target_pixels" and type(exc) is Unobserved:
            projection = getattr(exc,"port_batch_projection_detail",None)
            if type(projection) is str and projection in _TARGET_BRACKET:
                reason = projection
        if (tag=="batch_trace_order" and self.phase in ("down_receipt","up_receipt")
                and getattr(tap,"refusal",None)==tag and getattr(tap,"_same_marker_tick",None) is True):
            reason = "trace_same_marker_tick"
        self.detail = fixed(tag,self.phase,self.edge,reason)

    @contextmanager
    def remember(self,tap=None):
        try:
            yield
        except ERRORS as err:
            self.record(err,tap)
            raise

    def child_row(self):
        if self.detail is None:
            return "PORT_A01_FIVE_LIVE=NOT_RUN stage=port_batch_setup"
        return "PORT_A01_FIVE_LIVE=NOT_RUN stage="+self.detail.tag+self.detail.fields()
