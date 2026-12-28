"""Owned Entis original-led control profile; the common explorer owns traversal."""
from contextlib import contextmanager
from functools import partial
import os
from pathlib import Path
import struct
from threading import Event
from time import monotonic, sleep

from compare import Refused, _stream, accepted_action
from adapters.entis_port import (_entis_named_modal_state, _ENTIS_NAMED_GLYPH_EVENTS,
                                 _ENTIS_NAMED_PATH_EVENTS, _ENTIS_NAMED_PATH_GLYPH_EVENTS,
                                 entis_glyph_rows, entis_modal_button_name, entis_modal_command_event)
from adapters.entis_yosuga_native import FINGERPRINT
from native.windows_yosuga_inline import FRIDA_VERSION, SCRIPT, _verify
from native.windows_game_input import _belongs, _user, foreground_owned_client, tap_owned_client
from native.windows_yosuga_cancel import (navigation_virtual_key, tap_owned_escape,
                                           tap_owned_story_key, tap_owned_navigation_key)
from native.hy_sr_title_pointer import ClosedOfferWaiter, TitleOfferHostDeadline

ADAPTER = "entis_yosuga_controls_v1"
IDENTITY = {"adapter": ADAPTER, "fingerprint": FINGERPRINT}
CONTROL_SCRIPT = Path(__file__).with_name("entis_yosuga_controls.js")
_POINTER_ACTIONS = frozenset({"config", "continue", "new_game"})
_KEY_ACTIONS = {"cancel_request": "front_modal", "advance": "story_wait"}
_ACTIONS = _POINTER_ACTIONS | _KEY_ACTIONS.keys()
SIZE = (800, 600)
RPC_SECONDS = 2.0
_INSTALL_FAILURES = frozenset({
    "module", "module_extent", "module_sites", "message_vtable", "mutex_vtable", "picker_vtable",
    "button_hit_vtable", "button_down_vtable", "button_up_vtable", "message", "mutex",
    "wait_entry", "wait_return", "wait_other_entry",
    "wait_other_return", "post_lock", "hit", "hover", "down", "up", "produce", "callback", "poll",
    "pop", "copyback", "owner_retire", "frame_retire", "tree_attach", "tree_detach", "id_change", "enable_change",
    "unexpected_site", "flush", "cleanup",
})
_ACCEPTED_TIMEOUT_PHASE = {
    "release_allowed": "native_wait_release_entry_timeout",
    "release_open": "native_wait_release_close_timeout",
    "release_closed": "native_wait_command_produce_timeout",
    "produced": "native_wait_command_consume_timeout",
    "consumed": "native_wait_successor_timeout",
    "successor_owner_retired": "native_wait_successor_owner_retired_timeout",
    "successor_title_poll": "native_wait_successor_title_poll_timeout",
    "successor_poll_only": "native_wait_successor_locked_view_timeout",
    "successor_queue_busy": "native_wait_successor_queue_busy_timeout",
    "successor_callback_unverified": "native_wait_successor_callback_unverified_timeout",
    "successor_lineage_unverified": "native_wait_successor_lineage_unverified_timeout",
    "successor_modal_poll_unverified": "native_wait_successor_modal_poll_unverified_timeout",
    "successor_modal_frame_unverified": "native_wait_successor_modal_frame_unverified_timeout",
    "successor_owner_unverified": "native_wait_successor_owner_unverified_timeout",
    "successor_story_unready": "native_wait_successor_story_unready_timeout",
    "successor_story_empty_latch": "native_wait_successor_story_empty_latch_timeout",
    "successor_story_empty_input": "native_wait_successor_story_empty_input_timeout",
    "successor_story_empty_after_output": "native_wait_successor_story_empty_after_output_timeout",
    "successor_story_empty_font_layout": "native_wait_successor_story_empty_font_layout_timeout",
    "successor_story_font_input_empty": "native_wait_successor_story_font_input_empty_timeout",
    "successor_story_font_geometry_limit": "native_wait_successor_story_font_geometry_limit_timeout",
    "successor_story_font_gdi_dc_unavailable": "native_wait_successor_story_font_gdi_dc_unavailable_timeout",
    "successor_story_font_gdi_select_failed": "native_wait_successor_story_font_gdi_select_failed_timeout",
    "successor_story_font_gdi_metrics_failed": "native_wait_successor_story_font_gdi_metrics_failed_timeout",
    "successor_story_font_bitmap_gdi_error": "native_wait_successor_story_font_bitmap_gdi_error_timeout",
    "successor_story_font_bitmap_not_inserted": "native_wait_successor_story_font_bitmap_not_inserted_timeout",
    "successor_story_font_query_nonpositive": "native_wait_successor_story_font_query_nonpositive_timeout",
    "successor_story_empty_after_font_glyphs": "native_wait_successor_story_empty_after_font_glyphs_timeout",
    "successor_story_empty_input_present": "native_wait_successor_story_empty_input_present_timeout",
    "successor_story_glyph_visibility_unverified": "native_wait_successor_story_glyph_visibility_unverified_timeout",
    "successor_story_ready_unwitnessed": "native_wait_successor_story_ready_unwitnessed_timeout",
    "successor_story_output_observer_unavailable": "native_wait_successor_story_output_observer_unavailable_timeout",
    "key_receive_pending": "native_wait_key_receive_timeout",
    "key_release_pending": "native_wait_key_release_timeout",
    "key_predicate_pending": "native_wait_key_predicate_timeout",
    "key_flush_pending": "native_wait_key_flush_timeout",
    "key_wait_retire_pending": "native_wait_key_wait_retire_timeout",
}
NATIVE_CONTROL_PHASES = frozenset({
    "native_verify_begin", "native_verified", "native_provider_begin", "native_provider_ready",
    "native_spawn_begin", "native_spawned", "native_attach_begin", "native_attached",
    "native_script_create", "native_script_load", "native_script_loaded",
    "native_install_begin", "native_install_ready", "native_install_receipt_unverified",
    "native_resume_begin", "native_resumed", "native_wait_view", "native_wait_foreground",
    "native_control_ready", "native_script_error", "native_unexpected_message",
    "native_process_terminated", "native_process_detached", "native_rpc_timeout", "native_rpc_error",
    "native_rpc_retired", "native_wait_snapshot_timeout", "native_wait_hover_timeout",
    "native_wait_held_timeout", "native_wait_accepted_timeout", "native_view_invalid",
    "native_cleanup_begin", "native_cleanup_done",
    "native_cleanup_no_child", "native_cleanup_unavailable",
}) | frozenset("native_install_" + stage for stage in _INSTALL_FAILURES) | frozenset(_ACCEPTED_TIMEOUT_PHASE.values())


