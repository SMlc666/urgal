"""One native Hy title observation; not an input or render comparator."""
from threading import Event, Thread
from time import monotonic, sleep

from .hy_sr_ui_pump import CENSUS_REASONS
from .windows_game_input import PointerAttempt, foreground_owned_client, observe_owned_window, tap_owned_client

PAIR = ["start", "free_play"]
SUPPORTED_ACTIONS = frozenset({"free_play"})


def live_poll(check, seconds, alive, *, now=monotonic, wait=sleep, accept=None):
    end = now() + seconds
    while alive() and now() < end:
        value = check()
        if value:
            return value if accept is None or accept(value, end) else None
        wait(min(.02, max(0, end - now())))
    return None


def _title_offer(value):
    if (type(value) is not dict or value.keys() != {"id", "controls"}
            or type(value["id"]) is not int or not 0 < value["id"] < 2**32
            or type(value["controls"]) is not list or value["controls"] != PAIR):
        raise ValueError("unverified_title_offer")
    return value


def read_title_offer(api):
    value = api.title_offer()
    return None if value is None else _title_offer(value)


class TitleOfferChanged(ValueError):
    """The previously issued live generation is no longer available."""


class TitleOfferHostDeadline(TimeoutError):
    """A reply missed the host deadline; close the owned child, do not retry."""


def _closed_offer_rpc(api, expected, seconds):
    return api.await_closed_title_offer(expected, int(seconds * 1000))


def _closed_arm_rpc(api, expected, action, window, seconds):
    return api.await_closed_title_arm(expected, action, window, int(seconds * 1000))


def _closed_hover_rpc(api, expected, seconds):
    return api.admit_title_down(expected, True, int(seconds * 1000))


def _closed_capture_rpc(api, expected, seconds):
    return api.admit_title_up(expected, True, int(seconds * 1000))


def _closed_selector_rpc(api, expected, seconds):
    return api.await_closed_title_selector(expected, int(seconds * 1000))


def _closed_play_rpc(api, expected, seconds):
    return api.await_closed_title_play(expected, int(seconds * 1000))


class ClosedOfferWaiter:
    """Host deadline for Frida 17.25.2's uncancellable synchronous RPC wait.

    The owned child must be stopped/detached before reaping a timed-out
    waiter. Frida completes its pending RPCs on script destruction.
    """
    def __init__(self):
        self.thread = None

    def request(self, api, expected, seconds):
        return self._request(seconds, _closed_offer_rpc, api, expected)

    def request_arm(self, api, expected, action, window, seconds):
        return self._request(seconds, _closed_arm_rpc, api, expected, action, window)

    def request_hover(self, api, expected, seconds):
        return self._request(seconds, _closed_hover_rpc, api, expected)

    def request_capture(self, api, expected, seconds):
        return self._request(seconds, _closed_capture_rpc, api, expected)

    def request_selector(self, api, expected, seconds):
        return self._request(seconds, _closed_selector_rpc, api, expected)

    def request_play(self, api, expected, seconds):
        return self._request(seconds, _closed_play_rpc, api, expected)

    def request_call(self, provider, *args, seconds):
        # Existing synchronous RPCs also need the same single pending worker
        # and actual host deadline; a timeout is never followed by another RPC.
        return self._request(seconds, lambda _deadline: provider(*args))

    def _request(self, seconds, provider, *args):
        if self.thread is not None:
            raise TitleOfferHostDeadline("closed_title_rpc_still_pending")
        deadline = monotonic() + seconds
        done, reply = Event(), []

        def read_once():
            try:
                reply.append((None, provider(*args, seconds)))
            except BaseException as exc:
                error = exc if isinstance(exc, Exception) else RuntimeError("closed_title_worker_unavailable")
                reply.append((error, None))
            finally:
                done.set()

        worker = Thread(target=read_once, daemon=True)
        worker.start()
        self.thread = worker
        if not done.wait(max(0, deadline - monotonic())):
            raise TitleOfferHostDeadline("closed_title_host_deadline")
        self.thread.join()
        self.thread = None
        error, result = reply[0]
        if error is not None:
            raise error
        return result

    def reap_after_close(self):
        if self.thread is None:
            return True
        self.thread.join(timeout=1)
        if self.thread.is_alive():
            return False
        self.thread = None
        return True


