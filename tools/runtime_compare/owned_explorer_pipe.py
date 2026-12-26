"""Bounded, trusted-launcher wire for owned Godot sessions only."""
from contextlib import contextmanager
from copy import deepcopy
from dataclasses import dataclass
from functools import partial
import os
from queue import Empty, Queue
from pathlib import Path
import re
import stat
import subprocess
from tempfile import TemporaryDirectory
from threading import Thread
from time import monotonic
from typing import Callable
from uuid import uuid4

from compare import (Refused, _discovery_view, _header, _json, _read_action_trace, _state_key, _stream,
                     accepted_action, leased_action)


PROJECT = Path(__file__).resolve().parents[2]
TIMEOUT = 8
_BASE_ENV = frozenset({"PATH", "PATHEXT", "SYSTEMROOT", "SYSTEMDRIVE", "WINDIR", "COMSPEC", "LANG", "LC_ALL"})
_ISOLATED = ("HOME", "USERPROFILE", "APPDATA", "LOCALAPPDATA", "XDG_CONFIG_HOME",
             "XDG_DATA_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME", "TEMP", "TMP", "TMPDIR")


def _isolated_env(directory):
    env = {k: v for k, v in os.environ.items() if k.upper() in _BASE_ENV}
    for key in _ISOLATED:
        folder = Path(directory) / key
        folder.mkdir()
        env[key] = str(folder)
    return env


def _read_bounded_records(proc, output, prefix, bad, *, line_limit, max_lines, max_records,
                          foreign_prefixes=()):
    """Only frame bytes and EOF here; individual wires still validate receipts."""
    marked = 0
    try:
        for _ in range(max_lines):
            line = proc.stdout.readline(line_limit + 1)
            if not line:
                output.put(None)
                return
            if (len(line) > line_limit or not line.endswith(b"\n")
                    or b"SCRIPT ERROR:" in line or b"Parse Error:" in line):
                break
            if line.startswith(prefix):
                marked += 1
                if marked > max_records:
                    break
                output.put(line[len(prefix):])
            elif line.startswith(foreign_prefixes):
                break
    except (OSError, ValueError):
        pass
    output.put(bad)


def _prepared_authored_port(godot, profile, game, port_tree, project, adapter):
    identity = {"adapter": adapter, "fingerprint": port_tree}
    if (type(port_tree) is not str or re.fullmatch(r"[0-9a-f]{40}", port_tree) is None
            or profile.get("right") != identity):
        raise Refused("unsupported_fingerprint")
    game = Path(game).resolve(strict=True)
    project = Path(project).resolve(strict=True)
    godot = Path(godot).resolve(strict=True)
    if not game.is_dir() or not (project / "project.godot").is_file() or not godot.is_file():
        raise Refused("adapter_unavailable")
    return godot, project, game, {"schema": 1, **identity, "status": "ready"}


_BAD = object()
MAX_ACCEPTANCE_DURATION_US = 60_000_000
OWNED_CONTINUATION_ACTIONS = 8
EXTENDED_OWNED_CONTINUATION_ACTIONS = 16
_EXTENDED_FLAG = "--owned-extended-continuation"
_EXTENDED_WALL_SECONDS = 240
STORY_FRAMEBUFFER_SCRIPT = "tests/test_entis_story_framebuffer.gd"
STORY_FRAMEBUFFER_FLAG = "--generated-entis-story-ink-v1"
STORY_FRAMEBUFFER_CI = "URGAL_ENTIS_STORY_FRAMEBUFFER_CI"


def _check(ok):
    if not ok:
        raise Refused("explore_action_receipt")


class OwnedPortFailure(Refused):
    """A closed allow-listed owned child refusal, not a successful window."""


class _IncompleteMedia(Refused):
    """Explicit, validated coverage gap, not a malformed reply."""


def _acceptance_sample(value):
    _check(type(value) is dict)
    if value.get("status") == "unobserved":
        _check(value.keys() == {"status"})
    else:
        _check(value.keys() == {"status", "duration_us"} and value["status"] == "observed"
               and type(value["duration_us"]) is int
               and 0 < value["duration_us"] <= MAX_ACCEPTANCE_DURATION_US)
    return value


