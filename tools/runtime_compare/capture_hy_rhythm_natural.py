"""Observe a natural timeout or passive key window in a fresh, owned Windows SR.exe child."""
import argparse
import ctypes as C
import hashlib
import json
import os
from pathlib import Path
from queue import Empty, Full, Queue
import struct
import sys
from threading import Event
from time import monotonic, monotonic_ns, sleep

from capture_hy_inline import TITLE_TIMEOUT, VERSION, verified_game
from native import hy_sr_rhythm as rhythm, hy_sr_ui_pump as ui
from native.hy_rhythm_receipt import Row
from native.hy_sr_freeplay_navigation import Target, run_free_play_route
from native.windows_game_input import foreground_owned_client, press_owned_selector_space, tap_owned_client

PROFILE = Path(__file__).with_name("profiles") / "hy_sr_rhythm_natural.json"
SELECTOR_REFUSALS = frozenset({
    "request", "selector_state", "selector_preview_inactive", "pump_binding", "gui_form",
    "gui_window", "gui_key_binding", "worker_thread", "keyboard_mode", "queue_nonempty",
    "keyboard_handler", "root_route", "descendant_route", "witness_changed", "unreadable",
})


def _profile(game):
    spec = json.loads(PROFILE.read_text(encoding="utf-8"))
    config = spec["observer"]
    if config["mode"] != "natural" or config["tag"] != "SR01":
        raise ValueError("chart_profile_unavailable")
    pack = game / "Song" / config["tag"] / "Song.pak"
    if pack.resolve(strict=True) != pack or not pack.is_file() or pack.stat().st_size != 234114:
        raise ValueError("chart_profile_unavailable")
    with pack.open("rb") as stream:
        if hashlib.file_digest(stream, "sha256").hexdigest() != spec["pack_sha256"]:
            raise ValueError("chart_profile_unavailable")
    # Fresh unlock/config state, not a copied save from an earlier role.
    if any(p.suffix.casefold() == ".sav" for p in game.iterdir()):
        raise ValueError("chart_profile_unavailable")
    return config


def _title_wgc_status(status):
    return {
        0: "title_wgc_no_pair",
        -1: "title_wgc_owner_unverified",
        -2: "title_wgc_geometry_unverified",
        -3: "title_wgc_winrt_unavailable",
        -4: "title_wgc_capture_unavailable",
        -5: "title_wgc_frame_unverified",
        -6: "title_wgc_source_clock_unverified",
        -7: "title_wgc_read_clock_unavailable",
        -8: "title_wgc_internal_unverified",
        -9: "title_wgc_read_clock_future",
        -10: "title_wgc_read_clock_clearance_unverified",
    }.get(status, "title_wgc_unverified")


class _TitleWgc:
    """Native scalar ABI; no frame or timestamp leaves the helper."""
    def __init__(self, library):
        self._dll = dll = C.CDLL(str(library), winmode=0x900)
        self.hold, self.frames, self.close = dll.UrgalWgcHoldTitle, dll.UrgalWgcTitleFrames, dll.UrgalWgcReleaseTitle
        self.hold.argtypes, self.hold.restype = [C.c_uint32, C.c_wchar_p], C.c_void_p
        self.frames.argtypes, self.frames.restype = [C.c_void_p, C.c_void_p], C.c_int
        self.close.argtypes, self.close.restype = [C.c_void_p], None


class _NaturalWgc(_TitleWgc):
    def __init__(self, library):
        super().__init__(library)
        dll = self._dll
        self.begin, self.poll = dll.UrgalWgcBeginNatural, dll.UrgalWgcPollNatural
        self.finish, self.end = dll.UrgalWgcFinishNatural, dll.UrgalWgcEndNatural
        self.begin.argtypes, self.begin.restype = [C.c_void_p, C.c_void_p], C.c_void_p
        self.poll.argtypes, self.poll.restype = [C.c_void_p, C.c_int64], C.c_int
        self.finish.argtypes, self.finish.restype = [C.c_void_p] + [C.c_int64] * 3, C.c_int
        self.end.argtypes, self.end.restype = [C.c_void_p], None


_NATURAL_SCORE = {"trigger": "timeout", "tier": 0, "score_before": 0,
                  "score_after": 0, "motion": "unresolved"}


