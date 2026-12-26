"""Fixed read-only semantic observation in the Frida-owned original game child."""
import hashlib
import json
import os
from pathlib import Path
from queue import Empty, Queue
from threading import Lock
import struct
from time import monotonic, monotonic_ns

from adapters import entis_yosuga_native as yosuga
from compare import load_profile, normalize_state
from native import windows_yosuga_accessibility as accessibility
from native.windows_game_input import foreground_owned_client, tap_owned_client
from native.windows_yosuga_cancel import tap_owned_escape

FILES = (("yosuga.exe", yosuga.EXE_SHA256), ("system/yosuga.csx", yosuga.CSX_SHA256))
# The Continue click point uses the pinned original title form.
TITLE_FORM = ("system/title.noa", "b74f4c62f2dd208393552f3cb9b4287af32121c665c1a27ae57d59b1f713fbbc")
# This route's physical point belongs to the original frame.noa layout;
# other routes only need the historical executable and CSX bytecode pins.
BGM_FORM = ("system/frame.noa", "b6f5ad7bd4067ad65ab764faaf76fb9442e0d01ab5c88807ecb7c6cddf5cf875")
# ID_PAGE_CONFIG centered at (400,300) on 800x600, backdrop 532x552.
# ID_VOL_BGM's authored rect starts at (390,107), width 218, art 13 high.
# This interior rail point makes no claim about OS/engine click-to-step math.
BGM_RAIL_POINT = (446, 113)
FRIDA_VERSION = "17.25.2"
DIALOGUE_PHASE_PREFIX = "ENTIS_FIRST_DIALOGUE_PHASE="
DIALOGUE_PHASES = (
    "host_entered", "spawn_begin", "spawned", "attached", "script_created",
    "script_loaded", "installed", "resumed", "title_seen", "start_clicked",
    "start_seen", "dialogue_seen", "cleanup_begin", "child_stopped", "cleanup_done",
    "provider_close_begin", "provider_closed", "result_flushed",
)
# These exact negative outcomes may preserve the independent port observation
# after the existing ordered cleanup seal. None establishes native readiness.
DIALOGUE_EMPTY_LATCH_REASONS = frozenset({
    "inline_dialogue_first_latch_empty",
    "inline_dialogue_first_latch_empty_after_authored_calls",
    "inline_dialogue_first_latch_empty_input_empty",
    "inline_dialogue_first_latch_empty_authored_input_empty",
    "inline_dialogue_first_latch_empty_input_present",
    "inline_dialogue_first_latch_empty_authored_input_present",
})
# Internal Frida breadcrumbs, separate from semantic receipts and phase sealing.
_DIALOGUE_PROBE_REASONS = {
    "owner_missing": "inline_dialogue_owner_missing",
    "no_active_text": "inline_dialogue_no_active_text",
    "first_complete": "inline_dialogue_first_complete",
    "armed": "inline_dialogue_pending_timeout",
    "first_ready": "inline_dialogue_first_ready",
    **{reason.removeprefix("inline_dialogue_"): reason for reason in DIALOGUE_EMPTY_LATCH_REASONS},
    "first_latch_pending": "inline_dialogue_first_latch_pending",
    "first_latch_overshoot": "inline_dialogue_first_latch_overshoot",
    "source_retired": "inline_dialogue_source_retired",
    "owner_retired": "inline_dialogue_owner_retired",
    "total_retired": "inline_dialogue_total_retired",
    "regression_retired": "inline_dialogue_regression_retired",
    "overshoot_retired": "inline_dialogue_overshoot_retired",
    "early_latch_retired": "inline_dialogue_early_latch_retired",
}
_DIALOGUE_POLL_ABSENT = "inline_dialogue_poll_absent"
DIALOGUE_WITNESS_REASONS = frozenset((*_DIALOGUE_PROBE_REASONS.values(), _DIALOGUE_POLL_ABSENT))
_DIALOGUE_RECEIPT_PHASE = {"title": "title_seen", "new_game": "start_seen",
                           "dialogue_ready": "dialogue_seen"}
