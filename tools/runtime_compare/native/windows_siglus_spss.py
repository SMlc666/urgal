"""Owned exact-build original Siglus semantic adapter for the common explorer.

Normal Popen of the previously admitted installed executable, no suspended
startup, key/resource recovery, guest calls or game-content capture. Only
ordinary Enter with a joined native window-message lease is actionable.
"""
from contextlib import contextmanager
from functools import partial
import ctypes as C
import hashlib
import os
from pathlib import Path
import secrets
import subprocess
from tempfile import TemporaryDirectory
from threading import Event
from time import monotonic, sleep

from compare import MAX_ENABLED, Refused, _stream, accepted_action, scene_state
from native.hy_sr_title_pointer import ClosedOfferWaiter, TitleOfferHostDeadline
from native.normal_launch_bridge import _ENV, _already_owned_job, _physical, _read_only_image, _image_identity
from native.siglus_normal_launch import WindowsMetadata, _image
from native.siglus_proc1_contract import read_scheduler_source, valid_source
from native.windows_game_input import DWORD, _Rect, _user, foreground_owned_client, press_owned_siglus_enter
from native.windows_yosuga_inline import FRIDA_VERSION
from owned_explorer_pipe import _isolated_env

EXE_SHA256 = "0d67787ca9abbadbdd8133a2e991e8d7f68d52d0311faa2ac2454cb4ceda8208"
EXE_BYTES = 9_033_216
SIGLUS_ORIGINAL_IDENTITY = {"adapter": "siglus_spss_native_owned", "fingerprint": "sha256:" + EXE_SHA256}
SIGLUS_ORIGINAL_EVENTS = {"scene.ready": {"fields": {"scene": "str"}},
                          "action.accepted": {"fields": {"name": "str"}}}
SCRIPT = Path(__file__).with_name("siglus_spss_wait.js")
PROC1_SCRIPT = Path(__file__).with_name("siglus_proc1_source.js")
SCOPES = frozenset(("hard_decide", "message_key_wait", "native_selbtn"))
_MAX_SERIAL = 2**53 - 1
_RPC_SECONDS = 2.0
_PROC_TYPES = {"hard_decide": 19, "message_key_wait": 26, "native_selbtn": 15}
_PROC_ORIGINS = frozenset(("known", "unmapped", "unwitnessed"))


def _require(ok, reason="explore_view"):
    if not ok:
        raise Refused(reason)


def _int(value, lower=0, upper=_MAX_SERIAL):
    return type(value) is int and lower <= value <= upper


def _keys(value, *names):
    return type(value) is dict and value.keys() == set(names)


