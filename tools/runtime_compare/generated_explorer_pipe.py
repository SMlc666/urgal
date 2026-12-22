"""Closed pipe for asset-free owned explorer fixtures, not a production runner."""
from contextlib import contextmanager
from functools import partial
import os
from pathlib import Path
from queue import Empty, Queue
import subprocess
from tempfile import TemporaryDirectory
from threading import Thread
from uuid import uuid4

from compare import Refused, _json
from title_channel import PROJECT, TIMEOUT, _BASE_ENV, _ISOLATED, _stream, accepted_action


# Profiles and wire packets cannot select a script, launch option, or code.
_HY_CODES = {"free_play": b"F", "back": b"B", "next": b"N", "exit": b"E"}
_ENTIS_CODES = {"config": b"C", "continue": b"L", "cancel_request": b"K"}
_VISUAL_LAYERS = {
    "hy_visual": {"free_play": None},
    "entis_visual": {"cancel_request": "entis_native_window_cpu_composite"},
}
_AUDIO_CUES = {
    "hy_audio": {"free_play": "activation"},
    "entis_audio": {"config": "title_choice", "continue": "title_choice", "cancel_request": "modal_cancel"},
}
_FIXTURES = {
    "hy": (b"HY_GENERATED_POINTER_V1 ", "tests/kogado_hy/test_hy_launcher.gd", "--generated-hy-owned-pointer-v1",
           _HY_CODES),
    "hy_visual": (b"HY_GENERATED_POINTER_VISUAL_V1 ", "tests/kogado_hy/test_hy_launcher.gd",
                  "--generated-hy-owned-visual-v1", _HY_CODES),
    "hy_audio": (b"HY_GENERATED_POINTER_AUDIO_V1 ", "tests/test_hy_owned_action_pcm.gd",
                 "--generated-hy-owned-audio-v1", _HY_CODES),
    "entis": (b"ENTIS_GENERATED_INPUT_V1 ", "tests/test_entis_hosted_player.gd", "--generated-entis-owned-input-v1",
              _ENTIS_CODES),
    "entis_audio": (b"ENTIS_GENERATED_INPUT_AUDIO_V1 ", "tests/test_entis_hosted_player.gd",
                    "--generated-entis-owned-audio-v1", _ENTIS_CODES),
    "entis_visual": (b"ENTIS_GENERATED_INPUT_VISUAL_V1 ", "tests/test_entis_hosted_player.gd",
                     "--generated-entis-owned-visual-v1", _ENTIS_CODES),
}
_LIMIT = 2
_BAD = object()
GENERATED_GODOT = os.environ.get("URGAL_GENERATED_CHANNEL_GODOT")


def _check(ok):
    if not ok:
        raise Refused("explore_action_receipt")


class _IncompleteMedia(Refused):
    """Explicit, validated coverage gap, not a malformed reply."""


def _visual_rows(state, packet, layer=None, packets=None):
    _check(type(packet) is dict)
    if packet.get("status") == "incomplete":
        _check(set(packet) == {"status"} or (layer is not None and set(packet) == {"status", "reason"}
               and type(packet["reason"]) is str
               and packet["reason"] in ("capture_gap", "source_unavailable", "unverified")))
        if packets is not None:
            packets.append(dict(packet))
        if "reason" in packet:
            raise _IncompleteMedia("adapter_unavailable")
        raise Refused("adapter_unavailable")
    _check(set(packet) == {"status", "settled_us", "mixed_us"} and packet["status"] == "observed")
    end, first_mix = packet["settled_us"], packet["mixed_us"]
    _check(type(end) is int and 0 <= end <= 5_000_000
           and (first_mix is None or type(first_mix) is int and 0 <= first_mix <= end)
           and (layer is None or end > 0 and (first_mix is None or 0 < first_mix < end)))
    if packets is not None:
        packets.append(dict(packet))
    settled = {**state, "t_us": end}
    if first_mix is None:
        return (settled,)
    fields = {"phase": "mixed"}
    if layer is not None:
        fields["layer"] = layer  # Only the trusted local adapter names the visual boundary.
    return ({"event": "visual.transition", "t_us": first_mix, "fields": fields}, settled)


def _audio_rows(state, packet, cue="activation", packets=None):
    _check(type(packet) is dict)
    incomplete = packet.get("status") == "incomplete"
    if incomplete:
        _check(set(packet) == {"status", "reason"} and type(packet["reason"]) is str
               and packet["reason"] in ("capture_gap", "source_unavailable", "unverified"))
    else:
        _check(set(packet) == {"status", "cue"} and packet["status"] == "observed"
               and type(packet["cue"]) is bool)
    if packets is not None:
        packets.append(dict(packet))  # Bounded validated diagnostics for fixture assertions.
    if incomplete:
        raise _IncompleteMedia("adapter_unavailable")
    if not packet["cue"]:
        return (state,)
    # Order only. Cue type comes from the local engine/action binding, not the wire.
    return ({"event": "audio.cue", "t_us": 0,
             "fields": {"cue": cue, "layer": "godot_software_stereo_bus_mix"}}, state)


def _exit_code(proc):
    try:
        return proc.wait(timeout=TIMEOUT)
    except subprocess.TimeoutExpired:
        raise Refused("explore_action_receipt") from None


