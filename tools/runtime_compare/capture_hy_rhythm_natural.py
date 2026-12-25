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
from threading import Event, Lock
from time import get_clock_info, monotonic, monotonic_ns, perf_counter_ns, sleep

from capture_hy_inline import TITLE_TIMEOUT, VERSION, verified_game
from compare_hy_first_l_frames import TraceError, analyze, validate
from native import hy_sr_rhythm as rhythm, hy_sr_ui_pump as ui
from native import hy_sr_canvas as canvas_wire
from native.hy_rhythm_receipt import Row
from native.hy_first_l_optics import load_optics
from native.hy_sr_freeplay_navigation import (
    SELECTOR_HOVER_BUCKETS, Target, run_free_play_route, selector_hover_probe_phase)
from native.windows_game_input import (FirstLClockUnavailable, FirstLDispatch, FirstLObservedDispatch,
                                       FirstLSubmission, FirstLWindow, first_l_event_clock, foreground_owned_client, owned_first_l_once,
                                       press_owned_selector_space, tap_owned_client)

PROFILE = Path(__file__).with_name("profiles") / "hy_sr_rhythm_natural.json"
NATURAL_INSTALL_SECONDS = 10
NATURAL_INSTALL_STATUS_SECONDS = 1.5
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



class RetainedNatural:
    """One native natural window on the already-owned title child.

    The existing profile, selector gate, rhythm hook and canvas collector
    remain the sources. Only the process owner supplies this continuation.
    The host joins the real Perform return independently of the other side.
    """
    def __init__(self, config, canvas):
        self.config, self.canvas = config, canvas
        self.inbox, self.fault = Queue(maxsize=2), Event()
        self.lock = Lock()
        self.native = None
        self.disabled = False
        self.install_failure = "site_rhythm_unavailable"
        self.install_waiter = self.disable_waiter = None
        self.armed_ns = self.perform_ns = None
        self.seen = 0
        self.offer = None
        self.spent = self.closed = self.complete = False
        self.verdict = None
        self.canvas_ready = False
        self.canvas_open_ns = self.canvas_end_ns = None

    @classmethod
    def prepare(cls, game, reader):
        # The exact same source/profile and in-memory references as the
        # existing no-key natural lane, before the disposable child starts.
        return cls(_profile(game), canvas_wire.CanvasCollector(
            load_optics(game, reader), defer_optics=True, optics_diagnostics=True))

    def install(self, session, exe):
        if self.native is not None:
            return False
        source = canvas_wire.SCRIPT.read_text(encoding="utf-8") + "\n" + rhythm.SCRIPT.read_text(encoding="utf-8")
        try:
            self.native = session.create_script(source)
            self.native.on("message", self._receive)
            self.native.load()
        except Exception:
            self.install_failure = "site_rhythm_load_unavailable"
            return False
        from native.hy_sr_title_pointer import ClosedOfferWaiter
        self.install_waiter = ClosedOfferWaiter()
        try:
            installed = self.install_waiter.request_call(self.native.exports_sync.install,
                str(exe), self.config, True, False, False, False, True, seconds=NATURAL_INSTALL_SECONDS)
            if installed is not True:
                self.install_failure = self.install_waiter.request_call(
                    rhythm.install_failure, self.native.exports_sync, seconds=NATURAL_INSTALL_STATUS_SECONDS)
                return False
        except Exception:
            self.install_failure = "site_rhythm_rpc_unavailable"
            return False
        return True

    def disable_failed_provider(self):
        """Only before resume: destroy the optional failed script, not the title owner."""
        from native.hy_sr_title_pointer import ClosedOfferWaiter
        if (self.native is None or self.disabled
                or self.install_waiter is not None and self.install_waiter.thread is not None):
            # A timed-out synchronous RPC cannot be cancelled or followed by
            # another operation on this provider. The owned child must close.
            return False
        self.disable_waiter = ClosedOfferWaiter()
        destroyed = Event()
        try:
            self.native.on("destroyed", lambda *_: destroyed.set())
            self.disable_waiter.request_call(self.native.unload, seconds=1.5)
            if not destroyed.wait(timeout=1):
                return False
        except Exception:
            return False
        self.native = None
        self.disabled = True
        return True

    def reap_after_close(self):
        installed = self.install_waiter is None or self.install_waiter.reap_after_close()
        disabled = self.disable_waiter is None or self.disable_waiter.reap_after_close()
        return installed and disabled

    def _receive(self, message, data):
        # CPython 3.12 Windows monotonic_ns is the coarse GetTickCount64
        # clock. Use the same high-resolution host counter as NaturalPort
        # for strict ordering and window overlap, never the child's clock.
        stamp = perf_counter_ns()
        with self.lock:
            if self.closed or self.armed_ns is None or stamp <= self.armed_ns:
                self.fault.set()
                return
            if self.canvas.accept(message, data):
                if self.canvas_open_ns is None and self.canvas.summary()["handoffs"]:
                    self.canvas_open_ns = stamp
                if self.canvas_end_ns is None and self.canvas.done.is_set() \
                        and self.canvas.summary()["state"] == "complete":
                    self.canvas_end_ns = stamp
                return
            self.seen += 1
            if self.seen > 2:
                self.fault.set()
                return
            try:
                self.inbox.put_nowait((message, data, stamp))
            except Full:
                self.fault.set()

    def _alive(self, alive):
        return alive() and not self.fault.is_set()

    def _foreground(self, live):
        return self.offer is not None and foreground_owned_client(live.pid) == self.offer[2]

    def prepare_play(self, live, expected, waiter, alive):
        # A single fresh, closed selector pump supplies the actual chart
        # row and native Play geometry. No selection can be assumed from title.
        if self.disabled or self.native is None or self.offer is not None or self.spent \
                or not self._alive(alive) or not self.inbox.empty():
            return False
        deadline = monotonic() + 1.5
        value = waiter.request_play(live.ui.exports_sync, expected, 1.5)
        if (monotonic() >= deadline or not self._alive(alive) or type(value) is not dict
                or value.keys() != {"status", "id", "selection", "target", "worker", "window"}
                or value["status"] != "ready" or type(value["id"]) is not int or value["id"] != expected
                or value["selection"] != self.config["tag"]
                or any(type(value[k]) is not int or not 0 < value[k] < 2**32 for k in ("worker", "window"))):
            return False
        target = Target.from_wire(value["target"])
        if target is None or not target.valid_after("free_play_selector", 0):
            return False
        self.offer = (target, value["worker"], value["window"])
        return self._foreground(live)

    def _next(self, alive):
        # The original can finish while the other owned process runs.
        # A queued event is usable only if it actually arrived inside this
        # trial's bound, even if the host reads it later.
        if self.armed_ns is None:
            return None
        end = self.armed_ns + 32_000_000_000
        while self._alive(alive):
            remaining = (end - perf_counter_ns()) / 1e9
            try:
                value = (self.inbox.get_nowait() if remaining <= 0 else
                         self.inbox.get(timeout=min(.1, remaining)))
            except Empty:
                if remaining <= 0:
                    return None
                continue
            return value if self.armed_ns < value[2] <= end and self._alive(alive) else None
        return None

    def play(self, live, waiter, alive, progress, *, observe_during=None):
        if (self.offer is None or self.spent or not self._alive(alive) or not self._foreground(live)
                or observe_during is not None and not callable(observe_during)):
            return "free_play_selector_target_unavailable"
        self.spent = True
        target, worker, window = self.offer
        api = live.ui.exports_sync

        def await_target(surface, after, point):
            if point is None:
                return target if target.valid_after(surface, after) and self._alive(alive) else None
            end = monotonic() + 1.5
            while self._alive(alive) and self._foreground(live) and self.inbox.empty() and monotonic() < end:
                row = waiter.request_call(api.latest_target, seconds=max(.001, end - monotonic()))
                value = Target.from_wire(row)
                if (monotonic() < end and value is not None and value.valid_after(surface, after)
                        and value.hovered and value.point == point):
                    return value
                sleep(min(.02, max(0, end - monotonic())))
            return None

        def tap(point, gate):
            if waiter.request_call(api.arm_selector_hover, *point, seconds=1.5) is not True:
                return "native_input_unexpected_prior_event"

            def admit():
                # Same existing ordinary hover route, again checked by the
                # Win32 helper immediately before a single normal pair.
                if waiter.request_call(self.native.exports_sync.progress, seconds=1.5) != "waiting_free_play":
                    return False
                if not gate() or not self._alive(alive) or not self._foreground(live) or not self.inbox.empty():
                    return False
                with self.lock:
                    if self.seen or self.fault.is_set() or self.armed_ns is not None:
                        return False
                    self.armed_ns = perf_counter_ns()
                return True

            return tap_owned_client(live.pid, size=(640, 480), point=point, before_press=admit,
                                    recheck=True, expected_window=window, uncoalesced_move=True)

        read_started = False

        def read_perform():
            nonlocal read_started
            if read_started:
                return False  # No retries or substitution of an arbitrary later event.
            read_started = True
            value = self._next(alive)
            if value is None or not self._foreground(live):
                return False
            message, data, stamp = value
            payload = message.get("payload") if type(message) is dict and message.get("type") == "send" else None
            if (data is not None or type(payload) is not dict or payload.keys() != {"schema", "event", "fields"}
                    or type(payload["schema"]) is not int or payload["schema"] != 1
                    or payload["event"] != "hy.rhythm.perform"):
                return False
            fields = payload["fields"]
            if (type(fields) is not dict or fields.keys() != {"selection", "phase", "worker"}
                    or fields["selection"] != self.config["tag"] or type(fields["phase"]) is not int
                    or fields["phase"] != 3 or type(fields["worker"]) is not int or fields["worker"] != worker):
                return False
            self.perform_ns = stamp
            progress("original_rhythm_ready")
            return True

        def await_perform(_after):
            # Navigation reaches here only after the scoped hover gate and
            # successful normal down/up submission. The other owner may now
            # be driven while its independent reader runs. Neither a caller's
            # return value nor a submitted pointer proves native consumption.
            if observe_during is None:
                read_perform()
            else:
                observe_during(read_perform)
            return self.perform_ns is not None

        return run_free_play_route(await_target, tap, await_perform, selector_only=True)

    def finish(self, live, alive):
        if self.perform_ns is None or self.verdict is not None or not self._foreground(live):
            return False
        value = self._next(alive)
        if value is None or value[2] <= self.perform_ns or not self._foreground(live):
            return False
        message, data, _ = value
        target = self.config["target"]
        try:
            rhythm.decode_message(message, data, target=Row(1, target["index"], target["clock"], target["lane"]),
                                  mode="natural")
        except rhythm.RhythmUnavailable:
            return False
        self.verdict = dict(message["payload"]["fields"])
        self.canvas_ready = self.canvas.done.wait(timeout=1)
        self.complete = self._alive(alive) and self._foreground(live)
        return self.complete

    def close(self):
        # Called only after the existing owned process is killed/detached.
        # A duplicate/early/foreign source event invalidates the receipt.
        with self.lock:
            self.closed = True

    def sealed_result(self):
        if (not self.closed or not self.complete or self.fault.is_set() or self.seen != 2 or not self.inbox.empty()
                or self.verdict is None):
            return None
        packet = self.canvas.packet() if self.canvas_ready else None
        if packet is not None:
            try:
                source, _, anchors, score, _ = validate(
                    {k: v for k, v in packet.items() if k != "records"}, packet["records"])
                if (source != "original" or score != 0 or set(anchors) != {"judgment", "window_end"}
                        or anchors["judgment"] >= anchors["window_end"]):
                    packet = None
            except (TraceError, KeyError, TypeError):
                packet = None
        # Only the independently received actual window bounds may
        # support a same-host overlap check. Never compare either local clock.
        window = ((self.canvas_open_ns, self.canvas_end_ns)
                  if packet is not None and type(self.canvas_open_ns) is type(self.canvas_end_ns) is int
                  and self.armed_ns < self.canvas_open_ns < self.canvas_end_ns else None)
        return {"receipt": self.verdict, "trace": packet, "host_window": window,
                "canvas_summary": self.canvas.summary(),
                "optics": self.canvas.optics_diagnostic() if packet is not None else None}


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


