"""Fixed no-pixel, no-time diagnostics for the existing A01 tail refusals."""
from opening_escape_stable import Unobserved

PREFIX = frozenset((
    "receipt_shape", "receipt_used", "receipt_owner", "receipt_wait", "receipt_interval",
    "receipt_age", "receipt_image", "receipt_room", "receipt_panel", "receipt_marker",
    "source_wait_missing", "source_wait_torn", "source_wait_other", "source_interval", "source_age",
    "source_image", "source_room", "source_panel", "source_marker", "source_support", "source_body",
    "leaf_seed_shape", "leaf_seed_interval", "leaf_seed_wait", "leaf_seed_optics", "leaf_seed_age",
))
PORT_GATE = frozenset((
    "port_passive_adapter_entry", "port_passive_recorder_start", "port_passive_sampling",
    "port_passive_record_end", "port_passive_record_end_unverified", "port_passive_post_end_owner",
    "port_passive_ended", "port_passive_recorder_cleanup", "port_passive_callback_ready",
))
PASSIVE = PORT_GATE | frozenset((
    "route_unvalidated", "route_room", "route_env12", "route_actor", "route_scope",
    "passive_not_run", "passive_partial", "callback_absent", "callback_result_missing",
    "callback_started_route_rejected",
))


def prefix(detail):
    if detail not in PREFIX:
        raise ValueError("invalid prefix diagnostic")
    err = Unobserved("tail_prefix_unverified")
    err.diagnostic = detail
    return err


def optical_detail(space, kind):
    suffix = {
        "ordinary_room_art_unobserved":"room",
        "ordinary_panel_unobserved":"panel",
        "ordinary_marker_unobserved":"marker",
    }.get(kind,"image")
    return f"{space}_{suffix}"


def allowed(role, reason, detail):
    if type(detail) is not str:
        return False
    if reason == "tail_prefix_unverified":
        return detail in PREFIX
    if reason == "passive_unqualified":
        if role == "port":
            from opening_port_actor_passive import PORT_REASONS
            return detail in PASSIVE or detail in PORT_REASONS
        return detail in PASSIVE - PORT_GATE
    return False