def wait_closed_title_offer(api, timeout, alive, *, waiter, expected=None, now=monotonic):
    """One provider reply triggered by a later owned closed native pump."""
    if not alive():
        return None
    deadline = now() + timeout
    result = waiter.request(api, expected, timeout)
    if now() >= deadline or not alive():
        return None  # A late positive cannot authorize the next operation.
    if type(result) is not dict:
        raise ValueError("unverified_closed_title_offer")
    status = result.get("status")
    if status == "ok" and result.keys() == {"status", "offer"}:
        offer = _title_offer(result["offer"])
        if expected is None or offer["id"] == expected:
            return offer
        raise TitleOfferChanged("closed_title_generation_changed")
    if result.keys() == {"status"}:
        if status == "changed":
            raise TitleOfferChanged("closed_title_generation_changed")
        if status == "timeout":
            return None
    raise ValueError("unverified_closed_title_offer")


def wait_closed_title_selector(api, expected, alive, *, waiter, now=monotonic, seconds=1.5):
    """One new closed same-binding selector pump; never a cached action result."""
    if not alive():
        return False
    end = now() + seconds
    value = waiter.request_selector(api, expected, seconds)
    return (now() < end and alive() and type(value) is dict and value.keys() == {"status", "id"}
            and value["status"] == "ready" and type(value["id"]) is int and value["id"] == expected)


def _wait_closed_title_arm(api, expected, action, window, seconds, alive, waiter, now):
    if not alive():
        return None, "inline_title_action_window_unverified"
    deadline = now() + seconds
    result = waiter.request_arm(api, expected, action, window, seconds)
    if now() >= deadline:
        raise TitleOfferHostDeadline("closed_title_arm_host_deadline")
    if not alive():
        return None, "inline_title_action_window_unverified"
    if type(result) is dict:
        status = result.get("status")
        if status == "armed" and result.keys() == {"status", "id", "point"}:
            if type(result["id"]) is not int or result["id"] != expected:
                return None, "inline_title_offer_changed"
            return result["point"], None
        if result.keys() == {"status"}:
            if status == "changed":
                return None, "inline_title_offer_changed"
            if status == "timeout":
                return None, "inline_title_action_arm_timeout"
            if status == "refused":
                return None, "inline_title_action_arm_refused"
    raise ValueError("unverified_closed_title_arm")


_AUDIT_CAP = 255
_POLL_BLOCKS = frozenset({"pump_busy", "not_offering", "no_candidate", "sample_refused", "read_unavailable"})
_PUMP_BLOCKS = CENSUS_REASONS | frozenset({"other_wrapper", "wrapper_context", "unclosed_bracket", "reentrant_pump"})


def read_title_offer_audit(api):
    """Fixed post-offer diagnostics, never a source of input admission."""
    return _offer_audit(api.title_offer_audit())


def _offer_audit(value):
    counts = ("polls", "resamples", "reoffered")
    if (type(value) is not dict or value.keys() != {*counts, "first_loss", "poll_blocks", "pump_blocks"}
            or any(type(value[key]) is not int or not 0 <= value[key] <= _AUDIT_CAP for key in counts)
            or type(value["first_loss"]) is not str or value["first_loss"] not in _PUMP_BLOCKS | {"none"}):
        raise ValueError("unverified_title_offer_audit")
    for name, allowed in (("poll_blocks", _POLL_BLOCKS), ("pump_blocks", _PUMP_BLOCKS)):
        row = value[name]
        if (type(row) is not dict or not row.keys() <= allowed
                or any(type(n) is not int or not 1 <= n <= _AUDIT_CAP for n in row.values())):
            raise ValueError("unverified_title_offer_audit")
    if value["polls"] != min(_AUDIT_CAP, value["reoffered"] + sum(value["poll_blocks"].values())):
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


_HOVER_REASONS = frozenset({"pump_busy", "not_hover_phase", "generation_mismatch", "no_latched_hover",
                            "native_window_mismatch", "live_sample_refused", "read_unavailable", "admitted"})