def _snapshot(packet):
    """Closed numeric source wire; no pointer, text, or raw frame can enter traces."""
    _require(_keys(packet, "view", "visit", "enter_gate", "native_proc", "native_proc1") and _int(packet["visit"]))
    v = packet["view"]
    _require(_keys(v, "schema", "scope", "generation", "native_receipt",
                   "native_enter_ready", "native_selection", "native_frame")
             and type(v["schema"]) is int and v["schema"] == 1
             and type(v["scope"]) is str and v["scope"] in SCOPES | {"unobserved"}
             and _int(v["generation"]) and type(v["native_enter_ready"]) is bool)
    scope, gen, visit = v["scope"], v["generation"], packet["visit"]
    _require((scope == "unobserved" and gen == visit == 0 and not v["native_enter_ready"])
             or (scope in SCOPES and gen > 0 and visit > 0))
    _require(not v["native_enter_ready"] or scope in ("hard_decide", "message_key_wait"))
    receipt = v["native_receipt"]
    if receipt is not None:
        _require(type(receipt) is dict)
        attr = receipt.get("attribution")
        tagged = attr == "host_tagged_window_pair"
        _require(_keys(receipt, "scene", "generation", "source", "attribution",
                       *(("attempt",) if tagged else ()))
                 and type(attr) is str and attr in ("native_stock_only", "native_window_pair",
                                                     "host_tagged_window_pair")
                 and type(receipt["scene"]) is str and receipt["scene"] in ("hard_decide", "message_key_wait")
                 and _int(receipt["generation"], 1)
                 and type(receipt["source"]) is str and receipt["source"] in ("enter", "primary_pointer")
                 and (receipt["source"] == "enter" or receipt["scene"] == "hard_decide" and attr == "native_stock_only")
                 and (not tagged or _int(receipt["attempt"], 1)))
        _require(gen == 0 or receipt["generation"] < gen)
    selector = v["native_selection"]
    if selector is not None:
        _require(scope == "native_selbtn" and _keys(selector, "generation", "candidate_mask",
                 "hit_checked_mask", "actual_hit_slot", "unmapped_slot_count", "catalog_complete", "candidates")
                 and _int(selector["generation"], 1) and selector["generation"] == gen
                 and _int(selector["candidate_mask"], 0, 0xffff)
                 and _int(selector["hit_checked_mask"], 0, 0xffff)
                 and not selector["hit_checked_mask"] & ~selector["candidate_mask"]
                 and _int(selector["unmapped_slot_count"], 0, 256)
                 and selector["catalog_complete"] is False)
        slot = selector["actual_hit_slot"]
        _require(slot is None or (_int(slot, 0, 15) and bool(selector["hit_checked_mask"] & (1 << slot))))
        candidates = selector["candidates"]
        _require(type(candidates) is list and len(candidates) <= 16 and
                 len(candidates) + selector["unmapped_slot_count"] <= 256)
        mask, prior = 0, -1
        for candidate in candidates:
            _require(_keys(candidate, "slot", "rect", "hit_mode") and _int(candidate["slot"], 0, 15)
                     and candidate["slot"] > prior and type(candidate["hit_mode"]) is str
                     and candidate["hit_mode"] in ("rect", "native_complex", "unavailable"))
            prior = candidate["slot"]
            mask |= 1 << prior
            rect = candidate["rect"]
            _require((rect is None and candidate["hit_mode"] == "unavailable") or
                     (type(rect) is list and len(rect) == 4 and all(_int(x, 0, 8192) for x in rect)
                      and rect[0] < rect[2] and rect[1] < rect[3] and candidate["hit_mode"] != "unavailable"))
        _require(mask == selector["candidate_mask"])
    frame = v["native_frame"]
    if frame is not None:
        _require(_keys(frame, "sequence", "layer", "scope", "presentation")
                 and _int(frame["sequence"], 1) and frame["layer"] == "gpu_backbuffer_composite"
                 and frame["scope"] == "scaled_final_composite" and frame["presentation"] == "unobserved")
    gate = packet["enter_gate"]
    _require(gate is None or (v["native_enter_ready"] and _keys(gate, "hwnd", "thread")
                              and _int(gate["hwnd"], 1, 0xffffffff) and _int(gate["thread"], 1, 0xffffffff)))
    proc = packet["native_proc"]
    if proc is not None:
        type_one = type(proc) is dict and type(proc.get("type")) is int and proc["type"] == 1
        type20 = type(proc) is dict and "type20_poll" in proc
        optional = ("source_epoch",) if type_one else ("type20_poll",) if type20 else ()
        _require(_keys(proc, "type", "visit", "origin", "generation", *optional) and _int(proc["type"], 0, 0x34)
                 and _int(proc["visit"], 1) and type(proc["origin"]) is str and proc["origin"] in _PROC_ORIGINS
                 and _int(proc["generation"]) and (proc["generation"] == 0 or proc["origin"] == "known"
                                                   and proc["type"] in _PROC_TYPES.values())
                 and (not type_one or _int(proc["source_epoch"], 1))
                 and (not type20 or scope == "unobserved" and proc["type"] == 20
                      and proc["origin"] == "unmapped" and proc["generation"] == 0
                      and type(proc["type20_poll"]) is str
                      and proc["type20_poll"] == "ordinary_decide_poll"))
    # This extra source observation must never gate an independently
    # proved portable scope. When present, it must agree exactly.
    if scope in SCOPES and proc is not None:
        _require(proc["type"] == _PROC_TYPES[scope] and proc["visit"] == visit
                 and proc["origin"] == "known" and proc["generation"] == gen)
    source = packet["native_proc1"]
    _require(source is None or (proc is not None and proc["type"] == 1
                                and scope == "unobserved" and valid_source(source)))
    return v, visit, gate, proc, source


