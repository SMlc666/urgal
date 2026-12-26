"""Owned Entis original-led control profile; the common explorer owns traversal."""
from contextlib import contextmanager
from functools import partial
import os
from pathlib import Path
import struct
from threading import Event
from time import monotonic, sleep

from compare import Refused, _stream, accepted_action
from adapters.entis_port import _entis_named_modal_state
from adapters.entis_yosuga_native import FINGERPRINT
from native.windows_yosuga_inline import FRIDA_VERSION, SCRIPT, _verify
from native.windows_game_input import _belongs, _user, foreground_owned_client, tap_owned_client
from native.hy_sr_title_pointer import ClosedOfferWaiter

ADAPTER = "entis_yosuga_controls_v1"
IDENTITY = {"adapter": ADAPTER, "fingerprint": FINGERPRINT}
CONTROL_SCRIPT = Path(__file__).with_name("entis_yosuga_controls.js")
_ACTIONS = frozenset({"config", "continue"})
SIZE = (800, 600)
RPC_SECONDS = 2.0


def _owned_hwnd(pid, window):
    api = _user()
    return _belongs(api, window, pid) and bool(api.IsWindowVisible(window))


def _require(ok, reason="explore_action_receipt"):
    if not ok:
        raise Refused(reason)


def _snapshot(row):
    """Read only the typed, bounded protocol. HWND and geometry stay local."""
    _require(type(row) is dict and row.keys() == {"generation", "hwnd", "state", "offers", "coverage"}
             and type(row["generation"]) is int and 0 < row["generation"] < 2**31
             and type(row["hwnd"]) is int and 0 < row["hwnd"] < 2**32)
    state = _entis_named_modal_state(row["state"])
    _require(type(row["offers"]) is list and len(row["offers"]) <= len(_ACTIONS))
    offers = {}
    for offer in row["offers"]:
        _require(type(offer) is dict and offer.keys() == {"name", "x", "y"}
                 and type(offer["name"]) is str and offer["name"] in _ACTIONS
                 and offer["name"] not in offers
                 and type(offer["x"]) is int and 0 < offer["x"] < SIZE[0]-1
                 and type(offer["y"]) is int and 0 < offer["y"] < SIZE[1]-1)
        offers[offer["name"]] = (offer["x"], offer["y"])
    _require(not offers or state["fields"]["scene"] == "title")
    coverage = row["coverage"]
    _require(type(coverage) is dict and coverage.keys() == {"unmapped_buttons", "unverified_subtrees", "other_leaves"}
             and all(type(n) is int and 0 <= n <= 384 for n in coverage.values())
             and sum(coverage.values()) + len(offers) <= 384)
    return row["generation"], row["hwnd"], state, offers, dict(coverage)


