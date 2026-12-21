"""One native Hy title observation; not an input or render comparator."""
from time import monotonic, sleep

from .hy_sr_ui_pump import CENSUS_REASONS
from .windows_game_input import foreground_owned_client, observe_owned_window, tap_owned_client

PAIR = ["start", "free_play"]
SUPPORTED_ACTIONS = frozenset({"free_play"})


def live_poll(check, seconds, alive, *, now=monotonic, wait=sleep):
    end = now() + seconds
    while alive() and now() < end:
        value = check()
        if value:
            return value
        wait(min(.02, max(0, end - now())))
    return None


def read_title_offer(api):
    value = api.title_offer()
    if value is None:
        return None
    if (type(value) is not dict or value.keys() != {"id", "controls"}
            or type(value["id"]) is not int or not 0 < value["id"] < 2**32
            or type(value["controls"]) is not list or value["controls"] != PAIR):
        raise ValueError("unverified_title_offer")
    return value


_OFFER_AUDIT_CAP = 255
_POLL_BLOCKS = frozenset({"pump_busy", "not_offering", "no_candidate", "sample_refused", "read_unavailable"})
_PUMP_BLOCKS = CENSUS_REASONS | frozenset({"other_wrapper", "wrapper_context", "unclosed_bracket", "reentrant_pump"})


def read_title_offer_audit(api):
    """Fixed post-offer diagnostics, never a source of input admission."""
    return _offer_audit(api.title_offer_audit())


def _offer_audit(value):
    counts = ("polls", "resamples", "reoffered")
    if (type(value) is not dict or value.keys() != {*counts, "first_loss", "poll_blocks", "pump_blocks"}
            or any(type(value[key]) is not int or not 0 <= value[key] <= _OFFER_AUDIT_CAP for key in counts)
            or type(value["first_loss"]) is not str or value["first_loss"] not in _PUMP_BLOCKS | {"none"}):
        raise ValueError("unverified_title_offer_audit")
    for name, allowed in (("poll_blocks", _POLL_BLOCKS), ("pump_blocks", _PUMP_BLOCKS)):
        row = value[name]
        if (type(row) is not dict or not row.keys() <= allowed
                or any(type(n) is not int or not 1 <= n <= _OFFER_AUDIT_CAP for n in row.values())):
            raise ValueError("unverified_title_offer_audit")
    if value["polls"] != min(_OFFER_AUDIT_CAP, value["reoffered"] + sum(value["poll_blocks"].values())):
        raise ValueError("unverified_title_offer_audit")
    return value


_ARM_REASONS = frozenset({
    "pump_busy", "not_offering", "no_candidate", "generation_mismatch", "invalid_request",
    "snapshot_read_error", "snapshot_refused", "native_window_read_error", "native_window_mismatch",
    "click_range_missing", "click_range_exception", "click_protection", "click_attach_unavailable",
    "click_attach_exception", "click_flush_exception", "armed",
})


def read_title_arm_audit(api):
    """Discriminate a refused arm without disclosing the HWND, address or point."""
    value = api.title_arm_audit()
    if (type(value) is not dict or value.keys() != {"reason", "snapshot", "offer_audit"}
            or type(value["reason"]) is not str or value["reason"] not in _ARM_REASONS):
        raise ValueError("unverified_title_arm_audit")
    snapshot = value["snapshot"]
    if (value["reason"] == "snapshot_refused"
            and (type(snapshot) is not str or snapshot not in CENSUS_REASONS)
            or value["reason"] != "snapshot_refused" and snapshot is not None):
        raise ValueError("unverified_title_arm_audit")
    # This reader is called only after the host rejected the returned arm
    # point. A native success here is not host acceptance or a sent gesture.
    reason = "point_unverified" if value["reason"] == "armed" else value["reason"]
    return {"reason": reason, "snapshot": snapshot, "offer_audit": _offer_audit(value["offer_audit"])}


def run_title_action(pid, api, action, timeout, next_timeout, alive, progress,
                     *, expected_offer=None, now=monotonic, wait=sleep):
    """Use one semantic offer in a fresh owned child, never retry a dose."""
    if type(action) is not str or action not in SUPPORTED_ACTIONS:
        return None, "inline_title_action_unsupported"

    def poll(check, seconds):
        return live_poll(check, seconds, alive, now=now, wait=wait)

    def owned_window():
        if observe_owned_window(pid, size=(640, 480)) != "foreground_expected":
            return None
        return foreground_owned_client(pid)

    # A scoped caller already observed this title. Do the Windows queries
    # before the final native revalidation; the normal tap still verifies
    # the same owned window and client before it sends any movement.
    window = owned_window() if expected_offer is not None else None
    if expected_offer is not None and not window:
        return None, "inline_title_action_window_unverified"
    current = poll(lambda: read_title_offer(api), timeout)
    if current is not None and expected_offer is not None and current["id"] != expected_offer:
        return None, "inline_title_offer_changed"
    if current is None or action not in current["controls"]:
        return None, "inline_title_offer_unavailable"
    if expected_offer is None:
        window = owned_window()
    if not window or not alive():
        return None, "inline_title_action_window_unverified"
    generation = current["id"]
    point = api.arm_title_action(generation, action, window)
    if (type(point) is not list or len(point) != 2
            or any(type(v) is not int or not 0 < v < lim for v, lim in zip(point, (639, 479)))):
        return None, "inline_title_action_arm_refused"
    progress("title_action_armed")

    def before_press():
        ok = poll(lambda: api.admit_title_down(generation) is True, 1.5) is True
        if ok:
            progress("title_native_hover_verified")
        return ok

    def before_release():
        ok = poll(lambda: api.admit_title_up(generation) is True, 1.5) is True
        if ok:
            progress("title_native_capture_observed")
        return ok

    failure = tap_owned_client(pid, size=(640, 480), point=tuple(point), expected_window=window,
                               before_press=before_press, before_release=before_release,
                               recheck=True, uncoalesced_move=True)
    if failure is not None:
        return None, "inline_title_action_pointer_refused"

    observed = False

    def native():
        nonlocal observed
        value = api.title_action_result()
        if (type(value) is not dict or value.keys() != {"observed", "selector_ready", "refused"}
                or any(type(v) is not bool for v in value.values())
                or (value["selector_ready"] and (not value["observed"] or value["refused"]))):
            raise ValueError("unverified_title_result")
        if value["observed"]:
            if not observed:
                progress("title_native_callback_observed")
            observed = True
        return value if value["selector_ready"] or value["refused"] else None

    terminal = poll(native, next_timeout)
    if not observed or not alive():
        return None, "inline_title_action_native_unverified"
    selector_ready = bool(terminal and terminal["selector_ready"] and foreground_owned_client(pid) == window)
    if selector_ready:
        progress("title_selector_input_ready")
    return {"status": "native_observed", "action": action,
            "selector_ready": selector_ready, "host_attributed": False}, None
