"""The bounded single-action Godot wire; engine profiles live in adapters/."""
from contextlib import contextmanager
from dataclasses import dataclass
from functools import partial
from pathlib import Path
from queue import Empty, Queue
import subprocess
import tempfile
from threading import Thread
import uuid

from compare import Refused, _json, _stream, accepted_action, scene_state
from owned_explorer_pipe import (
    PROJECT, TIMEOUT, _dispose_temporary, _isolated_env, _owned_child, _prepared_authored_port, _read_bounded_records,
)


@dataclass(frozen=True)
class TitleChannel:
    prefix: bytes
    script: str
    flag: str
    codes: dict[str, bytes]
    scenes: tuple[str, ...]
    timed: bool
    trace_scene_ready: bool = False
    closed_refusals: dict[str, frozenset[str]] | None = None
    successor_catalog: frozenset[str] = frozenset()


_CHANNEL_FAMILIES = (b"ENTIS_TITLE_CHANNEL_", b"HY_TITLE_CHANNEL_", b"HY_POINTER_CHANNEL_", b"ENTIS_INPUT_CHANNEL_")
_CHANNEL_BAD_PIPE = object()


class TitlePortFailure(Refused):
    """Opt-in closed child refusal or a bounded transport failure."""


class TitlePort:
    def __init__(self, proc, channel, nonce, header, accepts, *, timeout=TIMEOUT):
        self.proc, self.channel, self.nonce, self.header, self.accepts = proc, channel, nonce, header, accepts
        self.timeout = timeout
        self.sent = False
        self.scene = "title"
        self.successor_catalog = None
        self.output = Queue()
        self.reader = Thread(target=self._read_pipe, daemon=True)
        self.reader.start()

    def read_offer(self):
        offer = self._record("offer", {"enabled"})
        self.enabled = offer["enabled"]
        if (type(self.enabled) is not list or len(self.enabled) > len(self.channel.codes)
                or any(type(name) is not str or name not in self.channel.codes for name in self.enabled)):
            raise Refused("explore_enabled")
        self.actions = {name: partial(self._action, name) for name in self.channel.codes}

    def _read_pipe(self):
        _read_bounded_records(self.proc, self.output, self.channel.prefix, _CHANNEL_BAD_PIPE,
                              line_limit=2048, max_lines=48, max_records=2,
                              foreign_prefixes=_CHANNEL_FAMILIES)

    def _next(self):
        try:
            return self.output.get(timeout=self.timeout)
        except Empty as exc:
            if self.channel.closed_refusals is not None:
                raise TitlePortFailure("channel_timeout") from exc
            raise Refused("explore_action_receipt") from exc

    def _record(self, kind, fields):
        raw = self._next()
        if type(raw) is not bytes:
            raise Refused("explore_action_receipt")
        row = _json(raw)
        refusals = self.channel.closed_refusals
        if (refusals is not None and type(row) is dict and set(row) == {"kind", "nonce", "reason"}
                and row["kind"] == "refused" and row["nonce"] == self.nonce
                and type(row["reason"]) is str and row["reason"] in refusals.get(kind, ())):
            # An advertised failure is only evidence after one complete
            # terminal record, pipe EOF and the expected owned child exit.
            self._wait_closed(2)
            raise TitlePortFailure(row["reason"])
        if type(row) is not dict or row.get("kind") != kind or row.get("nonce") != self.nonce:
            raise Refused("explore_action_receipt")
        expected = fields | {"kind", "nonce"}
        if kind == "action" and self.channel.successor_catalog and "successor_catalog" in row:
            catalog = row["successor_catalog"]
            if type(catalog) is not str or catalog not in self.channel.successor_catalog:
                raise Refused("explore_action_receipt")
            expected.add("successor_catalog")
        if set(row) != expected:
            raise Refused("explore_action_receipt")
        return row

    def observe(self):
        terminal = self.scene != "title"
        # A parked child may wait while the reference starts. EOF, unexpected
        # channel output, or exit invalidates the old offer; no request is sent.
        if not terminal and (self.sent or self.proc.poll() is not None or not self.output.empty()):
            raise Refused("explore_view")
        return {"state": scene_state(self.scene), "enabled": [] if terminal else self.enabled,
                "terminal": terminal}

    def _finish(self, code, kind, fields):
        if self.sent:
            raise Refused("explore_action_receipt")
        self.sent = True
        pipe = self.proc.stdin
        request = self.nonce.encode("ascii") + b":" + code
        if pipe.write(request) != len(request):
            raise Refused("explore_action_receipt")
        pipe.close()  # the child requires exactly one whole request and EOF
        row = self._record(kind, fields)
        self._wait_closed(0)
        return row

    def _wait_closed(self, code):
        try:
            # Do not report an unsealed action or refusal as observed.
            if self._next() is not None or self.proc.wait(timeout=self.timeout) != code:
                raise Refused("explore_action_receipt")
        except (Refused, subprocess.TimeoutExpired) as exc:
            if self.channel.closed_refusals is not None:
                raise TitlePortFailure("port_child_exit_unverified") from exc
            if isinstance(exc, Refused):
                raise
            raise Refused("explore_action_receipt") from exc

    def close(self):
        if not self.sent:
            self._finish(b"X", "closed", set())

    @contextmanager
    def _action(self, name):
        fields = {"accepted", "scene", "after_us"} if self.channel.timed else {"accepted", "scene"}
        row = self._finish(self.channel.codes[name], "action", fields)
        if row["accepted"] != name:
            raise Refused("explore_action_receipt")
        # Hy's two same-callback witnesses do not establish elapsed time.
        relative = row.get("after_us", 0)
        if row["scene"] not in self.channel.scenes or type(relative) is not int or not 0 <= relative <= 5_000_000:
            raise Refused("explore_settlement")
        self.scene = row["scene"]
        self.successor_catalog = row.get("successor_catalog")
        if self.accepts is not None:
            self.accepts.append(name)
        yield _stream(self.header, accepted_action(name), scene_state(self.scene, relative), {"end": True})