class NativeControls:
    def __init__(self, pid, rpc, failed, *, clock=monotonic, pause=sleep,
                 foreground=foreground_owned_client, owns=_owned_hwnd,
                 tap=tap_owned_client, waiter=None):
        self.pid, self.rpc, self.failed = pid, rpc, failed
        self.clock, self.pause, self.foreground, self.tap = clock, pause, foreground, tap
        self.owns = owns
        self.waiter = waiter if waiter is not None else ClosedOfferWaiter()
        self.header = {"schema": 1, **IDENTITY, "status": "ready"}
        self.actions, self.broken = {}, False
        self.catalog = {}

    def _rpc(self, name, *args, seconds=RPC_SECONDS):
        _require(not self.failed.is_set() and not self.broken and seconds > 0)
        deadline = monotonic() + seconds
        try:
            # Shared mechanics only: the existing Frida host waiter is
            # engine-independent, although its original caller was Hy.
            value = self.waiter.request_call(getattr(self.rpc, name), *args, seconds=seconds)
            _require(monotonic() < deadline and not self.failed.is_set())
            return value
        except Exception:
            # Never retry a late or failed native RPC. Teardown stops the
            # owned child before the pending worker is allowed to reap.
            self.broken = True
            raise Refused("adapter_unavailable") from None

    def _wait(self, name, args, wait, accept):
        until = self.clock() + wait
        while self.clock() < until:
            left = until - self.clock()
            _require(left > 0)
            value = self._rpc(name, *args, seconds=min(RPC_SECONDS, left))
            _require(value != "refused" and self.clock() < until)
            if accept(value):
                return value
            self.pause(.02)
        raise Refused("explore_action_receipt")

    def _view(self, wait):
        row = self._wait("controlssnapshot", (), wait, lambda v: v is not None)
        view = _snapshot(row)
        # Read-only observations remain valid when the independently
        # executing port owns foreground. Still prove exact HWND ownership.
        _require(self.owns(self.pid, view[1]), "explore_view")
        return view

    def initialize(self):
        # Wait for the ordinary launch's exact owned foreground client,
        # without changing focus. Subsequent observations require only
        # window ownership; another process may now own foreground.
        until = self.clock() + 90
        while self.clock() < until:
            _, hwnd, _, _, _ = self._view(until-self.clock())
            if self.foreground(self.pid) == hwnd:
                return
            self.pause(.02)
        raise Refused("explore_view")

    def observe(self):
        gen, hwnd, state, offers, coverage = self._view(3)
        # Unknown counts are not action identities and cannot become queued
        # synthetic actions. Keep only scalar partial catalog observations.
        scene = state["fields"]["modal_kind"] if state["fields"]["scene"] == "front_modal" else "title"
        self.catalog[scene] = {"scene": scene, "known_offers": len(offers), **coverage}
        self.actions = {name: partial(self.act, name, gen, hwnd, point)
                        for name, point in offers.items()}
        return {"state": state, "enabled": sorted(offers), "terminal": False,
                "catalog_complete": False}

    def _permit(self, gen, phase):
        try:
            self._wait("controlsresult", (gen,), 3, lambda v: v == phase)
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
            refused = self.tap(self.pid, size=SIZE, point=point, expected_window=hwnd,
                               recheck=True, uncoalesced_move=True,
                               before_press=lambda: self._permit(gen, "hover"),
                               before_release=lambda: self._permit(gen, "held"))
            _require(refused is None)
            self._wait("controlsresult", (gen,), 45, lambda v: v == "accepted")
            after, _, state, _, _ = self._view(3)
            _require(after != gen)
        except BaseException:
            # No retry after input may have happened. The context owner reaps
            # this one child; subsequent branches start independently.
            self.broken = True
            raise
        yield _stream(self.header, accepted_action(name), state, {"end": True})


@contextmanager
def start_entis_original_controls(profile, game, *, progress=lambda _: None, report_catalog=lambda _: None):
    """Exactly the existing authenticated, suspended-spawn Frida model."""
    _require(profile.get("left") == IDENTITY, "unsupported_fingerprint")
    _require(os.name == "nt" and struct.calcsize("P") == 8, "adapter_unavailable")
    try:
        import frida
        cwd, exe = _verify(game)
    except (ImportError, OSError, ValueError):
        raise Refused("adapter_unavailable") from None
    _require(frida.__version__ == FRIDA_VERSION, "adapter_unavailable")
    failed = Event()
    exited = Event()
    waiter = ClosedOfferWaiter()
    session = None
    pid = None
    original = None
    try:
        device = frida.get_local_device()
        pid = device.spawn([str(exe)], cwd=str(cwd), stdio="pipe")
        session = device.attach(pid)
        def detached(reason, *_):
            if reason == "process-terminated":
                exited.set()
            failed.set()
        session.on("detached", detached)
        script = session.create_script(SCRIPT.read_text(encoding="utf-8") + "\n" +
                                       CONTROL_SCRIPT.read_text(encoding="utf-8"))
        # No guest memory/events/log strings are printed by this adapter.
        script.on("message", lambda *_: failed.set())
        script.load()
        _require(waiter.request_call(script.exports_sync.controlsinstall, str(exe),
                                     seconds=10) is True and not failed.is_set(), "adapter_unavailable")
        device.resume(pid)
        original = NativeControls(pid, script.exports_sync, failed, waiter=waiter)
        original.initialize()
        progress("native_control_ready")
        yield original
    except Refused:
        raise
    except Exception:
        raise Refused("adapter_unavailable") from None
    finally:
        # Same exact PID only. Reaping errors prevent a trusted checkpoint.
        try:
            if pid is not None:
                try:
                    try:
                        if not exited.is_set():
                            device.kill(pid)
                    except frida.ProcessNotFoundError:
                        pass
                except Exception:
                    raise Refused("adapter_unavailable") from None
                finally:
                    try:
                        if session is not None and not session.is_detached:
                            session.detach()
                    except Exception:
                        if not session.is_detached:
                            raise Refused("adapter_unavailable") from None
        finally:
            if not waiter.reap_after_close():
                raise Refused("adapter_unavailable")
        if original is not None:
            report_catalog(list(original.catalog.values()))