def _wgc_receipt(message, data, target, arm):
    """Private exact-row and clock wire. Returns only ticks to the local helper."""
    p = message.get("payload") if type(message) is dict and message.get("type") == "send" else None
    event = "hy.rhythm.natural-wgc" + ("-arm" if not arm else "")
    if (data is not None or type(p) is not dict or p.keys() != {"schema", "event", "fields"} or
            type(p["schema"]) is not int or p["schema"] != 1 or p["event"] != event):
        raise ValueError("natural_wgc_receipt_unverified")
    f = p["fields"]
    names = ("lower", "upper", "end") if arm else ("arm",)
    if (type(f) is not dict or f.keys() != {"target", *names, *(_NATURAL_SCORE if arm else ())} or
            type(f["target"]) is not dict or f["target"] != target or
            any(type(n) is not int for n in f["target"].values()) or
            (arm and any(type(f[k]) is not type(v) or f[k] != v for k, v in _NATURAL_SCORE.items()))):
        raise ValueError("natural_wgc_row_unverified")
    def tick(k):
        v = f[k]
        if (type(v) is not str or not 1 <= len(v) <= 19 or not v.isascii() or
                not v.isdecimal() or not 0 < int(v) <= (1 << 63) - 1):
            raise ValueError("natural_wgc_clock_unverified")
        return int(v)
    result = tuple(tick(k) for k in names)
    if arm:
        lower, upper, end = result
        if not (2 <= lower-arm <= 12_000_000 and 2 <= upper-lower <= 500_000 and
                2 <= end-upper and end-lower <= 2_000_000):
            raise ValueError("natural_wgc_clock_unverified")
    return result