SCRIPT = Path(__file__).with_name("entis_yosuga_title.js")
RULES = SCRIPT.with_name("entis_yosuga_family_rules.json")
PROFILES = SCRIPT.parent.parent / "profiles"
# Only fixed authored controls, always on the exact 800x600 owned client.
# The case-selected terminal marker and its gate never loosen the title check.
ROUTES = {
    "title": (None, None),
    "new_game": ("entis_yosuga_new_game_r2.json", (401, 336)),
    "first_dialogue": ("entis_yosuga_first_dialogue_r1.template.json", (401, 336)),
    # Title moves ID_PAGE_MENU(_FULL) to (313,324); ID_CONTINUE is
    # local (25,31), 127×24, so (401,367) is an opaque interior point.
    "continue_load": ("entis_yosuga_continue_load_r1.template.json", (401, 367)),
    "config": ("entis_yosuga_config_r1.template.json", (401, 398)),
    "config_return": ("entis_yosuga_config_return_r1.template.json", (401, 398)),
    "config_bgm": ("entis_yosuga_config_bgm_r1.template.json", (401, 398)),
}
TITLE = {"event": "scene.ready", "t_us": 0, "fields": {"scene": "title"}}
_TITLE_COMMAND_FAILURES = {
    "title_command_context_unavailable": "inline_title_command_context_unavailable",
    "title_command_prebaseline": "inline_title_command_prebaseline",
    "title_command_other": "inline_title_command_other",
}
_TITLE_COMMAND_NEXT = {
    "title_command_next_scope_lost": "inline_title_command_next_scope_lost",
    "title_command_next_busy": "inline_title_command_next_busy",
}


_TITLE_ENTRY_CANDIDATES = frozenset({"class_only", "instance_only", "same_entry", "distinct_entries"})
_TITLE_ENTRY_REASONS = frozenset({"window_changed", "owner_unverified", "scope_mismatch", "child_or_owned_window",
                                  "class_unverified", "no_game_entry_candidate", "window_metadata_unavailable"})


_TITLE_LOCATOR_CANDIDATES = frozenset({"installed_instance_candidate"})
_TITLE_LOCATOR_REASONS = ((_TITLE_ENTRY_REASONS - {"scope_mismatch", "no_game_entry_candidate"})
                         | {"creator_not_distinct", "no_installed_game_entry_candidate"})


def _entry_enums(locator):
    return ((_TITLE_LOCATOR_CANDIDATES, _TITLE_LOCATOR_REASONS) if locator else
            (_TITLE_ENTRY_CANDIDATES, _TITLE_ENTRY_REASONS))


_ENTRY_READY, _ENTRY_CLOSED = "title_window_entry_ready", "title_window_entry_closed"
_ENTRY_READY_UNAVAILABLE = "inline_title_window_entry_ready_unavailable"
_ENTRY_ARM_UNAVAILABLE = "inline_title_window_entry_arm_unavailable"
_ENTRY_CLOSE_UNAVAILABLE = "inline_title_window_entry_close_unavailable"
_ENTRY_MARKER_INVALID = "inline_title_window_entry_marker_invalid"
_ENTRY_RETIRED = {
    "title_window_entry_context_retired": "inline_title_window_entry_context_retired",
    "title_window_entry_command_retired": "inline_title_window_entry_command_retired",
}
_ENTRY_FAILURES = frozenset({_ENTRY_READY_UNAVAILABLE, _ENTRY_CLOSE_UNAVAILABLE,
                             _ENTRY_MARKER_INVALID, *_ENTRY_RETIRED.values()})


class CleanupUnavailable(Exception):
    pass


def _verify(game, *, route="title"):
    base = Path(game).resolve(strict=True)
    form = {"config_bgm": BGM_FORM, "continue_load": TITLE_FORM}.get(route)
    for relative, expected in FILES + ((form,) if form else ()):
        path = base / relative
        if path.resolve(strict=True) != path or not path.is_file():
            raise ValueError("unsupported_native_build")
        with path.open("rb") as asset:
            if hashlib.file_digest(asset, "sha256").hexdigest() != expected:
                raise ValueError("unsupported_native_build")
    return base, base / FILES[0][0]