_CAPTURE_REASONS = frozenset({"pump_busy", "not_press_phase", "generation_mismatch", "no_latched_capture",
                               "native_window_mismatch", "queue_not_idle", "live_sample_refused",
                               "read_unavailable", "admitted"})
_HELD_SAMPLE = CENSUS_REASONS | frozenset({"capture_route_mismatch", "cursor_mismatch",
    "pressed_flag_missing", "scope_or_read_refused", "native_window_mismatch"})
_PRESS_LOSS = frozenset({"none", "reentrant_pump", "worker_scope", "scope_or_read_refused",
                         "native_window_mismatch"})


def _hover_poll(check_api, generation, alive, audit, *, now, wait):
    return _admission_poll(check_api, generation, alive, audit, now=now, wait=wait)


_CLOSED_HOVER_REASONS = _HOVER_REASONS | {"deadline", "scope_lost", "unavailable"}


def _wait_closed_hover(api, generation, alive, waiter, audit, *, now, seconds=1.5):
    """One fresh native close, only after the existing Win32 arrival checks."""
    audit.update(status="refused", polls={}, closes=0, matches=0)
    if not alive():
        audit["status"] = "child_unavailable"
        return False
    deadline = now() + seconds
    try:
        value = waiter.request_hover(api, generation, seconds)
        if now() >= deadline:
            raise TitleOfferHostDeadline("closed_title_hover_host_deadline")
    except TitleOfferHostDeadline:
        # No pending waiter is reused, and no audit RPC. The outer owner
        # already stops/detaches first, then reaps this transport waiter.
        audit["status"] = "host_deadline"
        return False
    except Exception:
        audit["status"] = "rpc_error"
        raise
    if not alive():
        audit["status"] = "child_unavailable"
        return False
    reason = "malformed_reply"
    if (type(value) is dict and value.keys() == {"id", "admitted", "reason", "closes", "matches"}
            and type(value["id"]) is int and value["id"] == generation
            and type(value["admitted"]) is bool and type(value["reason"]) is str
            and value["reason"] in _CLOSED_HOVER_REASONS
            and value["admitted"] == (value["reason"] == "admitted")
            and type(value["closes"]) is int and type(value["matches"]) is int
            and 0 <= value["matches"] <= value["closes"] <= _AUDIT_CAP
            and (not value["admitted"] or value["matches"] > 0)):
        reason = value["reason"]
        audit.update(closes=value["closes"], matches=value["matches"])
    audit["polls"][reason] = 1  # Exactly one reply for this authored request.
    if reason in {"deadline", "admitted"}:
        audit["status"] = reason
    return reason == "admitted"


def _capture_poll(check_api, generation, alive, audit, *, now, wait):
    return _admission_poll(check_api, generation, alive, audit, now=now, wait=wait, capture=True)


_CLOSED_CAPTURE_REASONS = frozenset({"admitted", "deadline", "scope_lost", "unavailable",
                                    "not_press_phase", "generation_mismatch"})
_CAPTURE_SHAPES = frozenset({"chain", "flat"})