def observe(device, cwd, exe, config, exited_error, *, progress, now=monotonic,
            wait=sleep, timeout=TITLE_TIMEOUT, title_wgc=None, natural_wgc=None):
    mode = config["mode"]
    if mode not in ("natural", "predictive"):
        return None, "stock_fixture_unverified"
    predictive = mode == "predictive"
    if title_wgc is not None and predictive:
        return None, "title_wgc_scope_unavailable"
    if natural_wgc is not None and (predictive or title_wgc is not None):
        return None, "natural_wgc_scope_unavailable"
    wgc = title_wgc or natural_wgc
    inbox, overflow, detached, dead = Queue(maxsize=2), Event(), Event(), Event()
    start = monotonic_ns()
    session = None
    held_title = None
    award = None
    child = device.spawn([str(exe)], cwd=str(cwd), stdio="pipe")

    def unreadable():
        return overflow.is_set() or detached.is_set()

    def receipt(message, data):
        try:
            inbox.put_nowait((message, data, monotonic_ns() - start))
        except Full:
            overflow.set()

    def disconnected(reason, *_):
        if reason == "process-terminated":
            dead.set()
        detached.set()

    try:
        if wgc is not None:
            held_title = wgc.hold(child, str(exe))
            if not held_title:
                return None, "natural_wgc_image_unverified" if natural_wgc else "title_wgc_image_unverified"
        progress("attach")
        session = device.attach(child)
        session.on("detached", disconnected)
        probe = ui.SCRIPT.with_name("hy_sr_freeplay_probe.js").read_text(encoding="utf-8")
        nav = session.create_script(probe + "\n" + ui.SCRIPT.read_text(encoding="utf-8"))
        native = None
        if title_wgc is None:
            native = session.create_script(rhythm.SCRIPT.read_text(encoding="utf-8"))
            native.on("message", receipt)
        nav.load()
        if native is not None:
            native.load()
        native_args = (True,) if natural_wgc is not None else ()
        if (nav.exports_sync.install(str(exe), config["tag"], predictive) is not True
                or (native is not None and native.exports_sync.install(str(exe), config, *native_args) is not True)):
            return None, "site_unavailable"
        progress("wait_title")
        device.resume(child)
        title_deadline = now() + timeout
        play_arm_ns = None
        bound_window = None
        observer_failure = None
        hover_refusal = "hover_missing"

        def await_target(surface, after, point):
            nonlocal hover_refusal
            if point is not None:
                hover_refusal = "hover_missing"
                budget = 1.5
            else:
                budget = max(0, title_deadline - now()) if surface == "title" else 12
            deadline = now() + budget
            while not unreadable() and inbox.empty() and now() < deadline:
                row = nav.exports_sync.latest_target()
                if point is not None and surface == "free_play_selector" and now() >= deadline:
                    break  # A slow RPC cannot extend the existing selector hover budget.
                if (type(row) is dict and row.keys() == {"observation","surface","point","hovered"}
                        and type(row["point"]) is list):
                    value = Target(row["observation"], row["surface"], tuple(row["point"]), row["hovered"])
                    if value.valid_after(surface, after):
                        if point is None or (value.hovered and value.point == point):
                            return value
                        hover_refusal = ("hover_not_target" if value.point == point
                                         else "hover_geometry_changed")
                    elif (point is not None and hover_refusal == "hover_missing"
                          and value.valid_after(surface, 0)):
                        hover_refusal = "hover_stale"
                wait(.02)
            if point is not None:
                if unreadable():
                    hover_refusal = "observer_unreadable"
                elif not inbox.empty():
                    hover_refusal = "observer_pending"
            return None

        if title_wgc is not None:
            if await_target("title", 0, None) is None or unreadable():
                return None, "title_wgc_title_unverified"
            window = foreground_owned_client(child)
            if not window:
                return None, "title_wgc_title_unverified"
            result = title_wgc.frames(held_title, window)
            if result == 2 and not unreadable():
                return {"scope": "title_readiness", "fresh_frames": 2}, None
            return None, _title_wgc_status(result)

        def tap(point, gate):
            # Counts requested pairs, not game actions. Failure stops the route.
            nonlocal play_arm_ns, bound_window
            playing = tap.count == 1
            tap.count += 1
            refusal = "other"
            hover_admitted = False

            def admit():
                nonlocal play_arm_ns, refusal, hover_admitted
                if not gate():
                    refusal = hover_refusal
                elif unreadable():
                    refusal = "observer_unreadable"
                elif not inbox.empty():
                    refusal = "observer_pending"
                elif native.exports_sync.progress() != "waiting_free_play":
                    refusal = "observer_phase_changed"
                else:
                    if playing:
                        play_arm_ns = monotonic_ns() - start
                    hover_admitted = True
                    return True
                return False

            def report_input_failure(error):
                if error == "native_input_target_refused":
                    reason = "same_window_recheck" if hover_admitted else "cursor_placement"
                elif error == "native_input_unexpected_prior_event":
                    reason = refusal
                else:
                    reason = {
                        "native_input_point_refused": "invalid_point",
                        "native_input_foreground_refused": "foreground_owner",
                        "native_input_geometry_refused": "client_geometry",
                        "native_input_down_refused": "mouse_down",
                        "native_input_up_unverified": "mouse_up_or_focus",
                        "native_input_move_refused": "cursor_move",
                    }.get(error, "other")
                # Only fixed stage labels leave the probe: no coordinates,
                # window handles, exceptions, or unexpected callback text.
                progress(("selector_input_" if playing else "title_input_") + reason)
                if playing and reason.startswith("hover_"):
                    details = None
                    try:
                        details = nav.exports_sync.selector_hover_evidence()
                    except Exception:
                        pass  # Supplemental receipt cannot alter input outcome.
                    choices = (
                        ("cursor", ("point", "elsewhere", "unknown"), "unknown"),
                        ("route", ("target", "root_empty", "root_other", "selector_empty",
                                   "selector_other", "unknown"), "unknown"),
                        ("queue", ("exact", "exact_drained", "other", "unobserved"), "unobserved"),
                    )
                    values = []
                    for name, allowed, fallback in choices:
                        value = details.get(name) if type(details) is dict else None
                        values.append(value if type(value) is str and value in allowed else fallback)
                    progress("selector_hover_evidence:" + ":".join(values))

            if bound_window is None and not playing:
                bound_window = foreground_owned_client(child)
            if bound_window is None:
                report_input_failure("native_input_foreground_refused")
                return "native_input_foreground_refused"
            if playing:
                try:
                    armed = nav.exports_sync.arm_selector_hover(*point) is True
                except Exception:
                    armed = False
                if not armed:
                    progress("selector_input_hover_binding_unavailable")
                    return "native_input_unexpected_prior_event"
            error = tap_owned_client(child, size=(640,480), point=point, before_press=admit,
                                     recheck=True, expected_window=bound_window, uncoalesced_move=playing)
            if error is None:
                progress(("observe_first_key_window" if predictive else "wait_first_timeout")
                         if playing else "wait_selector")
            else:
                report_input_failure(error)
            return error

        tap.count = 0

        key_provenance = None
        key_refusal = "unconfirmed"

        def admit_space(after):
            nonlocal key_provenance, key_refusal
            if unreadable() or not inbox.empty():
                key_refusal = "observer_busy"
                return None
            if native.exports_sync.progress() != "waiting_free_play":
                key_refusal = "observer_phase_changed"
                return None
            result = nav.exports_sync.admit_selector_space(after, bound_window)
            if type(result) is dict and result.keys() == {"refusal"}:
                reason = result["refusal"]
                if type(reason) is str and reason in SELECTOR_REFUSALS:
                    key_refusal = reason
                return None
            if (type(result) is not dict or result.keys() != {"observation", "window", "worker"}
                    or any(type(result[k]) is not int or not 0 < result[k] < 2**32
                           for k in ("observation", "window", "worker"))
                    or result["window"] != bound_window or result["observation"] <= after):
                key_refusal = "malformed_receipt"
                return None
            key_provenance = (result["window"], result["worker"])
            return result["observation"]

        def press_space(gate):
            nonlocal play_arm_ns, key_refusal

            def stamped_gate():
                nonlocal play_arm_ns, key_refusal
                if not gate():
                    return None
                if unreadable() or not inbox.empty():
                    key_refusal = "observer_busy"
                    return None
                play_arm_ns = monotonic_ns() - start
                return key_provenance

            error = press_owned_selector_space(child, expected_window=bound_window, before_press=stamped_gate)
            progress("observe_first_key_window" if error is None else error)
            if error == "selector_key_native_refused":
                progress("selector_key_admission:" + key_refusal)
            return error

        def await_natural_wgc():
            nonlocal award, observer_failure
            run = natural_wgc.begin(held_title, bound_window)
            if not run:
                observer_failure = "natural_wgc_start_unverified"
                return False
            arm, deadline = 0, now() + 32
            try:
                while not unreadable() and now() < deadline:
                    if natural_wgc.poll(run, arm) < 0:
                        observer_failure = "natural_wgc_frame_unverified"
                        return False
                    try:
                        message, data, stamp = inbox.get(timeout=min(.005, max(0, deadline - now())))
                    except Empty:
                        continue
                    if play_arm_ns is None or stamp <= play_arm_ns or unreadable():
                        break
                    try:
                        ticks = _wgc_receipt(message, data, config["target"], arm)
                    except ValueError as error:
                        observer_failure = str(error)
                        return False
                    if not arm:
                        arm, = ticks
                        deadline = min(deadline, now() + 1.2)
                        continue
                    result = natural_wgc.finish(run, *ticks)
                    if result not in (1, 2):
                        observer_failure = ("natural_wgc_score_roi_changed" if result == -2 else
                                            "natural_wgc_no_bracketed_crops")
                        return False
                    award = {"scope": "natural_first_l", **_NATURAL_SCORE,
                             "score_roi_unchanged": True, "staff_roi_changed": result == 2}
                    return not unreadable()
            finally:
                natural_wgc.end(run)
            observer_failure = "natural_wgc_receipt_unverified"
            return False

        def await_perform(_seq):
            nonlocal award, observer_failure
            if natural_wgc is not None:
                return await_natural_wgc()
            target = config["target"]
            row = Row(1, target["index"], target["clock"], target["lane"])
            deadline = now() + 32
            while not unreadable() and now() < deadline:
                try:
                    message, data, stamp = inbox.get(timeout=min(.1, max(0, deadline - now())))
                except Empty:
                    continue
                if play_arm_ns is None or stamp <= play_arm_ns or unreadable():
                    observer_failure = "observer_refused"
                    return False
                try:
                    if predictive:
                        rhythm.decode_key_window(message, data)
                    else:
                        rhythm.decode_message(message, data, target=row, mode="natural")
                except rhythm.RhythmUnavailable:
                    label = message.get("payload") if type(message) is dict else None
                    observer_failure = ("perform_not_reached" if label == "phase_unobserved"
                                        else "timeout_unobserved" if label == "trial_unobserved"
                                        else "predictive_input_seen" if predictive and label == "predictive_input_seen"
                                        else "observer_refused")
                    return False
                award = dict(message["payload"]["fields"])
                return not unreadable()
            return False

        outcome = run_free_play_route(await_target, tap, await_perform,
                                      selector_key=(press_space, admit_space) if predictive else None)
        if outcome != "perform":
            progress_state = native.exports_sync.progress()
            if progress_state in ("waiting_free_play", "free_play_entered", "perform_verified",
                                  "context_unavailable", "trial_mismatch", "phase_unobserved", "trial_unobserved"):
                progress(progress_state)
            if outcome == "perform_unobserved":
                if observer_failure is not None:
                    outcome = observer_failure
                elif unreadable() or progress_state in ("context_unavailable", "trial_mismatch"):
                    outcome = "observer_refused"
                elif progress_state in ("waiting_free_play", "free_play_entered", "phase_unobserved"):
                    outcome = "perform_not_reached"
                else:
                    outcome = "timeout_unobserved"
            return None, outcome
        return award, None
    finally:
        try:
            if not dead.is_set():
                device.kill(child)
        except exited_error:
            pass
        finally:
            try:
                if session is not None and not session.is_detached:
                    session.detach()
            finally:
                if held_title:
                    wgc.close(held_title)
        progress("closed")