def observe(game, timeout=90, *, route="title", progress=None, close_provider=False,
            title_command=False, title_accessibility=False, title_window_entry=False,
            title_window_locator=False):
    """Never attaches by an external process id or name; no hardware fallback.

    title_command passively observes one scoped Title queue output, then
    independently samples the first same-interpreter poll if it still
    belongs to that Title's Config or Load modal. It sends no input and
    attests no offer, CSX copyback, or host attribution. title_accessibility
    separately examines OS-provided button properties between scoped Title polls.
    title_window_entry is a one-request, same-owner closed-poll sample;
    it does not run UIA or report more than a Win32 metadata classification.
    title_window_locator may independently observe one natural callback of
    an exact registered installed instance; it never qualifies a control.
    """
    if not _valid_title_modes(route, title_command, title_accessibility,
                              title_window_entry, title_window_locator):
        return None, "inline_profile_unavailable"
    if os.name != "nt" or struct.calcsize("P") != 8:
        return None, "native_host_unavailable"
    try:
        cwd, exe = _verify(game, route=route)
    except (OSError, ValueError):
        return None, "unsupported_native_build"
    try:
        import frida
    except ImportError:
        return None, "inline_dependency_unavailable"
    if frida.__version__ != FRIDA_VERSION:
        return None, "inline_dependency_unavailable"
    passive = title_accessibility or title_window_entry or title_window_locator
    try:
        if (route != "first_dialogue" and not passive) or not close_provider:
            return _owned(frida.get_local_device(), cwd, exe, timeout, frida.ProcessNotFoundError,
                          route=route, progress=progress, title_command=title_command,
                          title_accessibility=title_accessibility, title_window_entry=title_window_entry,
                          title_window_locator=title_window_locator)

        child_clean = False

        def report(label):
            nonlocal child_clean
            if label == "cleanup_done":
                child_clean = True
            if progress is not None:
                progress(label)

        result = _owned(frida.get_local_device(), cwd, exe, timeout, frida.ProcessNotFoundError,
                        route=route, progress=report, title_accessibility=title_accessibility,
                        title_window_entry=title_window_entry, title_window_locator=title_window_locator)
        if not child_clean:
            return result if result[0] is None else (None, "inline_cleanup_unavailable")
        # The pinned Frida wheel's public shutdown closes its process-global
        # DeviceManager. Dedicated CLI probes close it after the owned
        # child has been killed/already exited and its session detached.
        report("provider_close_begin")
        try:
            frida.shutdown()
        except Exception:
            return None, "inline_provider_close_unavailable"
        report("provider_closed")
        return result
    except CleanupUnavailable:
        return None, "inline_cleanup_unavailable"
    except Exception:  # Frida/RPC/file errors can contain private paths.
        return None, "inline_host_unavailable"


def _valid_title_modes(route, command, uia, entry=False, locator=False):
    flags = (command, uia, entry, locator)
    return (all(type(value) is bool for value in flags) and sum(flags) <= 1
            and (route == "title" or not any(flags)))