def walk_owned_actions(profile, port, initial, allowed_actions, progress=lambda _: None, *,
                       preferred_action=None, prefer_once=False, accept_intermediate=None):
    """Sample only a trusted owned port's scoped offers and closed action windows.

    Per-engine validation defines initial state and which actions are actually
    admissible in each typed state. The caller must still close the child
    successfully before reporting any returned prefix. A caller may prefer
    an action only when the fresh view actually offers it; a local caller
    may limit that preference to its first selection. The optional interior
    validator is trusted local code; the default accepts settlement only.
    """
    def observe():
        state, offered, terminal, complete = _discovery_view(profile, port, include_catalog=True)
        fields = dict(state[1])
        allowed = allowed_actions(fields)
        if terminal or complete or len(set(offered)) != len(offered) or not set(offered) <= allowed:
            raise Refused("explore_view")
        return state, offered

    _check(type(port.action_limit) is int and port.action_limit in
           (OWNED_CONTINUATION_ACTIONS, EXTENDED_OWNED_CONTINUATION_ACTIONS))
    _check(accept_intermediate is None or callable(accept_intermediate))
    view = observe()
    if _header(profile, "right", port.header) != "ready" or dict(view[0][1]) != initial:
        raise Refused("explore_view")
    states = [dict(view[0][1])]
    visits = {}
    for _ in range(port.action_limit):
        enabled = view[1]
        if not enabled:
            break
        # The optional target does not supply a route or add an offer.
        action = min(enabled, key=lambda name: (name != preferred_action or prefer_once and name in visits,
                                                 visits.get(name, 0), name))
        progress("port_response")
        callback = port.actions.get(action)
        if observe() != view or not callable(callback):
            raise Refused("explore_action_receipt")
        rows = _read_action_trace(profile, "right", callback)
        progress("port_settlement")
        view = observe()
        if len(rows) < 2 or rows[0] != accepted_action(action) or _state_key(rows[-1]) != view[0]:
            raise Refused("explore_settlement")
        interior = rows[1:-1]
        admitted = not interior if accept_intermediate is None else accept_intermediate(action, interior)
        if admitted is not True:
            raise Refused("explore_settlement")
        visits[action] = visits.get(action, 0) + 1
        states.append(dict(view[0][1]))
    _check(len(port.history) == len(states) - 1)
    return states, "action_limit" if view[1] else "actions_unverified"


def _exit_code(proc, timeout):
    try:
        return proc.wait(timeout=timeout)
    except subprocess.TimeoutExpired:
        raise Refused("explore_action_receipt") from None


@dataclass(frozen=True)
class OwnedActionWindow:
    # Supplied only by trusted adapter code; neither child nor recording
    # can widen the receive budget or choose a sidecar validator.
    action: str
    receive_seconds: int
    validate: Callable