def _wait_closed_capture(api, generation, alive, waiter, audit, *, now, seconds=1.5):
    """One bounded native receipt after the existing Win32 DOWN submission."""
    audit.update(status="refused", polls={}, closes=0, matches=0, sample="none", loss="none",
                 current=None, shape=None)
    if not alive():
        audit["status"] = "child_unavailable"
        return False
    deadline = now() + seconds
    try:
        value = waiter.request_capture(api, generation, seconds)
        if now() >= deadline:
            raise TitleOfferHostDeadline("closed_title_capture_host_deadline")
    except TitleOfferHostDeadline:
        # The existing tap issues its single cleanup UP; the caller destroys
        # the owned child and script before reaping any abandoned waiter.
        audit["status"] = "host_deadline"
        return False
    except Exception:
        audit["status"] = "rpc_error"
        raise
    if not alive():
        audit["status"] = "child_unavailable"
        return False

    reason = "malformed_reply"
    keys = {"id", "admitted", "reason", "closes", "matches", "sample", "loss", "current", "shape"}
    if (type(value) is dict and value.keys() in (keys, keys | {"route"})
            and type(value["id"]) is int and value["id"] == generation
            and type(value["admitted"]) is bool and type(value["reason"]) is str
            and value["reason"] in _CLOSED_CAPTURE_REASONS
            and value["admitted"] == (value["reason"] == "admitted")
            and type(value["closes"]) is int and 0 <= value["closes"] <= _AUDIT_CAP
            and type(value["matches"]) is int and value["matches"] == int(value["admitted"]) <= value["closes"]
            and type(value["sample"]) is str
            and value["sample"] in _HELD_SAMPLE | {"none", "matched", "capture_shape_changed"}
            and (value["sample"] == "none") == (value["closes"] == 0)
            and (value["sample"] == "matched") == value["admitted"]
            and type(value["loss"]) is str and value["loss"] in _PRESS_LOSS
            and value["current"] is None
            and ((type(value["shape"]) is str and value["shape"] in _CAPTURE_SHAPES
                  and value["loss"] == "none") if value["admitted"] else value["shape"] is None)
            and ("route" not in value or _valid_capture_route(value["route"], None, value["closes"]))):
        reason = value["reason"]
        audit.update({k: value[k] for k in ("closes", "matches", "sample", "loss", "shape")})
        if "route" in value:
            audit["route"] = dict(value["route"])
    audit["polls"][reason] = 1  # Exactly one authored close request.
    if reason in {"deadline", "admitted"}:
        audit["status"] = reason
    return reason == "admitted"


_CAPTURE_ROLES = ("root", "panel", "menu", "start", "free_play")
_CAPTURE_LINKS = frozenset(_CAPTURE_ROLES)
_CAPTURE_TARGETS = _CAPTURE_LINKS | {"empty", "unidentified"}
_CAPTURE_CHILDREN = ("panel", "menu", "free_play", "empty", "empty")
_CAPTURE_LAYOUTS = frozenset({"all_empty", "other_link", "partial"})
_CAPTURE_CURSOR = frozenset({"target", "elsewhere", "unverified"})


def _valid_capture_route(route, previous, closes):
    if (type(route) is not dict or type(route.get("attempts")) is not int
            or not 1 <= route["attempts"] <= min(closes, 9) or type(route.get("status")) is not str):
        return False
    status = route["status"]
    if status == "consistent":
        if (route.keys() != {"status", "attempts", "link", "mismatch", "layout", "pressed", "targets", "cursor"}
                or type(route["link"]) is not str or route["link"] not in _CAPTURE_LINKS
                or type(route["mismatch"]) is not str or route["mismatch"] not in {"empty", "other"}
                or type(route["layout"]) is not str or route["layout"] not in _CAPTURE_LAYOUTS
                or type(route["pressed"]) is not bool
                or (route["mismatch"] == "other" and route["layout"] != "other_link")
                or (route["mismatch"] == "empty" and route["link"] in {"start", "free_play"})
                or (route["layout"] == "all_empty" and route["link"] != "root")
                or type(route["cursor"]) is not str or route["cursor"] not in _CAPTURE_CURSOR):
            return False
        targets = route["targets"]
        if (type(targets) is not list or len(targets) != len(_CAPTURE_ROLES)
                or any(type(target) is not str or target not in _CAPTURE_TARGETS for target in targets)):
            return False
        wrong = [(role, actual) for role, actual, expected in zip(_CAPTURE_ROLES, targets, _CAPTURE_CHILDREN)
                 if actual != expected]
        if not wrong:
            return False
        first, actual = wrong[0]
        layout = ("all_empty" if all(target == "empty" for target in targets) else
                  "other_link" if any(target != "empty" for _, target in wrong) else "partial")
        if (route["link"], route["mismatch"], route["layout"]) != (
                first, "empty" if actual == "empty" else "other", layout):
            return False
    elif (status not in {"unverified", "ambiguous"} or route.keys() != {"status", "attempts"}
          or (status == "ambiguous" and route["attempts"] < 2)):
        return False
    if previous is None or route == previous:
        return True
    if route["attempts"] <= previous["attempts"] or previous["status"] == "ambiguous":
        return False
    if status == "ambiguous":
        return True
    unchanged = dict(route, attempts=previous["attempts"])
    if route.get("cursor") == "unverified" and "cursor" in previous:
        unchanged["cursor"] = previous["cursor"]
    return unchanged == previous