def _title_accessibility(script, results, pid, deadline, arm):
    """Census only between closed polls earned after each host request."""
    def wait(expected):
        marker, _, reason = results.get(timeout=max(0, deadline - monotonic()))
        return None if marker == expected and reason is None else "inline_title_accessibility_scope_unavailable"

    try:
        if failure := wait("title_accessibility_ready"):
            return None, failure
        window = foreground_owned_client(pid)
        if window is None:
            return None, "inline_title_accessibility_focus_unavailable"
        with accessibility.watch_focus(pid, window) as intact:
            if not intact():
                return None, "inline_title_accessibility_focus_unavailable"
            if not arm(1) or script.exports_sync.accessibilityphase(1) is not True:
                return None, "inline_title_accessibility_scope_unavailable"
            if failure := wait("title_accessibility_before"):
                return None, failure
            if not intact():
                return None, "inline_title_accessibility_focus_unavailable"
            sample = accessibility.snapshot(pid, window, deadline - monotonic())
            if not intact():
                return None, "inline_title_accessibility_focus_unavailable"
            if not arm(2) or script.exports_sync.accessibilityphase(2) is not True:
                return None, "inline_title_accessibility_scope_unavailable"
            if failure := wait("title_accessibility_after"):
                return None, failure
            if not intact():
                return None, "inline_title_accessibility_focus_unavailable"
    except Empty:
        return None, "inline_title_accessibility_scope_timeout"
    except OSError:
        return None, "inline_title_accessibility_focus_unavailable"
    if sample == "pair":
        return {"status": "candidate_pair", "controls": ["config", "continue"]}, None
    if type(sample) is not str or (sample not in accessibility.STATUSES and sample != "provider_timeout"):
        sample = "provider_unavailable"
    return {"status": "unavailable", "reason": sample}, None


def _title_window_entry(script, results, pid, deadline, arm, *, locator=False):
    """One owned foreground request; only a later closed Title poll can answer."""
    focus_unavailable = "inline_title_accessibility_focus_unavailable"

    def wait(expected, missing):
        try:
            marker, value, reason = results.get(timeout=max(0, deadline - monotonic()))
        except Empty:
            return None, missing
        if reason is not None:
            return None, reason if reason in _ENTRY_FAILURES else missing
        if marker != expected:
            return None, _ENTRY_MARKER_INVALID
        return value, None

    def arm_failure():
        # Retirement can be queued after ready but before or during the RPC.
        # A sample never qualifies after an unconfirmed request.
        try:
            _, _, reason = results.get_nowait()
        except Empty:
            reason = None
        return None, reason if reason in _ENTRY_FAILURES else _ENTRY_ARM_UNAVAILABLE

    _, failure = wait(_ENTRY_READY, _ENTRY_READY_UNAVAILABLE)
    if failure:
        return None, failure
    try:
        window = foreground_owned_client(pid)
        if window is None:
            return None, focus_unavailable
        with accessibility.watch_focus(pid, window) as intact:
            if not intact():
                return None, focus_unavailable
            if deadline <= monotonic() or not arm(1):
                return arm_failure()
            try:
                accepted = script.exports_sync.requesttitlewindowentry(window)
            except Exception:  # RPC failures may contain private details.
                return arm_failure()
            if accepted is not True:
                return arm_failure()
            if not intact():
                return None, focus_unavailable
            entry, failure = wait(_ENTRY_CLOSED, _ENTRY_CLOSE_UNAVAILABLE)
            if failure:
                return None, failure
            if not intact():
                return None, focus_unavailable
    except OSError:
        return None, focus_unavailable
    candidates, reasons = _entry_enums(locator)
    if locator and type(entry) is tuple:
        candidate, execution = entry
        return {"status": "review_candidate", "entry": candidate, "scope": "single_poll_lifetime_unverified",
                "execution": execution}, None
    if not locator and type(entry) is str and entry in candidates:
        return {"status": "review_candidate", "entry": entry, "scope": "single_poll_lifetime_unverified"}, None
    if type(entry) is str and entry in reasons:
        return {"status": "unavailable", "reason": entry}, None
    return None, _ENTRY_MARKER_INVALID