class OwnedPort:
    """Own one parked Godot player, with a bounded reply and close protocol."""
    MAX_RECORD_BYTES = 2048
    _settlement_incomplete_close = False  # A raw/uninitialized test record is never opted in.
    _ready_pending = False
    _ready_failure = None
    _ready_progress = staticmethod(lambda _: None)

    def __init__(self, proc, header, nonce, prefix, codes, map_state, *, timeout=TIMEOUT, action_limit=2,
                 closed_refusals=None, acceptance_timing=False, acceptance_validator=None, catalog_reason_validator=None,
                 action_window=None, settlement_incomplete_close=False):
        _check(type(settlement_incomplete_close) is bool)
        self._settlement_incomplete_close = settlement_incomplete_close
        self.proc, self.header, self.nonce = proc, header, nonce
        self.prefix, self.codes, self.map_state = prefix, codes, map_state
        self.timeout, self.action_limit = timeout, action_limit
        self._deadline = (monotonic() + _EXTENDED_WALL_SECONDS
                          if action_limit == EXTENDED_OWNED_CONTINUATION_ACTIONS else None)
        self.closed_refusals = closed_refusals
        self._default_actions = {name: partial(self.act, name) for name in codes}
        self.actions = dict(self._default_actions)
        self.history = []
        self.records = Queue()
        self.broken = False
        self._close_only = False
        self._action_refusal_phase = None
        self._acceptance_timings = [] if acceptance_timing else None
        self._acceptance_validator = acceptance_validator
        self._closed = False
        self._acceptance_sealed = False
        self._catalog_reason_validator = catalog_reason_validator
        self._catalog_reason = None
        self._catalog_sealed = False
        self._action_window = action_window
        self._action_window_value = None
        self._action_window_sealed = False
        self._reply_deadline = None
        self.receiver = Thread(target=self._read_pipe, daemon=True)
        self.receiver.start()

    def _read_pipe(self):
        _read_bounded_records(self.proc, self.records, self.prefix, _BAD,
                              line_limit=self.MAX_RECORD_BYTES, max_lines=64,
                              max_records=self.action_limit + 2)

    def _remaining(self):
        if self._deadline is None and self._reply_deadline is None:
            return self.timeout
        now = monotonic()
        remaining = self.timeout if self._reply_deadline is None else min(
            self._action_window.receive_seconds, self._reply_deadline - now)
        if self._deadline is not None:
            remaining = min(remaining, self._deadline - now)
        _check(remaining > 0)
        return remaining

    def _next(self):
        try:
            return self.records.get(timeout=self._remaining())
        except Empty as exc:
            raise Refused("explore_action_receipt") from exc

    def _reply(self, kind, fields):
        raw = self._next()
        _check(type(raw) is bytes)
        row = _json(raw)
        _check(type(row) is dict and row.get("nonce") == self.nonce
               and type(row.get("step")) is int and row["step"] == len(self.history))
        keys = {"kind", "nonce", "step"}
        if self.closed_refusals is not None and set(row) == keys | {"phase"} and row["kind"] == "refused":
            phase = row["phase"]
            _check(type(phase) is str and phase in self.closed_refusals.get(kind, ()))
            _check(self._next() is None and _exit_code(self.proc, self._remaining()) == 2)
            if kind == "action":
                self._action_refusal_phase = phase
            raise OwnedPortFailure(phase)
        if kind == "action" and row.get("kind") == "incomplete" and self._settlement_incomplete_close:
            _check(set(row) == keys | {"accepted", "reason"} and row["reason"] == "successor_unobserved")
            return row
        _check(set(row) == fields | keys and row["kind"] == kind)
        return row

    def _ready_reply(self, action=None):
        fields = {"state", "enabled"}
        media = self._media_fields(action)
        timed = action is not None and self._acceptance_timings is not None
        post = self._action_window is not None and action == self._action_window.action
        if post:
            fields.add("post_action")
        if action is not None:
            fields.add("accepted")
        if timed:
            fields.add("acceptance_timing")
        fields |= media
        row = self._reply("offer" if action is None else "action", fields)
        _check(action is None or row["accepted"] == action)
        if row["kind"] == "incomplete":
            # Only the known consumed-but-unobserved settlement response is
            # closeable. It may not yield a trace or a successor offer.
            self._close_only = True
            raise Refused("explore_settlement")
        state, enabled = self.map_state(row["state"]), row["enabled"]
        admitted_codes = self._admit_codes(state, enabled)
        if post:
            _check(self._action_window_value is None)
            validate = self._action_window.validate
            self._action_window_value = validate(row["post_action"], self.state, action, state, enabled, media)
            _check(type(self._action_window_value) is dict and bool(self._action_window_value))
        sample = None
        if timed:
            value = row["acceptance_timing"]
            sample = (self._acceptance_validator(value, self.state, action, state, enabled, media)
                      if self._acceptance_validator is not None else _acceptance_sample(value))
        self.state, self.enabled = state, tuple(enabled)
        if admitted_codes is not self.codes:
            # A trusted dynamic catalog binds only this parked, validated
            # view. Previous closures retain the old step lease.
            self.codes = admitted_codes
            self._default_actions = {name: partial(self.act, name) for name in self.codes}
            self.actions = dict(self._default_actions)
        # The same semantic action may become enabled again at a later
        # generation. Preserve trusted narrowed/custom registries; refresh
        # only the currently registered ordinary code-bound handlers.
        step = len(self.history)
        for name, previous in self._default_actions.items():
            if self.actions.get(name) is previous:
                current = partial(self._current_offer, name, step, name in self.enabled)
                self.actions[name] = self._default_actions[name] = partial(leased_action, current, self.act, name)
        try:
            self.window_rows = self._window(state, row, action, media)
        except _IncompleteMedia:
            # The validated action reply is parked, but cannot yield a trace
            # or authorize another action. Only its usual close is available.
            self._close_only = True
            raise
        if sample is not None:
            self._acceptance_timings.append({"action": action, **sample})

    def _admit_codes(self, state, enabled):
        _check(type(enabled) is list and len(enabled) <= len(self.codes)
               and all(type(a) is str and a in self.codes for a in enabled)
               and len(set(enabled)) == len(enabled))
        return self.codes

    @property
    def acceptance_timings(self):
        """Action-ordered sidecar, available only after verified owned cleanup."""
        _check(self._acceptance_sealed and self._acceptance_timings is not None
               and len(self._acceptance_timings) == len(self.history))
        return deepcopy(self._acceptance_timings)

    @property
    def closed_action_window(self):
        # A typed sidecar is unusable until owned EOF, saves and cleanup close.
        _check(self._action_window_sealed and self._action_window_value is not None)
        return deepcopy(self._action_window_value)

    @property
    def closed_catalog_reason(self):
        """Read only the independently validated final reason after cleanup."""
        _check(self._catalog_sealed and self._catalog_reason_validator is not None)
        return self._catalog_reason

    def _media_fields(self, action):
        return set()

    def _window(self, state, row, action, media):
        return (state,)

    def _current_offer(self, name, step, offered):
        return offered and len(self.history) == step and name in self.enabled

    def _bind_local_choices(self, choices, choosing):
        _check(all((name in choices) == choosing for name in self.enabled))
        site, step = self.state["fields"]["site"], len(self.history)
        for name in choices:
            current = partial(self._current_choice, name, site, step, name in self.enabled)
            self.actions[name] = partial(leased_action, current, self.act, name)

    def _current_choice(self, name, site, step, offered):
        return (site != "none" and self.state["fields"]["site"] == site
                and self._current_offer(name, step, offered))

    def _parked(self, *, closing=False):
        _check((not self.broken or closing and self._close_only)
               and self.proc.poll() is None and self.records.empty())

    def owned_live(self):
        # Process liveness, never native readiness or a compared state.
        return self.proc.poll() is None

    def prepare_ready(self):
        # Only the explicitly deferred factory sets this lease. The other
        # callers retain their exact synchronous initial receipt protocol.
        if self._ready_failure is not None:
            raise self._ready_failure
        if not self._ready_pending:
            return
        self._ready_pending = False
        try:
            self._ready_reply()
        except BaseException as err:
            self.broken = True
            self._ready_failure = err
            if isinstance(err, OwnedPortFailure):
                self._ready_progress(str(err))  # Already validated bounded refusal phase.
            raise
        self._ready_progress("port_offer_ready")

    def observe(self):
        self.prepare_ready()
        self._parked()
        # Scoped adapters do not attest the full engine catalog.
        return {"state": self.state, "enabled": list(self.enabled), "terminal": False, "catalog_complete": False}

    def _send(self, code):
        self._remaining()  # An expired extended lane must not send another input.
        self._parked(closing=code == b"X")
        request = f"{self.nonce}:{len(self.history)}:".encode("ascii") + code
        self._close_only = False
        self.broken = True
        _check(self.proc.stdin.write(request) == len(request))
        self.proc.stdin.flush()

    @contextmanager
    def act(self, name, *, on_submitted=None):
        _check(not self._ready_pending and self._ready_failure is None)
        _check(len(self.history) < self.action_limit and name in self.enabled and name in self.actions)
        # Trusted caller may consume an independent source event while the
        # ordinary owned child executes a bounded action. A pipe submission
        # is not an accepted action, and does not extend its reply deadline.
        _check(on_submitted is None or callable(on_submitted) and self._action_window is not None
               and name == self._action_window.action)
        self._send(self.codes[name])
        self.history.append(name)
        if self._action_window is not None and name == self._action_window.action:
            self._reply_deadline = monotonic() + self._action_window.receive_seconds
        try:
            if on_submitted is not None:
                on_submitted()
            self._ready_reply(name)
        finally:
            self._reply_deadline = None
        self.broken = False
        yield _stream(self.header, accepted_action(name), *self.window_rows, {"end": True})

    def verify_retained_close(self):
        # Called only before publishing new retained action checkpoints, after
        # owned teardown. Reaping a broken child does not seal its windows.
        if not self._closed:
            if self._action_refusal_phase is not None:
                raise OwnedPortFailure(self._action_refusal_phase)
            raise Refused("explore_action_receipt")

    def close(self, *, progress=lambda _: None):
        if self._ready_pending:
            # Never send X into an as-yet unvalidated initial wire. The owned
            # process scope will reap it, not seal an unobserved action.
            self.broken = True
            return
        if self.broken and not self._close_only:
            return
        self._send(b"X")
        self.proc.stdin.close()
        fields = {"catalog_reason"} if self._catalog_reason_validator is not None else set()
        row = self._reply("closed", fields)
        if self._catalog_reason_validator is not None:
            self._catalog_reason = self._catalog_reason_validator(row["catalog_reason"], self.state, self.enabled)
        progress("port_child_exit")
        _check(self._next() is None and _exit_code(self.proc, self._remaining()) == 0)
        self._closed = True