def _client(pid):
    """Physical live owned foreground geometry, not any fixed layout."""
    u = _user()
    window = foreground_owned_client(pid, api=u)
    rect = _Rect()
    if not window or not u.IsWindowVisible(window) or not u.GetClientRect(window, C.byref(rect)):
        return None
    if (rect.left, rect.top) != (0, 0) or not (0 < rect.right <= 8192 and 0 < rect.bottom <= 8192):
        return None
    actual_pid = DWORD()
    thread = u.GetWindowThreadProcessId(window, C.byref(actual_pid))
    if not thread or not 0 < int(window) < 2**32 or actual_pid.value != pid:
        return None
    return int(window), (int(rect.right), int(rect.bottom)), int(thread)


def _tags():
    a, b = secrets.randbits(31) + 1, secrets.randbits(31) + 1
    while b == a:
        b = secrets.randbits(31) + 1
    return a, b


class SiglusOriginal:
    """One retained exact process, original generations never portable."""

    def __init__(self, pid, rpc, alive, failed, *, waiter=None, client=_client,
                 press=press_owned_siglus_enter, tags=_tags, clock=monotonic,
                 pause=sleep, progress=lambda _: None):
        self.pid, self.rpc, self.alive, self.failed = pid, rpc, alive, failed
        self.waiter = waiter if waiter is not None else ClosedOfferWaiter()
        self.client, self.press, self.tags = client, press, tags
        self.clock, self.pause, self.progress = clock, pause, progress
        self.header = {"schema": 1, **SIGLUS_ORIGINAL_IDENTITY, "status": "ready"}
        self.actions = {}
        self.expected = None
        self._ready_attempted = False
        self._proc_prior = None
        self._proc1_epoch = 0
        self.broken = self.closed = False
        self.summary = {"scope": "unobserved", "scope_settled": False, "enter_ready": False, "candidate_count": 0,
                        "unmapped_slot_count": 0, "hover_observed": False,
                        "gpu_composite_observed": False, "host_enter_available": False, "host_actions": 0,
                        "native_proc": None, "native_proc1": None}

    def _rpc(self, name, *args, seconds=_RPC_SECONDS):
        if self.broken or self.failed.is_set() or not self.alive() or seconds <= 0:
            self.broken = True
            raise Refused("adapter_unavailable")
        try:
            value = self.waiter.request_call(getattr(self.rpc, name), *args, seconds=seconds)
            _require(self.alive() and not self.failed.is_set(), "adapter_unavailable")
            return value
        except TitleOfferHostDeadline:
            self.progress("siglus_native_rpc_timeout")
        except Exception:
            self.progress("siglus_native_rpc_error")
        self.broken = True
        raise Refused("adapter_unavailable") from None

    def _read(self, seconds):
        try:
            v, visit, gate, proc, source = _snapshot(self._rpc("live_sample", seconds=min(seconds, _RPC_SECONDS)))
            self._observe_proc(proc, source)
        except Refused:
            self.broken = True
            raise
        self.summary["host_enter_available"] = gate is not None
        if v["scope"] in SCOPES:
            self.summary["scope_settled"] = self._identity(v) == self.expected
            self.summary["scope"] = v["scope"]
            self.summary["enter_ready"] = v["native_enter_ready"]
            s = v["native_selection"]
            self.summary["candidate_count"] = s["candidate_mask"].bit_count() if s is not None else 0
            self.summary["unmapped_slot_count"] = s["unmapped_slot_count"] if s is not None else 0
            self.summary["hover_observed"] = s is not None and s["actual_hit_slot"] is not None
        else:
            self.summary["scope_settled"] = False
            self.summary["enter_ready"] = False
        if v["native_frame"] is not None:
            self.summary["gpu_composite_observed"] = True
        return v, visit, gate

    def _observe_proc(self, proc, source):
        # Keep the source receipt tied to its actual historical closed
        # native visit, never to a newer static sample/portable action.
        # The source epoch is local identity only; it is not a game
        # generation and does not enter the public scalar or action key.
        if proc is None:
            return
        epoch = proc["source_epoch"] if proc["type"] == 1 else 0
        type20 = proc.get("type20_poll")
        key = proc["type"], proc["origin"], proc["generation"], epoch
        prior = self._proc_prior
        if epoch:
            _require(epoch >= self._proc1_epoch and
                     (epoch > self._proc1_epoch or prior is not None and key == prior[0]))
            self._proc1_epoch = epoch
        if prior is not None:
            _require(proc["visit"] > prior[1] or
                     proc["visit"] == prior[1] and key == prior[0] and
                     source == prior[2] and type20 == prior[3])
            # This narrower consumer proof only describes the current
            # closed visit. A later visit cannot inherit it by raw enum.
            if proc["visit"] > prior[1]:
                self.summary.pop("native_proc20", None)
            if key != prior[0]:
                # An observed lifecycle change invalidates historical
                # source evidence, even for the same unwitnessed raw type.
                self.summary["native_proc1"] = None
            elif proc["visit"] > prior[1]:
                self.summary["native_proc"] = {"type": key[0], "origin": key[1],
                                               "generation_observed": key[2] > 0}
                if type20 is not None:
                    self.summary["native_proc20"] = type20
                if key[0] != 1:
                    self.summary["native_proc1"] = None
                else:
                    old = self.summary["native_proc1"]
                    actual = None
                    conflict = {"load": 0, "branch": 0, "handler": 0, "site": 0,
                                "target": 0, "reason": "conflict", "hit": False}
                    for row in (old, prior[2], source):
                        if row is None:
                            continue
                        if row["reason"] == "conflict":
                            actual = conflict
                        elif row["hit"]:
                            if actual is None:
                                actual = dict(row)
                            elif actual != row:
                                actual = conflict
                    if actual is not None:
                        self.summary["native_proc1"] = actual
                    elif source is not None:
                        self.summary["native_proc1"] = dict(source)
        self._proc_prior = key, proc["visit"], None if source is None else dict(source), type20

    @staticmethod
    def _identity(v):
        return v["scope"], v["generation"]

    def initialize(self, seconds=75):
        """Require two different closed native scheduler visits of the same live scope."""
        deadline, prior = self.clock() + seconds, None
        while self.clock() < deadline:
            v, visit, _ = self._read(deadline - self.clock())
            if v["scope"] in SCOPES:
                key = self._identity(v)
                if prior is not None and prior[0] == key and visit > prior[1]:
                    self.expected = key
                    self.summary["scope_settled"] = True
                    self.progress("siglus_native_scope_ready")
                    return
                prior = key, visit
            self.pause(.02)
        self.progress("siglus_native_scope_unobserved")
        raise Refused("adapter_unavailable")

    def owned_live(self):
        # The exact retained Popen creation/image identity, not a window
        # title, native scope or Frida readiness. An owned process may
        # legitimately be alive before its first admissible native wait.
        try:
            return not self.closed and self.alive() is True
        except (OSError, ValueError):
            return False

    def prepare_ready(self):
        """One independently bounded initial native-scope admission."""
        if self.expected is not None:
            _require(not self.broken and self.owned_live(), "adapter_unavailable")
            return
        _require(not self._ready_attempted and self.owned_live(), "adapter_unavailable")
        self._ready_attempted = True
        try:
            self.initialize()
        except BaseException:
            self.broken = True
            raise

    def _current(self, seconds=3):
        deadline = self.clock() + seconds
        while self.clock() < deadline:
            v, _, gate = self._read(deadline - self.clock())
            if v["scope"] in SCOPES:
                # A spontaneous new generation is not an accepted explorer
                # action even when the portable scene name did not change.
                _require(self._identity(v) == self.expected, "explore_view")
                return v, gate
            self.pause(.02)
        raise Refused("explore_view")

    def observe(self):
        _require(self.expected is not None and not self.broken, "adapter_unavailable")
        v, gate = self._current()
        self.actions = {}
        if v["native_enter_ready"] and self._owned_gate(gate) is not None:
            self.actions["advance_key"] = partial(self.act, self.expected)
        enabled = list(self.actions)
        selection = v["native_selection"]
        if selection is not None:
            # Keep closed native candidates visible to the shared explorer
            # as unsupported, never in the callable registry. Only current
            # validated slots identify a candidate. Beyond those slots the
            # native wire attests a bounded count, not an identity.
            enabled.extend(f"siglus_unbound_selector_slot_{row['slot']}"
                           for row in selection["candidates"])
            remaining = MAX_ENABLED - len(enabled)
            enabled.extend(f"siglus_unbound_selector_overflow_{i}"
                           for i in range(min(remaining, selection["unmapped_slot_count"])))
        return {"state": scene_state(v["scope"]), "enabled": sorted(enabled),
                "terminal": False, "catalog_complete": False}

    def _owned_gate(self, gate):
        if gate is None:
            return None
        foreground = self.client(self.pid)
        return foreground if foreground is not None and (foreground[0], foreground[2]) == (
            gate["hwnd"], gate["thread"]) else None

    @contextmanager
    def act(self, expected):
        _require(not self.broken and expected == self.expected, "explore_action_receipt")
        v, native_gate = self._current()
        _require(v["native_enter_ready"], "explore_action_receipt")
        foreground = self._owned_gate(native_gate)
        _require(foreground is not None, "explore_action_receipt")
        hwnd, size, thread = foreground
        tags, attempt = self.tags(), None

        def gate():
            nonlocal attempt
            row = self._rpc("arm_enter", expected[1], hwnd, *tags)
            if (not _keys(row, "attempt", "hwnd", "thread")
                    or not _int(row["attempt"], 1) or not _int(row["thread"], 1, 0xffffffff)
                    or type(row["hwnd"]) is not int or row["hwnd"] != hwnd or row["thread"] != thread):
                return None
            attempt = row["attempt"]
            return hwnd, row["thread"]

        # One native source-bound host insertion only. A partially accepted
        # OS pair or loss of focus is never retried or credited.
        try:
            result = self.press(self.pid, expected_window=hwnd, before_press=gate, size=size, tags=tags)
            _require(result is None and attempt is not None, "explore_action_receipt")
            deadline, tagged, prior = self.clock() + 20, False, None
            while self.clock() < deadline:
                after, visit, _ = self._read(deadline - self.clock())
                receipt = after["native_receipt"]
                if receipt is not None and receipt["generation"] >= expected[1]:
                    _require(receipt["generation"] == expected[1] and
                             receipt["scene"] == expected[0] and receipt["source"] == "enter" and
                             receipt["attribution"] == "host_tagged_window_pair" and
                             receipt.get("attempt") == attempt, "explore_action_receipt")
                    tagged = True
                if after["scope"] in SCOPES and after["generation"] > expected[1]:
                    _require(tagged, "explore_action_receipt")
                    key = self._identity(after)
                    if prior is not None:
                        _require(prior[0] == key, "explore_settlement")
                        if visit > prior[1]:
                            self.expected = key
                            self.summary["scope_settled"] = True
                            self.summary["host_actions"] += 1
                            break
                    prior = key, visit
                elif prior is not None and after["scope"] in SCOPES:
                    raise Refused("explore_settlement")
                self.pause(.02)
            else:
                raise Refused("explore_action_receipt")
        except BaseException:
            self.broken = True
            raise
        yield _stream(self.header, accepted_action("advance_key"),
                      scene_state(self.expected[0]), {"end": True})

    def verify_retained_close(self):
        _require(self.closed, "explore_action_receipt")
        return True


