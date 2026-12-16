"""Fixed no-pixel, no-time diagnostics for the existing A01 tail refusals."""
from opening_escape_stable import Unobserved

PREFIX = frozenset((
    "receipt_shape", "receipt_used", "receipt_owner", "receipt_wait", "receipt_interval",
    "receipt_age", "receipt_image", "receipt_room", "receipt_panel", "receipt_marker",
    "source_wait_missing", "source_wait_torn", "source_wait_other", "source_interval", "source_age",
    "source_image", "source_room", "source_panel", "source_marker", "source_support", "source_body",
    "leaf_seed_shape", "leaf_seed_interval", "leaf_seed_wait", "leaf_seed_optics", "leaf_seed_age",
))
DOWN = frozenset((
    "down_approval_identity", "down_approval_age", "down_source_deadline",
    "down_source_wait", "down_source_optical", "down_source_support",
    "down_audit_unverified", "down_sample_age",
))
PORT_WAIT_QUALITIES = frozenset((
    "missing", "read_error", "file_rejected", "unlinked_inode", "future", "stale",
    "protocol", "sequence", "not_actor", "wrong_cursor",
))
PORT_WAIT = frozenset(f"port_sample_wait_{side}_{quality}" for side in ("before","after")
                      for quality in PORT_WAIT_QUALITIES)
PORT_SAMPLE = PORT_WAIT | frozenset((
    "port_sample_focus_before", "port_sample_owner_before", "port_sample_wait_before",
    "port_sample_hierarchy_before", "port_sample_image_read", "port_sample_hierarchy_after",
    "port_sample_wait_after", "port_sample_owner_after", "port_sample_focus_after",
    "port_sample_input_drain", "port_sample_room", "port_sample_panel", "port_sample_body",
    "port_sample_book", "port_sample_width", "port_sample_cadence", "port_sample_delivery_age",
    "port_sample_typed_bracket", "port_sample_frame_shape",
))
PORT_GATE = PORT_SAMPLE | frozenset((
    "port_passive_adapter_entry", "port_passive_recorder_start", "port_passive_sampling",
    "port_passive_record_end", "port_passive_record_end_unverified", "port_passive_post_end_owner",
    "port_passive_ended", "port_passive_recorder_cleanup", "port_passive_callback_ready",
))
PASSIVE = PORT_GATE | frozenset((
    "route_unvalidated", "route_room", "route_env12", "route_actor", "route_scope",
    "passive_not_run", "passive_partial", "callback_absent", "callback_result_missing",
    "callback_started_route_rejected",
))


# Reuse sample detail strings, not the tail route or input mode.
COLON_PORT_FAILURES = PORT_SAMPLE | frozenset((
    "port_actor_endpoint", "port_actor_anchor", "port_actor_book",
    "port_adapter_owner", "port_adapter_anchor_read", "port_adapter_recorder",
    "port_adapter_exception", "port_adapter_presence_fallback",
    "port_collect_endpoint", "port_collect_entry_lease", "port_collect_sample_scope",
    "port_collect_exception", "port_collect_final_lease",
    "port_passive_record_end_unverified", "port_passive_post_end_owner",
    "port_passive_post_end_wait", "port_passive_recorder_cleanup",
))


def port_wait_detail(side, quality):
    base=f"port_sample_wait_{side}"
    detailed=f"{base}_{quality}"
    return detailed if detailed in PORT_WAIT else base


def prefix(detail):
    if detail not in PREFIX:
        raise ValueError("invalid prefix diagnostic")
    err = Unobserved("tail_prefix_unverified")
    err.diagnostic = detail
    return err


def down(detail):
    if detail not in DOWN:
        raise ValueError("invalid before-down diagnostic")
    err = Unobserved("tail_down_unverified")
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
    if reason == "tail_down_unverified":
        return detail in DOWN
    if reason == "passive_unqualified":
        if role == "port":
            from opening_port_actor_passive import PORT_REASONS
            return detail in PASSIVE or detail in PORT_REASONS
        return detail in PASSIVE - PORT_GATE
    return False