class _GeneratedPort:
    """Own one parked generated player, not a stock or production channel."""
    def __init__(self, proc, header, nonce, prefix, codes, map_state, visual_layers=None, visual_packets=None,
                 audio_cues=None, audio_packets=None):
        self.proc, self.header, self.nonce = proc, header, nonce
        self.prefix, self.codes, self.map_state = prefix, codes, map_state
        self.visual_layers, self.visual_packets = visual_layers, visual_packets
        self.audio_cues, self.audio_packets = audio_cues, audio_packets
        self.actions = {name: partial(self.act, name) for name in codes}
        self.history = []
        self.records = Queue()
        self.broken = False
        self._close_only = False
        self.receiver = Thread(target=self._read_pipe, daemon=True)
        self.receiver.start()

    def _read_pipe(self):
        marked = 0
        try:
            for _ in range(64):
                raw = self.proc.stdout.readline(2049)
                if not raw:
                    self.records.put(None)
                    return
                if (len(raw) > 2048 or not raw.endswith(b"\n") or
                        b"SCRIPT ERROR:" in raw or b"Parse Error:" in raw):
                    break
                if raw.startswith(self.prefix):
                    marked += 1
                    if marked > _LIMIT + 2:
                        break
                    self.records.put(raw[len(self.prefix):])
        except (OSError, ValueError):
            pass
        self.records.put(_BAD)

    def _next(self):
        try:
            return self.records.get(timeout=TIMEOUT)
        except Empty as exc:
            raise Refused("explore_action_receipt") from exc

    def _reply(self, kind, fields):
        raw = self._next()
        _check(type(raw) is bytes)
        row = _json(raw)
        _check(type(row) is dict and set(row) == fields | {"kind", "nonce", "step"}
               and row["nonce"] == self.nonce and row["kind"] == kind
               and type(row["step"]) is int and row["step"] == len(self.history))
        return row

    def _ready_reply(self, action=None):
        fields = {"state", "enabled"}
        visual = self.visual_layers is not None and action in self.visual_layers
        audio = self.audio_cues is not None and action in self.audio_cues
        if action is not None:
            fields.add("accepted")
        if visual:
            fields.add("visual")
        if audio:
            fields.add("audio")
        row = self._reply("offer" if action is None else "action", fields)
        _check(action is None or row["accepted"] == action)
        state, enabled = self.map_state(row["state"]), row["enabled"]
        _check(type(enabled) is list and len(enabled) <= len(self.codes)
               and all(type(a) is str and a in self.codes for a in enabled)
               and len(set(enabled)) == len(enabled))
        self.state, self.enabled = state, tuple(enabled)
        try:
            if visual:
                self.window_rows = _visual_rows(state, row["visual"], self.visual_layers[action],
                                                self.visual_packets)
            elif audio:
                self.window_rows = _audio_rows(state, row["audio"], self.audio_cues[action], self.audio_packets)
            else:
                self.window_rows = (state,)
        except _IncompleteMedia:
            # The validated action reply is parked, but cannot yield a trace
            # or authorize another action. Only its usual close is available.
            self._close_only = True
            raise

    def _parked(self, *, closing=False):
        _check((not self.broken or closing and self._close_only)
               and self.proc.poll() is None and self.records.empty())

    def observe(self):
        self._parked()
        # A scoped generated adapter does not attest the full engine catalog.
        return {"state": self.state, "enabled": list(self.enabled), "terminal": False, "catalog_complete": False}

    def _send(self, code):
        self._parked(closing=code == b"X")
        request = f"{self.nonce}:{len(self.history)}:".encode("ascii") + code
        self._close_only = False
        self.broken = True
        _check(self.proc.stdin.write(request) == len(request))
        self.proc.stdin.flush()

    @contextmanager
    def act(self, name):
        _check(len(self.history) < _LIMIT and name in self.enabled and name in self.actions)
        self._send(self.codes[name])
        self.history.append(name)
        self._ready_reply(name)
        self.broken = False
        yield _stream(self.header, accepted_action(name), *self.window_rows, {"end": True})

    def close(self):
        if self.broken and not self._close_only:
            return
        self._send(b"X")
        self.proc.stdin.close()
        self._reply("closed", set())
        _check(self._next() is None and _exit_code(self.proc) == 0)


@contextmanager
def generated_port(fixture, map_state, profile, layout, sessions, *, audio_packets=None, visual_packets=None):
    _check(type(fixture) is str and fixture in _FIXTURES and type(layout) is int)
    variants = (0, 1, 2, 3) if fixture in _AUDIO_CUES else (range(6) if fixture == "entis_visual" else (0, 1))
    _check(layout in variants)
    prefix, script, flag, codes = _FIXTURES[fixture]
    nonce = uuid4().hex
    with TemporaryDirectory(prefix="urgal-generated-explore-") as path:
        env = {k: v for k, v in os.environ.items() if k.upper() in _BASE_ENV}
        for key in _ISOLATED:
            folder = Path(path) / key
            folder.mkdir()
            env[key] = str(folder)
        argv = [str(Path(GENERATED_GODOT).resolve(strict=True)), "--headless", "--audio-driver", "Dummy",
                "--path", str(PROJECT), "--script", "res://" + script, "--", flag, nonce, str(layout)]
        with subprocess.Popen(argv, cwd=PROJECT, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT, env=env) as proc:
            session = _GeneratedPort(proc, {"schema": 1, **profile["right"], "status": "ready"},
                                     nonce, prefix, codes, map_state,
                                     visual_layers=_VISUAL_LAYERS.get(fixture), visual_packets=visual_packets,
                                     audio_cues=_AUDIO_CUES.get(fixture), audio_packets=audio_packets)
            try:
                session._ready_reply()
                sessions.append((session.enabled, session.history))
                yield session
                session.close()
            finally:
                if proc.poll() is None:
                    proc.kill()
                _exit_code(proc)
                session.receiver.join(timeout=TIMEOUT)