def observe(device, cwd, exe, config, exited_error, *, progress, now=monotonic,
            wait=sleep, timeout=TITLE_TIMEOUT, title_wgc=None, canvas=None,
            paired_start=None, own_child=None, opportunity_clock=None, keyed_event_clock=None,
            first_l_keyed_observation=False, retain_observed_trace=None):
    mode = config["mode"]
    first_l_keyed = keyed_event_clock is not None or first_l_keyed_observation
    if (mode not in ("natural", "predictive", "keyboard") or (mode == "keyboard") != first_l_keyed
            or type(first_l_keyed_observation) is not bool):
        return None, "stock_fixture_unverified"
    if retain_observed_trace is not None and (
            not first_l_keyed_observation or not callable(retain_observed_trace)):
        return None, "canvas_scope_unavailable"
    if first_l_keyed and (not callable(opportunity_clock)
            or (keyed_event_clock is not None if first_l_keyed_observation else not callable(keyed_event_clock))):
        return None, "canvas_scope_unavailable"
    predictive = mode == "predictive"
    if canvas is not None and (title_wgc is not None or predictive):
        return None, "canvas_scope_unavailable"
    if title_wgc is not None and predictive:
        return None, "title_wgc_scope_unavailable"
    if opportunity_clock is not None and (not callable(opportunity_clock) or predictive or canvas is None
                                          or paired_start is None or own_child is None):
        return None, "canvas_scope_unavailable"
    inbox, overflow, detached, dead = Queue(maxsize=2), Event(), Event(), Event()
    start = monotonic_ns()
    session = None
    held_title = None
    award = None
    armed_us = offer_receipt = None
    offer_closed = False
    offer = dispatch = dispatch_once = bound_window = None
    dispatch_lock, closing = Lock(), False
    submission = FirstLSubmission() if first_l_keyed else None
    child = device.spawn([str(exe)], cwd=str(cwd), stdio="pipe")

    def unreadable():
        return overflow.is_set() or detached.is_set()

    def take_key_offer(message, data, now_us):
        nonlocal offer_receipt, offer, dispatch
        with dispatch_lock:
            try:
                value = rhythm.decode_opportunity(message, data, keyed=True, observational=first_l_keyed_observation)
            except (OSError, ValueError, TypeError, OverflowError):
                offer_receipt = "decode_refused"
                return
            sampled = value["sampled_us"]
            if offer_receipt is not None:
                offer_receipt = "duplicate_refused"
                return
            if closing or unreadable() or offer_closed or value["window"] != bound_window:
                offer_receipt = "state_refused"
                return
            if dispatch_once is None or type(armed_us) is not int or not 0 <= armed_us < sampled:
                offer_receipt = "arming_refused"
                return
            if timing_refusal := rhythm.keyed_offer_time_refusal(armed_us, sampled, now_us):
                offer_receipt = timing_refusal
                return
            offer, offer_receipt = value, "delivered_fresh"
            try:
                # The Win32 request returns only a host submission fence.
                dispatch = dispatch_once()
            except (OSError, ValueError, TypeError, OverflowError):
                dispatch = "refused"

    def receipt(message, data):
        nonlocal offer_receipt, offer_closed
        if opportunity_clock is not None:
            payload = message.get("payload") if type(message) is dict else None
            if type(payload) is dict and payload.get("event") == rhythm.OPPORTUNITY_EVENT:
                if first_l_keyed:
                    try:
                        now_us = opportunity_clock()
                    except (OSError, ValueError, TypeError, OverflowError):
                        now_us = None
                    take_key_offer(message, data, now_us)
                    return
                try:
                    now_us = opportunity_clock()
                    sampled = rhythm.decode_opportunity(message, data)
                    if (offer_closed or offer_receipt is not None or armed_us is None
                            or not (type(armed_us) is type(now_us) is int
                                    and 0 <= armed_us < sampled <= now_us < 2**53)):
                        raise ValueError
                    offer_receipt = "delivered_fresh" if now_us - sampled <= 8000 else "stale"
                except (OSError, ValueError, TypeError, OverflowError):
                    offer_receipt = "refused"
                return  # supplemental evidence cannot occupy the verdict inbox
        if canvas is not None and canvas.accept(message, data):
            return
        offer_closed = True
        try:
            inbox.put_nowait((message, data, monotonic_ns() - start))
        except Full:
            overflow.set()

    def disconnected(reason, *_):
        if reason == "process-terminated":
            dead.set()
        detached.set()

    try:
        if own_child is not None and not own_child(child):
            return None, "paired_child_unavailable"
        if title_wgc is not None:
            held_title = title_wgc.hold(child, str(exe))
            if not held_title:
                return None, "title_wgc_image_unverified"
        progress("attach")
        session = device.attach(child)
        session.on("detached", disconnected)
        probe = ui.SCRIPT.with_name("hy_sr_freeplay_probe.js").read_text(encoding="utf-8")
        nav = session.create_script(probe + "\n" + ui.SCRIPT.read_text(encoding="utf-8"))
        native = None
        if title_wgc is None:
            source = rhythm.SCRIPT.read_text(encoding="utf-8")
            if canvas is not None:
                source = canvas_wire.SCRIPT.read_text(encoding="utf-8") + "\n" + source
            native = session.create_script(source)
            native.on("message", receipt)
        nav.load()
        if native is not None:
            native.load()
        # Frida RPC appends the optional binary payload (null for our
        # requests). Supply every positional mode flag so it cannot occupy
        # an omitted JS default. Neither provider changes its mode guards.
        try:
            installed = nav.exports_sync.install(str(exe), config["tag"], predictive,
                                                  paired_start is not None, False, False) is True
        except Exception:
            installed = False
        if not installed:
            return None, ui.install_failure(nav.exports_sync)
        if native is not None and native.exports_sync.install(
                str(exe), config, canvas is not None, opportunity_clock is not None,
                first_l_keyed, first_l_keyed_observation, False) is not True:
            return None, rhythm.install_failure(native.exports_sync)
        progress("wait_title")
        device.resume(child)
        title_deadline = now() + timeout
        play_arm_ns = None
        observer_failure = None
        hover_refusal = "hover_missing"
        hover_rpc_timing = "no_late_receipt"

        def await_target(surface, after, point):
            nonlocal hover_refusal, hover_rpc_timing
            if point is not None:
                hover_refusal = "hover_missing"
                hover_rpc_timing = "no_late_receipt"
                budget = 1.5
            else:
                budget = max(0, title_deadline - now()) if surface == "title" else 12
            deadline = now() + budget
            while not unreadable() and inbox.empty() and now() < deadline:
                row = nav.exports_sync.latest_target()
                if point is not None and surface == "free_play_selector" and now() >= deadline:
                    if (type(row) is dict and row.keys() == {"observation","surface","point","hovered"}
                            and type(row["point"]) is list):
                        late = Target(row["observation"], row["surface"], tuple(row["point"]), row["hovered"])
                        if late.valid_after(surface, after) and late.hovered and late.point == point:
                            hover_rpc_timing = "receipt_after_deadline"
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

        def before_l():
            if closing or unreadable() or offer_closed or offer_receipt != "delivered_fresh":
                return None
            o = offer
            return FirstLWindow(o["window"], o["worker"], o["sampled_us"], o["previous"], o["current"], o["tick"])

        def tap(point, gate):
            # Counts requested pairs, not game actions. Failure stops the route.
            nonlocal play_arm_ns, bound_window
            playing = tap.count == 1
            tap.count += 1
            if playing and paired_start is not None and not paired_start():
                progress("paired_start_unavailable")
                return "paired_start_unavailable"
            refusal = "other"
            hover_admitted = False

            def admit():
                nonlocal play_arm_ns, refusal, hover_admitted, armed_us, dispatch_once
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
                        if opportunity_clock is not None:
                            try:
                                armed_us = opportunity_clock()
                            except (OSError, ValueError, TypeError, OverflowError):
                                pass  # no timing admission on a broken clock
                        if first_l_keyed:
                            try:
                                dispatch_once = owned_first_l_once(child, expected_window=bound_window,
                                    before_press=before_l, qpc_us=opportunity_clock, event_tick=keyed_event_clock,
                                    submission=submission, observational=first_l_keyed_observation)
                            except (OSError, AttributeError, TypeError):
                                pass  # no keyed action without an available owned guard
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
                    include_probe = paired_start is not None and reason == "hover_missing"
                    try:
                        read_evidence = nav.exports_sync.selector_hover_evidence
                        details = read_evidence(True) if include_probe else read_evidence()
                    except Exception:
                        pass  # Supplemental receipt cannot alter input outcome.
                    details = details if type(details) is dict else {}
                    values = []
                    for name, allowed, fallback in SELECTOR_HOVER_BUCKETS:
                        value = details.get(name)
                        values.append(value if type(value) is str and value in allowed else fallback)
                    progress("selector_hover_evidence:" + ":".join(values))
                    if include_probe:
                        progress(selector_hover_probe_phase(details.get("probe"), details.get("hit"),
                                                           hover_rpc_timing))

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
                progress(("observe_first_key_window" if predictive else
                          "wait_first_l_keyed" if first_l_keyed else "wait_first_timeout")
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

        def keyed_failure():
            if dispatch is None:
                return "first_l_opportunity_unavailable"
            if type(dispatch) not in (FirstLDispatch, FirstLObservedDispatch):
                return "first_l_dispatch_refused"
            return "first_l_receipt_unverified"

        keyed_source = keyed_native = "unobserved"
        receipt_stage = None

        def await_perform(_seq):
            nonlocal award, observer_failure, keyed_source, keyed_native, receipt_stage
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
                joined = False
                try:
                    if first_l_keyed:
                        if first_l_keyed_observation:
                            times, clock_relation = rhythm.decode_keyed_observation(
                                message, data, target=row, offer=offer, dispatch=dispatch)
                            joined = True
                        else:
                            award, times = rhythm.decode_keyed(message, data, target=row, offer=offer, dispatch=dispatch)
                        if offer_receipt != "delivered_fresh":
                            raise rhythm.RhythmUnavailable("first_l_receipt_unverified")
                        packet = None
                        if canvas.done.wait(timeout=1):
                            packet = (canvas.packet(keyed_observation_anchors=times) if first_l_keyed_observation
                                      else canvas.packet())
                        anchors = [record for record in packet["records"] if record["kind"] == "anchor"] if packet else []
                        paired_canvas = ([r["name"] for r in anchors] == ["input_received", "judgment", "window_end"]
                                         and (anchors[0]["t_us"], anchors[1]["t_us"]) == times
                                         and anchors[1]["score_delta"] == 35)
                        if foreground_owned_client(child) != bound_window or unreadable():
                            raise rhythm.RhythmUnavailable("first_l_receipt_unverified")
                        if first_l_keyed_observation:
                            motion = "no_canvas"
                            if paired_canvas:
                                try:
                                    trace = validate({k: v for k, v in packet.items() if k != "records"},
                                                     packet["records"])
                                    motion = analyze(trace)["motion"]
                                except TraceError:
                                    pass
                                else:
                                    if retain_observed_trace is not None:
                                        retain_observed_trace(packet)
                                    if motion == "observed_excursion_return" and (phase := rhythm.keyed_hit_phase(message)):
                                        progress(phase)
                            keyed_source, keyed_native = "offered", rhythm.KEYED_OBSERVED[motion]
                            receipt_stage = clock_relation
                            observer_failure = "first_l_receipt_unverified"
                            return False  # No award or strict key receipt, even for real motion.
                        if not paired_canvas:
                            raise rhythm.RhythmUnavailable("first_l_receipt_unverified")
                        return True
                    if predictive:
                        rhythm.decode_key_window(message, data)
                    else:
                        rhythm.decode_message(message, data, target=row, mode="natural",
                                              opportunity=opportunity_clock is not None)
                except rhythm.RhythmUnavailable as error:
                    label = message.get("payload") if type(message) is dict else None
                    if first_l_keyed:
                        keyed_source, keyed_native = rhythm.decode_keyed_terminal(message, data)
                        if keyed_native != "unobserved":
                            label = keyed_native
                        elif first_l_keyed_observation:
                            # The join-specific refusal is emitted only after
                            # the base keyed judgment envelope was validated.
                            if joined:
                                receipt_stage = "post_join_scope_refused"
                            elif isinstance(error, rhythm.ObservationJoinRefused):
                                receipt_stage = error.stage
                            elif error.args == ("first_l_receipt_unverified",):
                                receipt_stage = "judgment_join_refused"
                            else:
                                receipt_stage = "terminal_payload_refused"
                    observer_failure = (label if first_l_keyed and label == "first_l_observer_clock_unavailable"
                                        else keyed_failure() if first_l_keyed else
                                        "perform_not_reached" if label == "phase_unobserved"
                                        else "timeout_unobserved" if label == "trial_unobserved"
                                        else "predictive_input_seen" if predictive and label == "predictive_input_seen"
                                        else "observer_refused")
                    return False
                award = dict(message["payload"]["fields"])
                if canvas is not None:
                    canvas.done.wait(timeout=1)  # drain the bounded post-judgment observation
                if opportunity_clock is not None:
                    award["opportunity"] = rhythm.opportunity_result(award.get("opportunity"), offer_receipt)
                return not unreadable()
            if first_l_keyed:
                observer_failure = keyed_failure()
                if first_l_keyed_observation:
                    receipt_stage = "terminal_not_read"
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
            if first_l_keyed and outcome in ("first_l_opportunity_unavailable", "first_l_dispatch_refused",
                                             "first_l_receipt_unverified", "first_l_observer_clock_unavailable"):
                with dispatch_lock:
                    reason, phase = rhythm.keyed_dispatch(dispatch, submission.state)
                    host_offer = offer_receipt or "no_callback"
                parts = (host_offer, keyed_source, keyed_native, reason, phase)
                if (outcome == "first_l_receipt_unverified" and receipt_stage is not None
                        and parts == ("delivered_fresh", "unobserved", "unobserved", "submitted", "returned_full")):
                    # Native "complete" is set before sending; it is not
                    # evidence of delivery or of a verified host join.
                    if receipt_stage == "terminal_not_read" and progress_state == "complete":
                        receipt_stage = "producer_complete_not_read"
                    parts += (receipt_stage,)
                if (receipt_stage == rhythm.COARSE_OBSERVATION
                        and host_offer == "delivered_fresh" and keyed_source == "offered"
                        and keyed_native in rhythm.KEYED_OBSERVED.values()
                        and (reason, phase) == ("submitted", "returned_full")):
                    parts += (receipt_stage,)
                progress(rhythm.KEYED_ADMISSION_PREFIX + ":".join(parts))
            return None, outcome
        return award, None
    finally:
        if first_l_keyed:
            with dispatch_lock:
                closing = True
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
                    title_wgc.close(held_title)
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


def capture(game, progress, *, predictive=False, canvas=None, canvas_reader=None,
            paired_start=None, own_child=None, first_l_opportunity=False, first_l_keyed=False,
            first_l_keyed_observation=False, retain_observed_trace=None):
    if os.name != "nt" or struct.calcsize("P") != 8:
        return None, "host_unavailable"
    if (type(first_l_keyed_observation) is not bool or (first_l_keyed_observation and not first_l_keyed)
            or (retain_observed_trace is not None
                and (not first_l_keyed_observation or not callable(retain_observed_trace)))):
        return None, "canvas_scope_unavailable"
    title_wgc = None
    opportunity_clock = keyed_event_clock = None
    if first_l_opportunity or first_l_keyed:
        if ((first_l_opportunity and first_l_keyed) or predictive or canvas is None
                or paired_start is None or own_child is None
                or get_clock_info("perf_counter").implementation != "QueryPerformanceCounter()"):
            return None, "canvas_scope_unavailable"
        # CPython 3.12 on Windows converts system QPC directly to ns;
        # monotonic_ns uses a different clock in that Python version.
        opportunity_clock = lambda: perf_counter_ns() // 1000
        if first_l_keyed and not first_l_keyed_observation:
            try:
                keyed_event_clock = first_l_event_clock()
            except FirstLClockUnavailable as error:
                return None, str(error)
    if (paired_start is not None or own_child is not None) and (predictive or canvas is None):
        return None, "canvas_scope_unavailable"
    if canvas_reader is not None and canvas is None:
        return None, "canvas_scope_unavailable"
    if canvas is not None and (predictive or os.environ.get("HY_OBSERVE_TITLE_WGC") == "true"):
        return None, "canvas_scope_unavailable"
    if os.environ.get("HY_OBSERVE_TITLE_WGC") == "true":
        try:
            helper = None if predictive else _protected_title_wgc(os.environ)
            if helper is not None:
                title_wgc = _TitleWgc(helper)
        except (OSError, RuntimeError, ValueError, AttributeError):
            pass
        if title_wgc is None:
            return None, "title_wgc_scope_unavailable"
    try:
        cwd, exe = verified_game(game, adapted=False)
        config = _profile(cwd) if title_wgc is None else {"mode": "natural", "tag": "SR01"}
        if predictive or first_l_keyed:
            config = {**config, "mode": "keyboard" if first_l_keyed else "predictive"}
    except (OSError, ValueError, KeyError):
        return None, "stock_fixture_unverified"
    if canvas_reader is not None:
        try:
            canvas.optics = load_optics(cwd, canvas_reader, keyed_observation=first_l_keyed_observation)
            progress("canvas_references_verified")
        except (OSError, ValueError, AttributeError):
            return None, "canvas_references_unavailable"
    try:
        import frida
        if frida.__version__ != VERSION:
            return None, "provider_unavailable"
        return observe(frida.get_local_device(), cwd, exe, config, frida.ProcessNotFoundError,
                       progress=progress, title_wgc=title_wgc, canvas=canvas,
                       paired_start=paired_start, own_child=own_child,
                       opportunity_clock=opportunity_clock, keyed_event_clock=keyed_event_clock,
                       first_l_keyed_observation=first_l_keyed_observation,
                       retain_observed_trace=retain_observed_trace)
    except ImportError:
        return None, "provider_unavailable"
    except Exception:
        return None, "host_unavailable"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("game", type=Path)
    parser.add_argument("--observe-first-key-window", action="store_true",
                        help="start selector with Space; observe chart eligibility without rhythm keys")
    parser.add_argument("--observe-final-canvas", action="store_true",
                        help="read-only SR01 local canvas, print scalar counts only")
    parser.add_argument("--canvas-reference-reader", type=Path,
                        help="locally built in-process HyPack bridge for original note matching")
    args = parser.parse_args()
    if args.canvas_reference_reader is not None and not args.observe_final_canvas:
        parser.error("canvas reference reader requires --observe-final-canvas")
    canvas = canvas_wire.CanvasCollector() if args.observe_final_canvas else None
    if canvas is not None and args.observe_first_key_window:
        parser.error("final canvas observation is separate from the passive key-window route")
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
        verdict, failure = capture(args.game, progress, canvas=canvas, canvas_reader=args.canvas_reference_reader)
        label = "HY_TITLE_WGC=" if os.environ.get("HY_OBSERVE_TITLE_WGC") == "true" else "HY_RHYTHM_NATURAL="
    print(label + (failure if verdict is None else json.dumps(verdict, separators=(",",":"))), flush=True)
    code = 2 if verdict is None else 0
    if canvas is not None:
        summary = canvas.summary()
        print("HY_FINAL_CANVAS=" + json.dumps(summary, separators=(",", ":")), flush=True)
        if summary["state"] != "complete" or summary["fresh_crops"] == 0:
            code = 2
    if closed and os.name == "nt":
        os._exit(code)
    return code


if __name__ == "__main__":
    sys.exit(main())