def _protected_title_wgc(env):
    repo = "SMlc666/urgal"
    needed = {
        "GITHUB_ACTIONS": "true", "GITHUB_EVENT_NAME": "workflow_dispatch",
        "GITHUB_REPOSITORY": repo, "GITHUB_REF": "refs/heads/main",
        "GITHUB_WORKFLOW_REF": repo + "/.github/workflows/native-runtime-profile.yml@refs/heads/main",
        "GITHUB_ACTOR": "SMlc666", "GITHUB_TRIGGERING_ACTOR": "SMlc666",
        "GAME_PROFILE": "hy-sr-rhythm-natural", "HY_RHYTHM_SOURCE": "cache",
    }
    library, temp = env.get("URGAL_TITLE_WGC_DLL"), env.get("RUNNER_TEMP")
    if (not library or not temp or env.get("HY_OBSERVE_FIRST_KEY_WINDOW") == "true" or
            any(env.get(key) != value for key, value in needed.items())):
        return None
    path, root = Path(library), Path(temp)
    if (path.is_absolute() and root.is_absolute() and path.name == "urgal_title_wgc.dll" and
            path.parent.name == "wgc" and path.parent.parent.name.startswith("urgal-native-") and
            path.parent.parent.parent == root and path.resolve(strict=True) == path and path.is_file()):
        return path
    return None