@contextmanager
def start_siglus_original(profile, target, pin, *, job, progress=lambda _: None,
                          report_native=lambda _: None, defer_initialize=False):
    """Use the existing owner-admitted ordinary Windows Job launch boundary.

    The paired worker has already been assigned to its non-breakaway Job;
    so both its normal original Popen and ordinary Godot child inherit it.
    """
    _require(type(defer_initialize) is bool, "adapter_unavailable")
    _require(type(profile) is dict and profile.get("left") == SIGLUS_ORIGINAL_IDENTITY and pin == EXE_SHA256
             and profile.get("events") == SIGLUS_ORIGINAL_EVENTS, "unsupported_fingerprint")
    _require(_already_owned_job(job), "adapter_unavailable")
    try:
        import frida
        target = _physical(target)
        _require(frida.__version__ == FRIDA_VERSION and target.stat().st_size == EXE_BYTES and
                 tuple(p.casefold() for p in target.parts[-4:]) ==
                 ("startdata", "gamedata", "data", "siglusengine.exe"), "unsupported_fingerprint")
    except (ImportError, OSError, ValueError):
        raise Refused("adapter_unavailable") from None
    owner, cleanup_verified = None, False
    temp = TemporaryDirectory(prefix="urgal-siglus-original-")
    try:
        # Reuse the ordinary child environment filtering and isolated home,
        # while preserving the already admitted system/runtime variables.
        env = {k:v for k,v in os.environ.items() if k.upper() in _ENV}
        env.update(_isolated_env(temp.name))
        home = Path(env["USERPROFILE"])
        env["HOMEDRIVE"], env["HOMEPATH"] = home.drive, str(home)[len(home.drive):]
        with _read_only_image(target) as image:
            before = _image_identity(target, image)
            _require(hashlib.file_digest(image, "sha256").hexdigest() == pin and
                     _image_identity(target, image) == before and _already_owned_job(job),
                     "unsupported_fingerprint")
            scheduler_source = read_scheduler_source(image, EXE_BYTES)
            _require(_image_identity(target, image) == before, "unsupported_fingerprint")
            source = WindowsMetadata()
            device = frida.get_local_device()
            progress("siglus_native_spawn")
            process = subprocess.Popen([str(target)], cwd=target.parent, env=env,
                                       stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                       stderr=subprocess.DEVNULL, close_fds=True)
            waiter, failed, session = ClosedOfferWaiter(), Event(), None
            reaped = False
            try:
                deadline, identity = monotonic() + 5, None
                while process.poll() is None and monotonic() < deadline:
                    current = source.identity(process.pid)
                    if current is not None and current.image == _image(target) and source.parents().get(process.pid) == os.getpid():
                        identity = current
                        break
                    sleep(.02)
                _require(identity is not None, "adapter_unavailable")
                with source.retain_job_member(identity, job) as witnessed_exit:
                    try:
                        def alive():
                            return process.poll() is None and source.identity(process.pid) == identity
                        _require(alive(), "adapter_unavailable")
                        progress("siglus_native_attach")
                        session = device.attach(process.pid)
                        session.on("detached", lambda *_: failed.set())
                        script = session.create_script(PROC1_SCRIPT.read_text(encoding="utf-8") + "\n" +
                                                       SCRIPT.read_text(encoding="utf-8"))
                        script.on("message", lambda *_: failed.set())
                        script.load()
                        _require(not failed.is_set() and alive(), "adapter_unavailable")
                        _require(waiter.request_call(script.exports_sync.install, str(target), pin,
                                                     scheduler_source, seconds=10) is True, "adapter_unavailable")
                        progress("siglus_native_installed")
                        owner = SiglusOriginal(process.pid, script.exports_sync, alive, failed,
                                               waiter=waiter, progress=progress)
                        if not defer_initialize:
                            owner.prepare_ready()
                        yield owner
                    finally:
                        # Kill only our retained Popen, then wait on the
                        # exact process handle before retiring a timed-out RPC.
                        if process.poll() is None:
                            process.kill()
                        process.wait(timeout=5)
                        witnessed_exit.wait_exit(5000)
                        reaped = True
            finally:
                try:
                    if not reaped:
                        if process.poll() is None:
                            process.kill()
                        process.wait(timeout=5)
                finally:
                    try:
                        if session is not None and not session.is_detached:
                            try:
                                session.detach()
                            except Exception:
                                if not session.is_detached:
                                    raise
                    finally:
                        _require(waiter.reap_after_close(), "adapter_unavailable")
                # Keep the exact held image unchanged through all owned
                # process/RPC teardown, including refusal before a usable scope.
                _require(_image_identity(target, image) == before, "unsupported_fingerprint")
                cleanup_verified = reaped
    except Refused:
        raise
    except Exception:
        raise Refused("adapter_unavailable") from None
    finally:
        temp.cleanup()
        _require(not os.path.lexists(temp.name), "adapter_unavailable")
        if cleanup_verified and owner is not None:
            owner.closed = True
            report_native(dict(owner.summary))
