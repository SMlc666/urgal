"""Fixed reasons for selector 18 only. Never export provider exception strings."""

from opening_a01_ordinary_batch_ledger import Refused
from opening_escape_stable import Unobserved


EDGE_PHASES = frozenset(("source_approval","down_receipt","up_receipt","target_readback","target_settle"))
PHASES = EDGE_PHASES | {"active_anchor","trace_end"}
RECEIPT = frozenset(("receipt_shape","receipt_used","receipt_owner","receipt_wait","receipt_interval",
                     "receipt_age","receipt_image","receipt_room","receipt_panel","receipt_marker"))
_GROUPS = {
    "arm_scope": ("native_five_scope","original_five_receiver","actor_scope","tail_scope","input_scope",
                  "native_batch_receiver","native_batch_owner","receiver_unverified","role_unverified"),
    "plan_rejected": ("native_five_plan","outline_unverified"),
    "receipt_unverified": ("native_batch_receipt","anchor_unverified"),
    "acquisition_span": ("native_batch_readback_clock",),
    "authorization_freshness": ("readback_stale",),
    "target_deadline": ("native_five_target_clock",),
    "readback_scope": ("native_batch_capture","native_batch_inactive","readback_unverified"),
    "source_wait": ("native_batch_unsettled","typed_wait_unverified","source_cohort_unverified"),
    "source_optical": ("source_optical_unverified","source_body_changed"),
    "trace_scope": ("batch_trace_fixture","batch_trace_start","batch_trace_receiver","batch_trace_foreign",
                    "batch_trace_not_live","batch_trace_not_ready","batch_trace_read_only","batch_trace_packet"),
    "trace_order": ("batch_trace_order","batch_trace_unexpected","batch_trace_hold","batch_trace_partial",
                    "batch_trace_clock","batch_trace_marker_packet","batch_trace_marker_target",
                    "batch_trace_marker_preceding_sequence","batch_trace_marker_sequence","batch_trace_marker_clock",
                    "batch_trace_marker_geometry","batch_trace_marker_shape","batch_trace_marker_request_count",
                    "batch_trace_marker_missing","input_trace_unverified"),
    "trace_same_marker_tick": ("batch_trace_same_marker_tick",),
    "trace_tick_not_advanced": ("batch_trace_tick_barrier_unobserved",),
    "trace_tick_dispatch_unqualified": ("batch_trace_tick_barrier_dispatch",),
    "trace_tick_early_delivery": ("batch_trace_tick_barrier_early_delivery",),
    "trace_tick_stale_delivery": ("batch_trace_tick_barrier_stale_delivery",),
    "input_unverified": ("native_five_sender","native_five_hold_stale","batch_trace_late","permission_unverified",
                         "delivery_unverified"),
    "target_cursor": ("native_five_cursor","native_batch_transition","native_batch_cursor"),
    "target_unverified": ("native_five_target_lost","native_five_target_unobserved","target_cohort_unverified",
                          "target_optical_unverified","target_body_unstable"),
    "trace_end_unverified": ("batch_trace_end","unfinished_batch"),
}
INTERNAL = {code:reason for reason, codes in _GROUPS.items() for code in codes}
REASONS = frozenset(_GROUPS) | RECEIPT | {
    "fixture_lease_lost","actor_endpoint_unverified","passive_callback_absent",
    "actor_route_after_callback_unverified","arm_interrupted",
}


def _prelude_stages(reason):
    if reason == "passive_callback_absent":
        from hosted_story_actor_motion import REASONS as passive
        return passive | {"passive_effects_partial","passive_effects_unqualified",
                          "passive_observed_without_callback"}
    if reason in ("actor_endpoint_unverified","actor_route_after_callback_unverified"):
        from opening_a01_first_actor import FAILURES as actor
        from opening_a01_env12 import FAILURES as env
        from opening_a01_room_ordinary import FAILURES as ordinary
        from opening_a01_room_handoff import FAILURES as room
        from opening_a01_last_letter import FAILURES as letter
        from opening_story_prefix import OTHER_REFUSALS, STEP_REFUSALS
        return (actor | env | ordinary | room | letter | OTHER_REFUSALS
                | (STEP_REFUSALS - {"story_clear_held_coverage"}))
    return frozenset()


def prelude(row, *, callback_observed=False):
    from opening_a01_first_actor import SUCCESS, validate_row
    qualified = validate_row(row,effects=True)
    if qualified is not None and qualified["status"] == "NOT_RUN":
        reason = "actor_route_after_callback_unverified" if callback_observed else "actor_endpoint_unverified"
        return fixed(reason,prelude_stage=qualified["stage"]) or fixed(reason)
    if not callback_observed and qualified is not None and qualified["stage"] == SUCCESS:
        effects = qualified["effects"]
        stage = ("passive_observed_without_callback" if effects["status"] == "OBSERVED" else
                 "passive_effects_partial" if effects["status"] == "PARTIAL" else
                 effects.get("reason","passive_effects_unqualified"))
        return fixed("passive_callback_absent",prelude_stage=stage)
    return fixed("actor_route_after_callback_unverified" if callback_observed else "actor_endpoint_unverified")


def fixed(reason, phase=None, edge=None, *, prelude_stage=None):
    if type(reason) is not str or reason not in REASONS:
        return None
    row = {"reason":reason}
    if prelude_stage is not None:
        if (phase is not None or edge is not None or type(prelude_stage) is not str
                or prelude_stage not in _prelude_stages(reason)):
            return None
        row["prelude_stage"] = prelude_stage
    if phase is None:
        return row if edge is None else None
    if type(phase) is not str or phase not in PHASES:
        return None
    if phase in EDGE_PHASES:
        if type(edge) is not int or not 1 <= edge <= 5:
            return None
        row["edge"] = edge
    elif edge is not None:
        return None
    row["phase"] = phase
    return row


def admitted(row):
    if type(row) is not dict:
        return None
    normalized = fixed(row.get("reason"),row.get("phase"),row.get("edge"),
                       prelude_stage=row.get("prelude_stage"))
    if normalized != row:
        return None
    return normalized


def refusal(exc):
    if type(exc) not in (Refused,Unobserved):
        return fixed("arm_interrupted")
    internal = str(exc)
    reason = INTERNAL.get(internal,"arm_interrupted")
    # The native readback constructor's narrow bridge catcher already
    # preserves this immediate, typed exception as its Python context.
    original = exc.__context__
    if internal == "native_batch_receipt" and type(original) is Unobserved and str(original) == "tail_prefix_unverified":
        detail = getattr(original,"diagnostic",None)
        if type(detail) is str and detail in RECEIPT:
            reason = detail
    return (fixed(reason,getattr(exc,"original_five_phase",None),getattr(exc,"original_five_edge",None))
            or fixed(reason))