def capture(game, progress, *, predictive=False):
    if os.name != "nt" or struct.calcsize("P") != 8:
        return None, "host_unavailable"
    title_wgc = natural_wgc = None
    title = os.environ.get("HY_OBSERVE_TITLE_WGC") == "true"
    natural = os.environ.get("HY_OBSERVE_NATURAL_WGC") == "true"
    if title or natural:
        try:
            helper = None if predictive or (title and natural) else _protected_title_wgc(os.environ)
            if helper is not None:
                if title:
                    title_wgc = _TitleWgc(helper)
                else:
                    natural_wgc = _NaturalWgc(helper)
        except (OSError, RuntimeError, ValueError, AttributeError):
            pass
        if not (title_wgc or natural_wgc):
            return None, "natural_wgc_scope_unavailable" if natural else "title_wgc_scope_unavailable"
    try:
        cwd, exe = verified_game(game, adapted=False)
        config = _profile(cwd) if title_wgc is None else {"mode": "natural", "tag": "SR01"}
        if predictive:
            config = {**config, "mode": "predictive"}
    except (OSError, ValueError, KeyError):
        return None, "stock_fixture_unverified"
    try:
        import frida
        if frida.__version__ != VERSION:
            return None, "provider_unavailable"
        return observe(frida.get_local_device(), cwd, exe, config, frida.ProcessNotFoundError,
                       progress=progress, title_wgc=title_wgc, natural_wgc=natural_wgc)
    except ImportError:
        return None, "provider_unavailable"
    except Exception:
        return None, "host_unavailable"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("game", type=Path)
    parser.add_argument("--observe-first-key-window", action="store_true",
                        help="start selector with Space; observe chart eligibility without rhythm keys")
    args = parser.parse_args()
    closed = False

    def progress(category):
        nonlocal closed
        if category == "closed":
            closed = True
        print("HY_RHYTHM_NATIVE_PHASE=" + category, file=sys.stderr, flush=True)

    if args.observe_first_key_window:
        verdict, failure = capture(args.game, progress, predictive=True)
        label = "HY_RHYTHM_KEY_WINDOW="
    else:
        verdict, failure = capture(args.game, progress)
        label = ("HY_NATURAL_WGC=" if os.environ.get("HY_OBSERVE_NATURAL_WGC") == "true" else
                 "HY_TITLE_WGC=" if os.environ.get("HY_OBSERVE_TITLE_WGC") == "true" else "HY_RHYTHM_NATURAL=")
    print(label + (failure if verdict is None else json.dumps(verdict, separators=(",",":"))), flush=True)
    code = 2 if verdict is None else 0
    if closed and os.name == "nt":
        os._exit(code)
    return code


if __name__ == "__main__":
    sys.exit(main())