@dataclass
class _OwnedProcess:
    proc: subprocess.Popen
    reader: Thread | None = None


@contextmanager
def _owned_child(argv, project, env, progress):
    """One lifetime for either supported wire, including process and pipe cleanup."""
    child = _OwnedProcess(subprocess.Popen(
        argv, cwd=project, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT, env=env))
    try:
        yield child
    finally:
        try:
            proc = child.proc
            if proc.poll() is None:
                proc.kill()
            _exit_code(proc, TIMEOUT)
            if child.reader is not None:
                child.reader.join(timeout=TIMEOUT)
                _check(not child.reader.is_alive())
            # Never enter Popen.__exit__'s unbounded wait after a failed reap,
            # or close a buffered pipe still owned by an unretired reader.
            try:
                proc.stdin.close()
            finally:
                proc.stdout.close()
        except Exception:
            progress("port_process_cleanup")
            raise


def _dispose_temporary(temporary, progress):
    try:
        temporary.cleanup()
        if os.path.lexists(temporary.name):
            raise OSError("owned_temporary_directory_not_removed")
    except Exception:
        progress("port_temp_cleanup")
        raise

def _save_scope_entry(path, test):
    metadata = path.lstat()
    if not test(metadata.st_mode) or getattr(metadata, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT:
        raise Refused("owned_save_scope")
    return metadata


def _story_framebuffer_env(environ, project, script, flag, args):
    # Only the trusted generated test caller may inherit the existing Xvfb
    # transport. A profile, child reply or ordinary port never grants this.
    _check(project == PROJECT and script == STORY_FRAMEBUFFER_SCRIPT and flag == STORY_FRAMEBUFFER_FLAG
           and len(args) == 1 and args[0] in "0 1 2 3 4 5 6 7".split()
           and environ.get(STORY_FRAMEBUFFER_CI) == "1")
    display = environ.get("DISPLAY", "")
    authority = Path(environ.get("XAUTHORITY", ""))
    _check(re.fullmatch(r":[0-9]{1,5}", display) and authority.is_absolute() and authority.is_file()
           and not authority.is_symlink())
    return {"DISPLAY": display, "XAUTHORITY": str(authority),
            "LIBGL_ALWAYS_SOFTWARE": "1", "GALLIUM_DRIVER": "llvmpipe"}


@contextmanager
def start_owned_port(godot, project, script, flag, args, header, prefix, codes, map_state, *,
                     session_factory=OwnedPort, timeout=TIMEOUT, action_limit=2, progress=lambda _: None,
                     verify_saves=None, acceptance_timing=False, catalog_reason_validator=None, action_window=None,
                     generated_story_framebuffer=False, defer_ready=False):
    """Start only the owned child specified by a trusted local adapter."""
    _check(type(action_limit) is int and (1 <= action_limit <= OWNED_CONTINUATION_ACTIONS
           or action_limit == EXTENDED_OWNED_CONTINUATION_ACTIONS)
           and type(acceptance_timing) is bool
           and (catalog_reason_validator is None or callable(catalog_reason_validator))
           and (action_window is None or (type(action_window) is OwnedActionWindow
                and action_window.action in codes and callable(action_window.validate)
                and type(action_window.receive_seconds) is int and timeout <= action_window.receive_seconds <= 90
                and not acceptance_timing and action_limit == OWNED_CONTINUATION_ACTIONS))
           and type(generated_story_framebuffer) is bool and type(defer_ready) is bool)
    display_options = ["--headless"]
    display_env = {}
    if generated_story_framebuffer:
        _check(action_limit == 2 and not acceptance_timing and action_window is None)
        display_env = _story_framebuffer_env(os.environ, project, script, flag, args)
        display_options = ["--display-driver", "x11", "--rendering-method", "gl_compatibility"]
    nonce = uuid4().hex
    progress("port_temp")
    temporary = TemporaryDirectory(prefix="urgal-owned-explore-")
    try:
        path = temporary.name
        env = _isolated_env(path)
        if verify_saves is not None:
            save_dir = Path(path) / "owned-saves"
            save_dir.mkdir()
            save_identity = _save_scope_entry(save_dir, stat.S_ISDIR)
            env["URGAL_OWNED_EXPLORER_SAVE_DIR"] = save_dir.as_posix()
        env.update(display_env)
        argv = [str(godot), *display_options, "--audio-driver", "Dummy", "--path", str(project), "--script",
                "res://" + script, "--", flag, nonce, *args]
        if action_limit == EXTENDED_OWNED_CONTINUATION_ACTIONS:
            argv.append(_EXTENDED_FLAG)
        if acceptance_timing:
            argv.append("--owned-acceptance-timing")
        timing_options = {"acceptance_timing": True} if acceptance_timing else {}
        if catalog_reason_validator is not None:
            timing_options["catalog_reason_validator"] = catalog_reason_validator
        if action_window is not None:
            timing_options["action_window"] = action_window
        progress("port_spawn")
        with _owned_child(argv, project, env, progress) as child:
            progress("port_offer")
            session = session_factory(child.proc, header, nonce, prefix, codes, map_state,
                                      timeout=timeout, action_limit=action_limit,
                                      **timing_options)
            child.reader = session.receiver
            if defer_ready:
                session._ready_pending = True
                session._ready_progress = progress
            else:
                session._ready_reply()
                progress("port_offer_ready")
            yield session
            progress("port_close")
            session.close(progress=progress)
        if verify_saves is not None:
            progress("port_save_scope")
            current = _save_scope_entry(save_dir, stat.S_ISDIR)
            if not os.path.samestat(current, save_identity):
                raise Refused("owned_save_scope")
            verify_saves(save_dir)
    finally:
        _dispose_temporary(temporary, progress)
    if defer_ready and session._ready_failure is not None:
        # Normal cleanup must not hide the initial barrier in a paired
        # report. Only a successfully retired process/save/temp can restore
        # this phase; any cleanup exception keeps its own progress code.
        err = session._ready_failure
        progress(str(err) if isinstance(err, OwnedPortFailure) else "port_offer")
    if acceptance_timing:
        # A closed wire alone does not seal measurements: handles, owned
        # save validation and private temp removal must all have succeeded.
        session._acceptance_sealed = session._closed
    if catalog_reason_validator is not None:
        session._catalog_sealed = session._closed
    if action_window is not None:
        session._action_window_sealed = session._closed