def _admission_poll(check_api, generation, alive, audit, *, now, wait, capture=False):
    """Same admission polls, with scalars from the existing provider reads."""
    audit.update(status="deadline", polls={}, closes=0, matches=0)
    fields = {"admitted", "reason", "closes", "matches"}
    reasons = _CAPTURE_REASONS if capture else _HOVER_REASONS
    if capture:
        fields.update(("sample", "loss", "current"))
        audit.update(sample="none", loss="none", current=None)

    def held_observation(value):
        sample, loss, current = value["sample"], value["loss"], value["current"]
        return (type(sample) is str and sample in _HELD_SAMPLE | {"none", "matched"}
                and (sample == "none") == (value["closes"] == 0)
                and (sample != "matched" or value["matches"] > 0)
                and type(loss) is str and loss in _PRESS_LOSS
                and (audit["loss"] == "none" or audit["loss"] == loss)
                and (type(current) is str and current in _HELD_SAMPLE
                     if value["reason"] == "live_sample_refused" else current is None))

    def owned():
        available = alive()
        if not available:
            audit["status"] = "child_unavailable"
        return available

    def check():
        try:
            value = check_api(generation, True)
        except Exception:
            audit["status"] = "rpc_error"
            raise
        envelope = type(value) is dict and (value.keys() == fields
            or (capture and value.keys() == fields | {"route"}))
        admitted = envelope and value["admitted"] is True
        reason = "malformed_reply"
        if (envelope and type(value["admitted"]) is bool
                and type(value["reason"]) is str and value["reason"] in reasons
                and admitted == (value["reason"] == "admitted")
                and type(value["closes"]) is int and audit["closes"] <= value["closes"] <= _AUDIT_CAP
                and type(value["matches"]) is int and audit["matches"] <= value["matches"] <= value["closes"]
                and (not capture or (held_observation(value)
                    and (_valid_capture_route(value["route"], audit.get("route"), value["closes"])
                         if "route" in value else "route" not in audit)))):
            reason = value["reason"]
            audit.update(closes=value["closes"], matches=value["matches"])
            if capture:
                audit.update(sample=value["sample"], loss=value["loss"], current=value["current"])
                if "route" in value:
                    audit["route"] = dict(value["route"])
        counts = audit["polls"]
        counts[reason] = min(_AUDIT_CAP, counts.get(reason, 0) + 1)
        # Counts never provide or revoke the provider's existing admission.
        if admitted:
            audit["status"] = "admitted"
            return True
        return False

    return live_poll(check, 1.5, owned, now=now, wait=wait) is True


_RELEASE_PENDING = frozenset({"waiting", "entry_verified"})
_RELEASE_CLOSE_REFUSALS = frozenset({"callback_missing", "callback_unclosed", "queue_undrained", "close_scope"})
_RELEASE_REFUSALS = _RELEASE_CLOSE_REFUSALS | frozenset({
    "worker_scope", "native_window_mismatch", "reentrant_pump", "read_unavailable",
    "queue_slot", "queue_count", "queue_type", "queue_point", "queue_changed",
    "capture_shape_changed", "held_capture_shape_changed", "held_read_unavailable", "callback_outside",
    "callback_scope", "callback_receiver", "callback_duplicate",
}) | frozenset("held_" + why for why in _HELD_SAMPLE)
_CALLBACK_OUTSIDE = frozenset({"outside_unbound", "outside_scope", "outside_receiver",
                              "outside_scoped", "outside_unreadable"})
_CALLBACK = _CALLBACK_OUTSIDE | {"none", "entered", "returned"}
_SELECTOR_PENDING = frozenset({"waiting", "entry_verified", "close_binding_changed"}) | frozenset(
    phase + "_" + why for phase in ("entry", "close")
    for why in ("worker_scope", "not_idle", "form_or_root", "panel_binding", "child_vector", "active_child"))
_SELECTOR_REFUSED = frozenset({"refused_worker_scope", "refused_native_window_mismatch",
                               "refused_read_unavailable", "refused_reentrant_pump", "refused_callback_outside"})
_RELEASE_FIELDS = {"release", "callback", "selector", "empty_closes", "close_pending"}
_NATIVE_ONLY_SELECTORS = frozenset({"pending", "ready", "unverified"})