def _owned(device, cwd, exe, timeout, already_exited, *, route="title", progress=None,
           title_command=False, title_accessibility=False, title_window_entry=False,
            title_window_locator=False):
    if route not in ROUTES or not _valid_title_modes(route, title_command, title_accessibility,
                              title_window_entry, title_window_locator):
        return None, "inline_profile_unavailable"
    profile_name, point = ROUTES[route]
    returning = route == "config_return"
    bgm = route == "config_bgm"
    first_dialogue = route == "first_dialogue"
    watch_window = title_window_entry or title_window_locator
    passive = title_accessibility or watch_window
    window_candidates, window_reasons = _entry_enums(title_window_locator)

    def phase(label):
        if (first_dialogue or passive) and progress is not None:
            progress(label)
    expected = (["title", "config", "bgm_submitted"] if bgm else
                ["title", "config", "title_return"] if returning else
                ["title", "new_game", "dialogue_ready"] if first_dialogue else
                ["title"] if profile_name is None else ["title", route])
    catalog = {}
    for rule in json.loads(RULES.read_text(encoding="utf-8")):
        name = rule["marker"]
        if name in catalog:
            return None, "inline_profile_unavailable"
        catalog[name] = rule
    if any(marker not in catalog for marker in expected):
        return None, "inline_profile_unavailable"
    rules = [catalog[marker] for marker in expected]
    profile = None
    if profile_name is not None:
        with (PROFILES / profile_name).open("rb") as f:
            profile = load_profile(f)
    accessibility_markers = ("title_accessibility_ready", "title_accessibility_before", "title_accessibility_after")
    results = Queue(maxsize=4 if passive else 3 if title_command else len(expected)+1)
    lock = Lock()
    received = 0
    settled = False
    armed_for = 0
    bgm_command_seen = False
    dialogue_wait_reason = _DIALOGUE_POLL_ABSENT

    def arm_stage(stage):
        nonlocal armed_for
        with lock:
            if settled or received != stage or armed_for >= stage:
                return False
            armed_for = stage
            return True

    def offer_error(reason):
        nonlocal settled
        with lock:
            if not settled:
                settled = True
                results.put_nowait((None, None, reason))

    def message(event, data):
        nonlocal received, settled, bgm_command_seen, dialogue_wait_reason
        payload = event.get("payload") if event.get("type") == "send" and data is None else None
        scalar = (bgm and type(payload) is dict and payload.keys() == {"marker", "step"}
                  and payload["marker"] == "bgm_submitted" and type(payload["step"]) is int
                  and 0 <= payload["step"] <= 256)
        marker = payload["marker"] if scalar else payload if type(payload) is str else None
        if marker == "bgm_submitted" and not scalar:
            marker = None
        with lock:
            if settled:
                return
            if watch_window:
                if received == armed_for == 0 and marker == _ENTRY_READY:
                    received = 1
                    results.put_nowait((_ENTRY_READY, None, None))
                    return
                settled = True
                if (received == armed_for == 1 and type(payload) is dict
                        and payload.get("marker") == _ENTRY_CLOSED and type(payload.get("entry")) is str
                        and ((payload.keys() == {"marker", "entry"} and
                              (payload["entry"] in window_reasons or
                               (not title_window_locator and payload["entry"] in window_candidates)))
                             or (title_window_locator and payload.keys() == {"marker", "entry", "execution"}
                                 and payload["entry"] in window_candidates
                                 and type(payload["execution"]) is str
                                 and payload["execution"] in {"executed", "unverified"}))):
                    value = ((payload["entry"], payload["execution"]) if "execution" in payload else payload["entry"])
                    results.put_nowait((_ENTRY_CLOSED, value, None))
                else:
                    reason = _ENTRY_RETIRED.get(marker)
                    if marker == "title_window_entry_ready_invalid":
                        reason = _ENTRY_READY_UNAVAILABLE
                    elif marker == "title_window_entry_close_invalid":
                        reason = _ENTRY_CLOSE_UNAVAILABLE
                    results.put_nowait((None, None, reason or _ENTRY_MARKER_INVALID))
                return
            if title_accessibility:
                if (marker == accessibility_markers[received] and received == armed_for):
                    received += 1
                    settled = received == len(accessibility_markers)
                    results.put_nowait((marker, None, None))
                else:
                    settled = True
                    results.put_nowait((None, None, "inline_title_accessibility_scope_unavailable"))
                return
            if title_command:
                if received == 0 and marker == "title":
                    received = 1
                    results.put_nowait(("title", None, None))
                    return
                if (received == 1 and type(payload) is dict and payload.keys() == {"marker", "control"}
                        and payload["marker"] == "title_command_seen" and type(payload["control"]) is str
                        and payload["control"] in ("config", "continue")):
                    received = 2
                    results.put_nowait(("title_command_seen", payload["control"], None))
                    return
                settled = True
                if received == 2:
                    if (type(payload) is dict and payload.keys() == {"marker", "scene"}
                            and payload["marker"] == "title_command_next_poll"
                            and type(payload["scene"]) is str and payload["scene"] in ("config", "load")):
                        results.put_nowait(("title_command_next_poll", payload["scene"], None))
                    else:
                        reason = _TITLE_COMMAND_NEXT.get(marker, "inline_title_command_next_message_unavailable")
                        results.put_nowait((None, None, reason))
                else:
                    reason = _TITLE_COMMAND_FAILURES.get(marker, "inline_title_command_message_unavailable")
                    results.put_nowait((None, None, reason))
                return
            if bgm and type(payload) is dict and payload.get("marker") == "bgm_command":
                valid = (payload.keys() == {"marker", "notification"}
                         and type(payload["notification"]) is int and 0 <= payload["notification"] <= 5)
                if not valid:
                    diagnostic = "inline_bgm_command_invalid"
                elif received != 2 or armed_for != 2:
                    diagnostic = "inline_bgm_command_pre_input"
                elif bgm_command_seen:
                    diagnostic = "inline_bgm_command_duplicate"
                elif payload["notification"] != 3:
                    diagnostic = ("inline_bgm_thumb_release" if payload["notification"] == 5
                                  else "inline_bgm_not_rail_action")
                else:
                    bgm_command_seen = True
                    return
                settled = True
                results.put_nowait((None, None, diagnostic))
                return
            if scalar and received == armed_for == 2 and not bgm_command_seen:
                settled = True
                results.put_nowait((None, None, "inline_bgm_submission_without_command"))
                return
            # First dialogue readiness is a consequence of the one Start click.
            after_start = first_dialogue and received == 2 and armed_for == 1
            if after_start and type(payload) is dict and payload.keys() == {"dialogue_probe"}:
                label = payload["dialogue_probe"]
                if type(label) is str and label in _DIALOGUE_PROBE_REASONS:
                    dialogue_wait_reason = _DIALOGUE_PROBE_REASONS[label]
                    return  # Never add this to the results queue or advance received.
            if marker == expected[received] and (received == 0 or armed_for == received or after_start):
                received += 1
                settled = received == len(expected)
                results.put_nowait((marker, payload["step"] if scalar else None, None))
            else:
                settled = True
                diagnostic = ("inline_bgm_command_context_unavailable"
                              if bgm and marker == "bgm_command_context_unavailable" else
                              "inline_context_unavailable" if marker == "context_unavailable" else
                              "inline_message_unavailable")
                results.put_nowait((None, None, diagnostic))

    # On the first-dialogue route, setup consumes the same receipt budget
    # as observation. Leave the remaining outer subprocess budget for cleanup.
    # Synchronous Frida setup/cleanup stalls can still hit that outer limit.
    until = monotonic() + timeout if first_dialogue else None
    # This local, suspended spawn is the only entry to a process in this module.
    phase("spawn_begin")
    pid = device.spawn([str(exe)], cwd=str(cwd), stdio="pipe")
    phase("spawned")
    session = None
    child_exited = False

    def detached(reason, *_):
        nonlocal child_exited
        child_exited = reason == "process-terminated"
        offer_error("inline_child_detached")

    try:
        session = device.attach(pid)
        phase("attached")
        session.on("detached", detached)
        script = session.create_script(SCRIPT.read_text(encoding="utf-8"))
        phase("script_created")
        script.on("message", message)
        script.load()
        phase("script_loaded")
        # Leave all existing installs untouched. Only the disabled-by-default
        # passive Title diagnostic passes the fixed third argument.
        diagnostic = ("title_command" if title_command else "title_accessibility" if title_accessibility else
                      "title_window_entry" if title_window_entry else "title_window_locator" if title_window_locator else None)
        params = (str(exe), rules, diagnostic) if diagnostic is not None else (str(exe), rules)
        if script.exports_sync.install(*params) is not True:
            return None, "inline_site_unavailable"
        phase("installed")
        device.resume(pid)
        phase("resumed")
        if until is None:
            until = monotonic() + timeout
        if watch_window:
            return _title_window_entry(script, results, pid, until, arm_stage, locator=title_window_locator)
        if title_accessibility:
            return _title_accessibility(script, results, pid, until, arm_stage)
        flow = []
        first = None
        bound_window = None
        try:
            for marker_expected in expected:
                marker, step, reason = results.get(timeout=max(0,until-monotonic()))
                if reason or marker != marker_expected:
                    return None, reason or "inline_message_unavailable"
                if profile is None:
                    if not title_command:
                        return TITLE, None
                    try:
                        outcome, control, failure = results.get(timeout=max(0, until - monotonic()))
                    except Empty:
                        return None, "inline_title_command_unobserved"
                    if failure or outcome != "title_command_seen":
                        return None, failure or "inline_title_command_message_unavailable"
                    try:
                        next_marker, scene, failure = results.get(timeout=max(0, until - monotonic()))
                    except Empty:
                        next_marker, scene, failure = None, None, "inline_title_command_next_unobserved"
                    next_poll = ({"status": "observed", "scene": scene}
                                 if next_marker == "title_command_next_poll" and failure is None else
                                 {"status": "unverified", "reason": failure})
                    return {"title": TITLE, "command_seen": control, "next_poll": next_poll}, None
                tick = monotonic_ns()
                if first is None:
                    first = tick
                source = {"event": "entis.marker", "t_us": (tick-first)//1000,
                          "fields": {"name": marker}}
                if step is not None:
                    source["event"] = "entis.setting"
                    source["fields"]["step"] = step
                row = normalize_state(profile, "left", source)
                if row is None:
                    return None, "inline_profile_unavailable"
                flow.append(row)
                if first_dialogue:
                    phase(_DIALOGUE_RECEIPT_PHASE[marker])
                if len(flow) == 1:
                    if returning or bgm:
                        bound_window = foreground_owned_client(pid)
                        if bound_window is None:
                            return None, "native_input_foreground_refused"
                        refusal = tap_owned_client(pid, size=(800, 600), point=point,
                                                   before_press=lambda: arm_stage(1), recheck=True,
                                                   expected_window=bound_window)
                    else:
                        refusal = tap_owned_client(pid, size=(800, 600), point=point,
                                                   before_press=lambda: arm_stage(1))
                    if refusal:
                        return None, refusal
                    phase("start_clicked")
                elif bgm and len(flow) == 2:
                    refusal = tap_owned_client(pid, size=(800, 600), point=BGM_RAIL_POINT,
                                               before_press=lambda: arm_stage(2), recheck=True,
                                               expected_window=bound_window)
                    if refusal:
                        return None, refusal
                elif returning and len(flow) == 2:
                    refusal = tap_owned_escape(pid, window=bound_window, before_press=lambda: arm_stage(2))
                    if refusal:
                        return None, refusal
            return flow, None
        except Empty:
            if bgm and len(flow) == 2:
                with lock:
                    saw_command = bgm_command_seen
                return None, "inline_bgm_call_timeout" if saw_command else "inline_bgm_command_timeout"
            if first_dialogue:
                if len(flow) == 2:
                    with lock:
                        return None, dialogue_wait_reason
                return None, ("inline_dialogue_title_timeout", "inline_dialogue_start_timeout")[len(flow)]
            return None, "inline_route_timeout" if profile is not None else "inline_title_timeout"
    finally:
        # No PID lookup, no fallback. Kill only the child we just created.
        phase("cleanup_begin")
        try:
            try:
                if not child_exited:
                    device.kill(pid)
            except already_exited:
                pass
            phase("child_stopped")
        except Exception as exc:
            raise CleanupUnavailable() from exc
        finally:
            try:
                if session is not None and not session.is_detached:
                    session.detach()
            except Exception as exc:
                if not session.is_detached:
                    raise CleanupUnavailable() from exc
        phase("cleanup_done")