@contextmanager
def start_title_port(godot, channel, header, args, accepts=None, *, project=PROJECT, timeout=TIMEOUT,
                     progress=lambda _: None):
    """One trusted diagnostic child; profile/trace data cannot choose argv."""
    nonce = uuid.uuid4().hex
    progress("port_temp")
    temporary = tempfile.TemporaryDirectory(prefix="urgal-title-channel-")
    try:
        env = _isolated_env(temporary.name)
        if channel.trace_scene_ready:
            trace_dir = Path(temporary.name) / "trace"
            trace_dir.mkdir()
            env.update(URGAL_RUNTIME_TRACE_DIR=trace_dir.as_posix(),
                       URGAL_RUNTIME_TRACE_BUILD=header["fingerprint"],
                       URGAL_RUNTIME_TRACE_EVENTS="scene.ready")
        progress("port_spawn")
        argv = [str(godot), "--headless", "--audio-driver", "Dummy", "--path", str(project), "--script",
                "res://" + channel.script, "--", channel.flag, nonce, *args]
        with _owned_child(argv, project, env, progress) as child:
            progress("port_offer")
            port = TitlePort(child.proc, channel, nonce, header, accepts, timeout=timeout)
            child.reader = port.reader
            port.read_offer()
            progress("port_offer_ready")
            yield port
            progress("port_close")
            port.close()
    finally:
        _dispose_temporary(temporary, progress)


def _start_authored_title_port(godot, profile, game, port_tree, project, progress, channel, adapter):
    godot, project, game, header = _prepared_authored_port(godot, profile, game, port_tree, project, adapter)
    return start_title_port(godot, channel, header, (str(game),), project=project, timeout=65, progress=progress)