def _native_result(value, generation=None, previous=None):
    """Validate the live result, and strip the per-child ID from optional diagnostics."""
    flags = {"observed", "selector_ready", "refused"}
    authored = generation is not None
    if (type(value) is not dict or value.keys() != (flags | {"audit"} if authored else flags)
            or any(type(value[key]) is not bool for key in flags)
            or (value["selector_ready"] and (not value["observed"] or value["refused"]))):
        raise ValueError("unverified_title_result")
    if not authored:
        return None
    row = value["audit"]
    if (type(row) is not dict or row.keys() - {"native_only"} != _RELEASE_FIELDS | {"id"}
            or type(row["id"]) is not int or row["id"] != generation
            or type(row["empty_closes"]) is not int or not 0 <= row["empty_closes"] <= _AUDIT_CAP
            or type(row["close_pending"]) is not bool
            or any(type(row[key]) is not str for key in ("release", "callback", "selector"))):
        raise ValueError("unverified_title_result")

    release, callback, selector = (row[key] for key in ("release", "callback", "selector"))
    observed, ready, refused = (value[key] for key in ("observed", "selector_ready", "refused"))
    if callback not in _CALLBACK:
        raise ValueError("unverified_title_result")
    if observed:
        got = (release == "observed" and callback == "returned"
               and selector in ({"ready"} if ready else _SELECTOR_REFUSED if refused else _SELECTOR_PENDING))
    elif refused:
        got = release in _RELEASE_REFUSALS and selector == "not_attempted"
        required = {
            "callback_outside": _CALLBACK_OUTSIDE, "callback_missing": {"none"},
            "callback_unclosed": {"entered"}, "callback_duplicate": {"entered", "returned"},
            "queue_undrained": {"returned"}, "close_scope": {"returned"},
        }
        if release in required:
            got = got and callback in required[release]
    else:
        got = (release in _RELEASE_PENDING and selector == "not_attempted"
               and callback in ({"none"} if release == "waiting" else {"none", "entered", "returned"}))
    if (not got or (row["close_pending"] and (not refused or observed or release in _RELEASE_CLOSE_REFUSALS))):
        raise ValueError("unverified_title_result")
    only = row.get("native_only")
    if "native_only" in row and (
            observed or not refused or release != "callback_outside" or callback != "outside_scoped"
            or selector != "not_attempted" or row["close_pending"] or row["empty_closes"] == 0
            or type(only) is not dict or only.keys() != {"callback", "selector", "host_attributed"}
            or only["callback"] != "same_empty_pump_returned" or only["host_attributed"] is not False
            or type(only["selector"]) is not str or only["selector"] not in _NATIVE_ONLY_SELECTORS):
        raise ValueError("unverified_title_result")
    if previous is not None:
        earlier, before = previous["release"], previous["callback"]
        prior_only = previous.get("native_only")
        if (prior_only is not None and (only is None or (prior_only["selector"] != "pending" and only != prior_only))
                or prior_only is None and only is not None and earlier in _RELEASE_REFUSALS
                   and not previous["close_pending"]):
            raise ValueError("unverified_title_result")
        if (row["empty_closes"] < previous["empty_closes"]
                or (earlier != release and earlier not in _RELEASE_PENDING)
                or (earlier == "entry_verified" and release == "waiting")
                or (before not in {"none", callback} and not (before == "entered" and callback == "returned"))
                or (earlier in _RELEASE_REFUSALS and not previous["close_pending"]
                    and any(row[key] != previous[key] for key in _RELEASE_FIELDS))
                or (previous["close_pending"]
                    and row["empty_closes"] > previous["empty_closes"] + int(not row["close_pending"]))):
            raise ValueError("unverified_title_result")
    result = {key: row[key] for key in _RELEASE_FIELDS}
    if only is not None:
        result["native_only"] = dict(only)
    return result