def _owned_hwnd(pid, window):
    api = _user()
    return _belongs(api, window, pid) and bool(api.IsWindowVisible(window))


def _require(ok, reason="explore_action_receipt"):
    if not ok:
        raise Refused(reason)


def _snapshot(row):
    """Read only the typed, bounded protocol. HWND and geometry stay local."""
    fields = {"generation", "hwnd", "state", "offers", "coverage"}
    _require(type(row) is dict and row.keys() in (fields, fields | {"glyph_presence"})
             and type(row["generation"]) is int and 0 < row["generation"] < 2**31
             and type(row["hwnd"]) is int and 0 < row["hwnd"] < 2**32)
    state = _entis_named_modal_state(row["state"])
    if "glyph_presence" in row:
        _require(row["glyph_presence"] is not None)
        entis_glyph_rows(state, row["glyph_presence"])
    _require(type(row["offers"]) is list and len(row["offers"]) <= 96)
    offers = {}
    for offer in row["offers"]:
        _require(type(offer) is dict and type(offer.get("name")) is str
                 and (offer["name"] in _ACTIONS or entis_modal_button_name(offer["name"]))
                 and offer["name"] not in offers)
        if offer["name"] in _KEY_ACTIONS:
            scene = _KEY_ACTIONS[offer["name"]]
            _require(offer.keys() == {"name", "key"} and navigation_virtual_key(offer["key"]) is not None
                     and state["fields"]["scene"] == scene)
            offers[offer["name"]] = offer["key"]
        else:
            _require(offer.keys() == {"name", "x", "y"} and
                     ((offer["name"] in _POINTER_ACTIONS and state["fields"]["scene"] == "title") or
                      (entis_modal_button_name(offer["name"]) and state["fields"]["scene"] == "front_modal"))
                     and type(offer["x"]) is int and 0 < offer["x"] < SIZE[0]-1
                     and type(offer["y"]) is int and 0 < offer["y"] < SIZE[1]-1)
            offers[offer["name"]] = (offer["x"], offer["y"])
    coverage = row["coverage"]
    _require(type(coverage) is dict and coverage.keys() == {"unmapped_buttons", "unverified_subtrees", "other_leaves"}
             and all(type(n) is int and 0 <= n <= 384 for n in coverage.values())
             and sum(coverage.values()) + sum(type(value) is tuple for value in offers.values()) <= 384)
    return row["generation"], row["hwnd"], state, offers, dict(coverage)