def run_title_action(pid, api, action, timeout, next_timeout, alive, progress,
                     *, expected_offer=None, closed_offers=None, pointer_audit=None, now=monotonic, wait=sleep):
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
    if closed_offers is not None:
        if type(expected_offer) is not int or not 0 < expected_offer < 2**32 - 1:
            return None, "inline_title_offer_unavailable"
        generation = expected_offer
        try:
            point, refusal = _wait_closed_title_arm(
                api, generation, action, window, timeout, alive, closed_offers, now)
        except TitleOfferHostDeadline:
            return None, "inline_title_offer_host_deadline"
        if refusal is not None:
            return None, refusal
    else:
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
    attempt = PointerAttempt() if closed_offers is not None and pointer_audit is not None else None

    def before_press():
        if closed_offers is None:
            ok = poll(lambda: api.admit_title_down(generation) is True, 1.5) is True
        else:
            audit = pointer_audit.setdefault("hover", {}) if attempt is not None else {}
            ok = _wait_closed_hover(api, generation, alive, closed_offers, audit, now=now)
        if ok:
            progress("title_native_hover_verified")
        return ok

    def before_release():
        if closed_offers is None:
            ok = poll(lambda: api.admit_title_up(generation) is True, 1.5) is True
        else:
            audit = pointer_audit.setdefault("capture", {}) if attempt is not None else {}
            ok = _wait_closed_capture(api, generation, alive, closed_offers, audit, now=now)
        if ok:
            progress("title_native_capture_observed")
        return ok

    try:
        failure = tap_owned_client(pid, size=(640, 480), point=tuple(point), expected_window=window,
                                   before_press=before_press, before_release=before_release,
                                   recheck=True, uncoalesced_move=True,
                                   **({"attempt": attempt} if attempt is not None else {}))
    finally:
        if attempt is not None:
            pointer_audit.update(boundary=attempt.boundary, move=attempt.move, staging=attempt.staging)
            if attempt.down != "not_attempted":
                pointer_audit.update(down=attempt.down, up=attempt.up)
    if failure is not None:
        return None, "inline_title_action_pointer_refused"

    observed, previous = False, None
    native_audit = pointer_audit.setdefault("native", {}) if attempt is not None else {}
    native_audit["status"] = "deadline"

    def native():
        nonlocal observed, previous
        try:
            value = api.title_action_result()
        except Exception:
            native_audit["status"] = "rpc_error"
            raise
        try:
            previous = _native_result(value, generation if closed_offers is not None else None, previous)
        except ValueError:
            native_audit["status"] = "malformed_reply"
            raise
        if previous is not None:
            native_audit.update(previous)
        if value["observed"]:
            if not observed:
                progress("title_native_callback_observed")
            observed = True
        # A refused empty-entry wrapper can finish a separate QA receipt
        # on a later owned selector bracket, inside this same poll budget.
        # Neither observation changes admission or causes another input.
        only_pending = attempt is not None and native_audit.get("native_only", {}).get("selector") == "pending"
        if value["refused"] and not (previous and (previous["close_pending"] or only_pending)):
            native_audit["status"] = "refused"
            return value
        if value["selector_ready"]:
            return value
        return None

    def accept_native(value, end):
        # A synchronous RPC can return after the host poll's deadline.
        return native_audit.get("native_only", {}).get("selector") != "ready" or now() < end

    try:
        terminal = live_poll(native, next_timeout, alive, now=now, wait=wait, accept=accept_native)
    except Exception:
        if "native_only" in native_audit:
            native_audit["native_only"]["selector"] = "unverified"
        raise
    only = native_audit.get("native_only")
    if (observed or attempt is not None) and not alive():
        native_audit["status"] = "child_unavailable"
        if only is not None:
            only["selector"] = "unverified"
        return None, "inline_title_action_native_unverified"
    if not observed:
        if only is not None:
            native_ready = terminal is not None and only["selector"] == "ready"
            only["selector"] = "unverified"
            if native_ready and foreground_owned_client(pid) == window:
                only["selector"] = "ready"
        return None, "inline_title_action_native_unverified"
    selector_ready = bool(terminal and terminal["selector_ready"] and foreground_owned_client(pid) == window)
    if terminal and terminal["selector_ready"]:
        native_audit["status"] = "selector_ready" if selector_ready else "window_unverified"
    if selector_ready:
        progress("title_selector_input_ready")
    return {"status": "native_observed", "action": action,
            "selector_ready": selector_ready, "host_attributed": False}, None