class NativeControls:
    def __init__(self, pid, rpc, failed, *, clock=monotonic, pause=sleep,
                 foreground=foreground_owned_client, owns=_owned_hwnd,
                 tap=tap_owned_client, escape=tap_owned_escape, story_key=tap_owned_story_key,
                 navigation_key=tap_owned_navigation_key, waiter=None, progress=lambda _: None,
                 glyph_domain=False, path_identity=False):
        self.pid, self.rpc, self.failed = pid, rpc, failed
        self.clock, self.pause, self.foreground, self.tap = clock, pause, foreground, tap
        self.owns, self.progress, self.escape, self.story_key = owns, progress, escape, story_key
        self.navigation_key = navigation_key
        self.waiter = waiter if waiter is not None else ClosedOfferWaiter()
        self.header = {"schema": 1, **IDENTITY, "status": "ready"}
        self.actions, self.broken = {}, False
        self.catalog = {}
        self.glyph_domain, self.glyph_presence = glyph_domain, None
        self.path_identity = path_identity

    def _rpc(self, name, *args, seconds=RPC_SECONDS):
        if self.failed.is_set() or self.broken or seconds <= 0:
            self.progress("native_rpc_retired")
            raise Refused("adapter_unavailable")
        deadline = monotonic() + seconds
        try:
            # Shared mechanics only: the existing Frida host waiter is
            # engine-independent, although its original caller was Hy.
            value = self.waiter.request_call(getattr(self.rpc, name), *args, seconds=seconds)
            _require(monotonic() < deadline and not self.failed.is_set())
            return value
        except TitleOfferHostDeadline:
            self.broken = True
            self.progress("native_rpc_timeout")
            raise Refused("adapter_unavailable") from None
        except Exception:
            self.progress("native_rpc_error")
            # Never retry a late or failed native RPC. Teardown stops the
            # owned child before the pending worker is allowed to reap.
            self.broken = True
            raise Refused("adapter_unavailable") from None

    def _wait(self, name, args, wait, accept, timeout_phase):
        until = self.clock() + wait
        value = None
        while self.clock() < until:
            left = until - self.clock()
            _require(left > 0)
            value = self._rpc(name, *args, seconds=min(RPC_SECONDS, left))
            _require(value != "refused")
            if self.clock() >= until:
                break
            if accept(value):
                return value
            self.pause(.02)
        # Only the existing finite progress return can specialize an
        # accepted timeout. Never export an arbitrary provider value.
        self.progress(timeout_phase(value) if callable(timeout_phase) else timeout_phase)
        raise Refused("explore_action_receipt")

    def _view(self, wait):
        row = self._wait("controlssnapshot", (), wait, lambda v: v is not None,
                         "native_wait_snapshot_timeout")
        try:
            view = _snapshot(row)
            # Read-only observations remain valid when the independently
            # executing port owns foreground. Still prove exact HWND ownership.
            _require(self.owns(self.pid, view[1]), "explore_view")
            self.glyph_presence = row.get("glyph_presence")
            return view
        except Exception:
            self.progress("native_view_invalid")
            raise Refused("explore_view") from None

    def initialize(self):
        # Wait for the ordinary launch's exact owned foreground client,
        # without changing focus. Subsequent observations require only
        # window ownership; another process may now own foreground.
        until = self.clock() + 90
        while self.clock() < until:
            _, hwnd, _, _, _ = self._view(until-self.clock())
            if self.foreground(self.pid) == hwnd:
                return
            self.progress("native_wait_foreground")
            self.pause(.02)
        raise Refused("explore_view")

    def observe(self):
        gen, hwnd, state, offers, coverage = self._view(3)
        # Unknown counts are not action identities and cannot become queued
        # synthetic actions. Keep only scalar partial catalog observations.
        scene = state["fields"]["modal_kind"] if state["fields"]["scene"] == "front_modal" else state["fields"]["scene"]
        self.catalog[scene] = {"scene": scene, "known_offers": len(offers), **coverage}
        self.actions = {name: partial(self.act, name, gen, hwnd, point)
                        for name, point in offers.items()}
        return {"state": state, "enabled": sorted(offers), "terminal": False,
                "catalog_complete": False}

    def _permit(self, gen, phase):
        try:
            self._wait("controlsresult", (gen,), 3, lambda v: v == phase,
                       "native_wait_hover_timeout" if phase == "hover" else "native_wait_held_timeout")
            return self._rpc("controlspermit", gen, phase) is True
        except Refused:
            return False

    @contextmanager
    def act(self, name, gen, hwnd, point):
        # Callback retained by the common explorer is a lease, not an alias
        # that can suddenly dispatch a newer owner or later occurrence.
        now, window, _, offers, _ = self._view(3)
        _require((now, window, offers.get(name)) == (gen, hwnd, point), "explore_action_receipt")
        _require(self.foreground(self.pid) == hwnd, "explore_action_receipt")
        _require(self._rpc("controlsbegin", gen, name, hwnd) is True)
        try:
            if point == "escape":
                refused = self.escape(self.pid, window=hwnd, check_unheld=True,
                                      before_press=lambda: self._rpc("controlskeypermit", gen) is True)
            elif point in ("enter", "space"):
                refused = self.story_key(self.pid, window=hwnd, key=point,
                                         before_press=lambda: self._rpc("controlskeypermit", gen) is True)
            elif type(point) is str:
                refused = self.navigation_key(self.pid, window=hwnd, key=point,
                                              before_press=lambda: self._rpc("controlskeypermit", gen) is True)
            else:
                refused = self.tap(self.pid, size=SIZE, point=point, expected_window=hwnd,
                                   recheck=True, uncoalesced_move=True,
                                   before_press=lambda: self._permit(gen, "hover"),
                                   before_release=lambda: self._permit(gen, "held"))
            _require(refused is None)
            self._wait("controlsresult", (gen,), 45, lambda v: v == "accepted",
                       lambda v: _ACCEPTED_TIMEOUT_PHASE.get(v, "native_wait_accepted_timeout")
                       if type(v) is str else "native_wait_accepted_timeout")
            after, _, state, _, _ = self._view(3)
            _require(after != gen)
            events = (entis_modal_command_event(self._rpc("controlscommand", gen, after), name,
                                                path_identity=self.path_identity),) \
                if entis_modal_button_name(name) else ()
        except BaseException:
            # No retry after input may have happened. The context owner reaps
            # this one child; subsequent branches start independently.
            self.broken = True
            raise
        glyph = entis_glyph_rows(state, self.glyph_presence) if self.glyph_domain else ()
        yield _stream(self.header, accepted_action(name), *glyph, *events, state, {"end": True})


@contextmanager
def start_entis_original_controls(profile, game, *, progress=lambda _: None, report_catalog=lambda _: None):
    """Exactly the existing authenticated, suspended-spawn Frida model."""
    progress("native_verify_begin")
    _require(profile.get("left") == IDENTITY, "unsupported_fingerprint")
    events = profile.get("events")
    path_identity = events in (_ENTIS_NAMED_PATH_EVENTS, _ENTIS_NAMED_PATH_GLYPH_EVENTS)
    glyph_domain = events in (_ENTIS_NAMED_GLYPH_EVENTS, _ENTIS_NAMED_PATH_GLYPH_EVENTS)
    _require(os.name == "nt" and struct.calcsize("P") == 8, "adapter_unavailable")
    try:
        import frida
        cwd, exe = _verify(game)
    except (ImportError, OSError, ValueError):
        raise Refused("adapter_unavailable") from None
    _require(frida.__version__ == FRIDA_VERSION, "adapter_unavailable")
    progress("native_verified")
    failed = Event()
    exited = Event()
    waiter = ClosedOfferWaiter()
    session = None
    pid = None
    original = None
    try:
        progress("native_provider_begin")
        device = frida.get_local_device()
        progress("native_provider_ready")
        progress("native_spawn_begin")
        pid = device.spawn([str(exe)], cwd=str(cwd), stdio="pipe")
        progress("native_spawned")
        progress("native_attach_begin")
        session = device.attach(pid)
        progress("native_attached")

        def detached(reason, *_):
            if reason == "process-terminated":
                exited.set()
                progress("native_process_terminated")
            else:
                progress("native_process_detached")
            failed.set()
        session.on("detached", detached)
        progress("native_script_create")
        script = session.create_script(SCRIPT.read_text(encoding="utf-8") + "\n" +
                                       CONTROL_SCRIPT.read_text(encoding="utf-8"))
        # Frida's Python RPC dispatch handles its own internal replies
        # before the registered message handler. Never expose error strings.
        def script_message(message, _data):
            progress("native_script_error" if type(message) is dict and message.get("type") == "error"
                     else "native_unexpected_message")
            failed.set()
        script.on("message", script_message)
        progress("native_script_load")
        script.load()
        progress("native_script_loaded")
        _require(not failed.is_set(), "adapter_unavailable")
        progress("native_install_begin")
        try:
            install_options = (glyph_domain, True) if path_identity else (True,) if glyph_domain else ()
            installed = waiter.request_call(script.exports_sync.controlsinstall, str(exe), *install_options, seconds=10)
        except TitleOfferHostDeadline:
            progress("native_rpc_timeout")
            raise Refused("adapter_unavailable") from None
        except Exception:
            progress("native_rpc_error")
            raise Refused("adapter_unavailable") from None
        if installed != "ready":
            stage = installed.removeprefix("refused:") if type(installed) is str and installed.startswith("refused:") else ""
            progress("native_install_" + stage if stage in _INSTALL_FAILURES
                     else "native_install_receipt_unverified")
            raise Refused("adapter_unavailable")
        _require(not failed.is_set(), "adapter_unavailable")
        progress("native_install_ready")
        progress("native_resume_begin")
        device.resume(pid)
        progress("native_resumed")
        original = NativeControls(pid, script.exports_sync, failed, waiter=waiter, progress=progress,
                                  glyph_domain=glyph_domain, path_identity=path_identity)
        progress("native_wait_view")
        original.initialize()
        progress("native_control_ready")
        yield original
    except Refused:
        raise
    except Exception:
        raise Refused("adapter_unavailable") from None
    finally:
        # Same exact PID only. Reaping errors prevent a trusted checkpoint.
        progress("native_cleanup_begin")
        try:
            if pid is not None:
                try:
                    try:
                        if not exited.is_set():
                            device.kill(pid)
                    except frida.ProcessNotFoundError:
                        pass
                except Exception:
                    progress("native_cleanup_unavailable")
                    raise Refused("adapter_unavailable") from None
                finally:
                    try:
                        if session is not None and not session.is_detached:
                            session.detach()
                    except Exception:
                        if not session.is_detached:
                            progress("native_cleanup_unavailable")
                            raise Refused("adapter_unavailable") from None
        finally:
            if not waiter.reap_after_close():
                progress("native_cleanup_unavailable")
                raise Refused("adapter_unavailable")
        progress("native_cleanup_done" if pid is not None else "native_cleanup_no_child")
        if original is not None:
            report_catalog(list(original.catalog.values()))
