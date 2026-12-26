"""Asset-free generated pipe lifecycle tests; neither Godot nor an OS pipe is needed."""
from contextlib import contextmanager
from functools import partial
import json
from pathlib import Path
from queue import Queue
import os
import sys
import tempfile
from threading import Thread
from types import SimpleNamespace
import unittest
from unittest.mock import MagicMock, Mock, patch

from compare import Refused, explore, load_profile, read_trace, _stream, accepted_action
from generated_explorer_pipe import _GeneratedPort, _check
from owned_explorer_pipe import MAX_ACCEPTANCE_DURATION_US, OwnedPort, OwnedPortFailure, _owned_child, start_owned_port
from adapters.hy_port import HY_POINTER_REFUSALS


_PREFIX, _NONCE, _NAME = b"GENERATED_TEST ", "0" * 32, "activate"
_PREFIX_0, _PREFIX_1 = f"{_NONCE}:0:".encode(), f"{_NONCE}:1:".encode()
_ACTION, _CLOSE_0, _CLOSE_1 = _PREFIX_0 + b"F", _PREFIX_0 + b"X", _PREFIX_1 + b"X"
_PROFILE = load_profile(_stream({
    "schema": 1, "id": "generated_pipe_cleanup",
    "left": {"adapter": "cleanup_left", "fingerprint": "generated-left"},
    "right": {"adapter": "cleanup_right", "fingerprint": "generated-right"},
    "events": {"scene.ready": {"fields": {"scene": "str"}},
               "action.accepted": {"fields": {"name": "str"}},
               "audio.cue": {"fields": {"cue": "str", "layer": "str"}},
               "visual.transition": {"fields": {"phase": "str", "layer": "str"}}},
    "route": [{"expect": "scene.ready"}],
}))
_GAP = {"status": "incomplete", "reason": "capture_gap"}


def _row(kind, step, **fields):
    return {"kind": kind, "nonce": _NONCE, "step": step, **fields}


def _frame(row):
    return row if type(row) is bytes else _PREFIX + json.dumps(row).encode("ascii") + b"\n"


def _state(scene):
    _check(scene in ("title", "settled"))
    return {"event": "scene.ready", "t_us": 0, "fields": {"scene": scene}}


_RECEIPT = _row("action", 1, accepted=_NAME, state="settled", enabled=[_NAME])


class _Wire:
    def __init__(self, reply, *, ack=(), trailer=b"", exit_code=0):
        self.reply, self.ack, self.trailer, self.exit_code = reply, ack, trailer, exit_code
        self.output, self.writes = Queue(), []
        self.output.put(_frame(_row("offer", 0, state="title", enabled=[_NAME])))
        self.stdout = SimpleNamespace(readline=lambda _limit: self.output.get(), close=Mock())
        self.stdin = SimpleNamespace(write=self.write, flush=lambda: None, close=self.finish)
        self.closed, self.waited = False, False

    def write(self, data):
        self.writes.append(data)
        if data == _ACTION:
            self.output.put(_frame(self.reply))
        elif data != (_CLOSE_1 if _ACTION in self.writes else _CLOSE_0):
            raise AssertionError("unexpected generated request")
        return len(data)

    def finish(self):
        if self.closed:
            return
        self.closed = True
        step = int(_ACTION in self.writes)
        if self.ack is not None:
            self.output.put(_frame({**_row("closed", step), **dict(self.ack)}))
        if self.trailer:
            self.output.put(self.trailer)
        self.output.put(b"")

    def poll(self):
        return self.exit_code if self.closed else None

    def wait(self, *, timeout):
        self.waited = True
        return self.exit_code


@contextmanager
def _port(wire, side="right", media="audio", *, acceptance_timing=False):
    header = {"schema": 1, **_PROFILE[side], "status": "ready"}
    player = _GeneratedPort(wire, header, _NONCE, _PREFIX, {_NAME: b"F"}, _state,
                            audio_cues={_NAME: "activation"} if media in ("audio", "both") else None,
                            visual_layers={_NAME: "owned_cpu"} if media in ("visual", "both") else None,
                            acceptance_timing=acceptance_timing)
    try:
        player._ready_reply()
        yield player
        player.close()
    finally:
        wire.output.put(b"")
        player.receiver.join(timeout=1)
        assert not player.receiver.is_alive(), "virtual pipe did not stop"


class HyStartTimingTests(unittest.TestCase):
    def test_phase_extension_is_scoped_and_partitions_only_the_observed_span(self):
        from copy import deepcopy
        from adapters.hy_port import _HY_START_PHASES, _hy_owned_timing, _hy_pointer_state

        prior = _hy_pointer_state({"scene": "title"})
        end = _hy_pointer_state({"scene": "story_wait"})
        args = (prior, "start", end, [], set())
        walls = dict.fromkeys(_HY_START_PHASES, 0) | {"script_timer": 50, "text_reveal": 30}
        phase = {"status": "observed", "dispatch_us": 15, "first_avg_cpu_us": 12,
                 "first_non_title_cpu_us": 5, "max_callback_gap_us": 20,
                 "preparation": {"begin_us": 2, "end_us": 10}, "same_phase_wall_us": walls,
                 "skipped_process_pairs": 1, "unattributed_wall_us": 20}
        valid = {"status": "observed", "duration_us": 100, "start_phases": phase}
        self.assertEqual(_hy_owned_timing(valid, *args), valid)
        unobserved = {**valid, "start_phases": {"status": "unobserved"}}
        self.assertEqual(_hy_owned_timing(unobserved, *args), unobserved)
        self.assertEqual(_hy_owned_timing({**valid, "start_phases": {**phase, "preparation": None}}, *args)
                         ["start_phases"]["preparation"], None)
        for wrong in ((end, "start", end, [], set()), (prior, "exit", end, [], set()),
                      (prior, "start", prior, [], set()), (prior, "start", end, ["start"], set()),
                      (prior, "start", end, [], {"visual"})):
            with self.assertRaises(Refused, msg=wrong):
                _hy_owned_timing(valid, *wrong)
        changes = (("status", "missing"), ("first_avg_cpu_us", 4), ("dispatch_us", True),
                   ("max_callback_gap_us", 101), ("unattributed_wall_us", 21),
                   ("skipped_process_pairs", 1_000_001), ("same_phase_wall_us", {**walls, "unknown": 0}),
                   ("preparation", {"begin_us": 10, "end_us": 2}),
                   ("preparation", {"begin_us": 0, "end_us": 101}))
        for key, bad in changes:
            with self.subTest(key=key), self.assertRaises(Refused):
                changed = deepcopy(valid)
                changed["start_phases"][key] = bad
                _hy_owned_timing(changed, *args)
        from owned_explorer_pipe import _acceptance_sample
        with self.assertRaises(Refused):
            _acceptance_sample(valid)  # Entis and generic paths keep the old scalar contract.


class OwnedClosedRefusalTests(unittest.TestCase):
    def test_reports_only_nonce_step_phase_eof_and_exit_scoped_refusals(self):
        valid = {"kind": "refused", "nonce": _NONCE, "step": 1, "phase": "port_dispatch"}
        for kind, phase, step in (("offer", "port_boot", 0), ("action", "port_dispatch", 1),
                                  ("action", "port_settlement", 1), ("closed", "port_close", 1),
                                  ("closed", "port_game_close", 1)):
            with self.subTest(kind=kind, phase=phase):
                packet = {**valid, "phase": phase, "step": step}
                port = self.port(packet, step=step)
                with self.assertRaisesRegex(OwnedPortFailure, "^" + phase + "$"):
                    port._reply(kind, set())

        for packet, options in (
            ({**valid, "nonce": "foreign"}, {}),
            ({**valid, "step": 2}, {}),
            ({**valid, "step": True}, {}),
            ({**valid, "phase": "port_boot"}, {}),
            ({**valid, "phase": "path/secret"}, {}),
            ({**valid, "phase": ["port_dispatch"]}, {}),
            ({**valid, "extra": "private"}, {}),
            ({**valid, "acceptance_timing": {"status": "observed", "duration_us": 12}}, {}),
            (valid, {"tail": b"unexpected"}),
            (valid, {"exit_code": 0}),
            (valid, {"diagnostic": False}),
        ):
            with self.subTest(packet=packet, options=options):
                port = self.port(packet, **options)
                with self.assertRaises(Refused) as failure:
                    port._reply("action", set())
                self.assertNotIsInstance(failure.exception, OwnedPortFailure)

    def test_late_verified_refusal_keeps_its_phase_without_sealing_prior_windows(self):
        valid = {"kind": "refused", "nonce": _NONCE, "step": 2, "phase": "port_settlement"}
        port = self.port(valid, step=2)
        port.broken, port._close_only = True, False
        port._closed = False
        with self.assertRaisesRegex(OwnedPortFailure, "^port_settlement$"):
            port._reply("action", set())
        port.close()  # Direct close still does not try another command.
        with self.assertRaisesRegex(OwnedPortFailure, "^port_settlement$"):
            port.verify_retained_close()
        self.assertFalse(port._closed)

    @staticmethod
    def port(packet, *, step=1, tail=None, exit_code=2, diagnostic=True):
        port = object.__new__(OwnedPort)
        port.nonce, port.history, port.timeout = _NONCE, [_NAME] * step, 1
        port._deadline = None
        port._reply_deadline = None  # Defaults from OwnedPort.__init__, bypassed by this test fixture.
        port.closed_refusals = HY_POINTER_REFUSALS if diagnostic else None
        port.proc = SimpleNamespace(wait=Mock(return_value=exit_code))
        port._next = Mock(side_effect=[json.dumps(packet).encode("ascii"), tail])
        return port


class OwnedHostCleanupTests(unittest.TestCase):
    def test_deferred_readiness_is_one_shot_and_no_unadmitted_input_or_close(self):
        # The unvalidated child exists, but has not granted an offer or X.
        port = object.__new__(OwnedPort)
        port.proc = SimpleNamespace(poll=Mock(return_value=None))
        port._ready_pending = True
        port._ready_failure = None
        port._ready_reply = Mock(side_effect=OwnedPortFailure("port_boot"))
        port._send = Mock()
        port._ready_progress = Mock()
        port._closed = False
        port._action_refusal_phase = None
        self.assertTrue(port.owned_live())
        with self.assertRaises(Refused), port.act(_NAME):
            self.fail("unadmitted action")
        for _ in range(2):
            with self.assertRaisesRegex(OwnedPortFailure, "^port_boot$"):
                port.prepare_ready()
        port._ready_reply.assert_called_once()
        port._ready_progress.assert_called_once_with("port_boot")
        port._close_only = False
        port.close()
        port._send.assert_not_called()
        with self.assertRaises(Refused):
            port.verify_retained_close()
        port._ready_pending = True
        port._ready_reply.reset_mock()
        port.close()
        port._ready_reply.assert_not_called()
        port._send.assert_not_called()

    def test_deferred_verified_refusal_preserves_phase_only_after_successful_cleanup(self):
        for cleanup_fault in (False, True):
            with self.subTest(cleanup_fault=cleanup_fault):
                wire = _Wire(_RECEIPT, exit_code=2)
                wire.output.get_nowait()
                wire.output.put(_frame(_row("refused", 0, phase="port_boot")))
                wire.output.put(b"")
                wire.closed = True
                phases = []
                proc = MagicMock()
                proc.stdin, proc.stdout, proc.poll, proc.wait = wire.stdin, wire.stdout, wire.poll, wire.wait
                if cleanup_fault:
                    proc.stdout.close = Mock(side_effect=OSError("mock cleanup"))
                opts = dict(closed_refusals=HY_POINTER_REFUSALS)
                factory = partial(OwnedPort, **opts)
                with patch("owned_explorer_pipe.uuid4", return_value=SimpleNamespace(hex=_NONCE)), \
                     patch("owned_explorer_pipe.subprocess.Popen", return_value=proc):
                    try:
                        with start_owned_port("trusted-owned-godot", ".", "owned.gd", "--generated", (),
                                              {}, _PREFIX, {_NAME: b"F"}, _state,
                                              session_factory=factory, verify_saves=lambda _: None,
                                              progress=phases.append, defer_ready=True) as port:
                            self.assertTrue(port._ready_pending)
                            with self.assertRaisesRegex(OwnedPortFailure, "^port_boot$"):
                                port.prepare_ready()
                    except OSError:
                        self.assertTrue(cleanup_fault)
                    else:
                        self.assertFalse(cleanup_fault)
                self.assertEqual(phases[-1], "port_process_cleanup" if cleanup_fault else "port_boot")
                self.assertEqual(wire.writes, [])
                self.assertFalse(port._closed)
                self.assertTrue(wire.waited)

    def test_invalid_owned_action_caps_are_refused_before_launch(self):
        for limit in (False, True, 0, -1, 9, 15, 17, "16", 16.0):
            with self.subTest(limit=limit), patch("owned_explorer_pipe.subprocess.Popen") as launch:
                with self.assertRaisesRegex(Refused, "^explore_action_receipt$"):
                    with start_owned_port(None, None, None, None, (), {}, b"", {}, None, action_limit=limit):
                        self.fail("invalid host budget opened a process")
                launch.assert_not_called()

    def test_expired_extended_lane_cannot_send_or_claim_close(self):
        port = object.__new__(OwnedPort)
        port.timeout = 65
        port._deadline = 100
        port._reply_deadline = None
        port._parked = Mock()
        with patch("owned_explorer_pipe.monotonic", return_value=70):
            self.assertEqual(port._remaining(), 30)
        with patch("owned_explorer_pipe.monotonic", return_value=100):
            for code in (b"A", b"X"):
                with self.assertRaisesRegex(Refused, "^explore_action_receipt$"):
                    port._send(code)
        port._parked.assert_not_called()

    def test_only_accepted_close_moves_to_child_exit(self):
        for ack, exit_code, trailer, expected in (
                ({}, 0, b"", ["port_child_exit"]), (None, 0, b"", []),
                ({}, 2, b"", ["port_child_exit"]),
                ({}, 0, _frame(_row("closed", 0)), ["port_child_exit"])):
            with self.subTest(ack=ack, exit_code=exit_code, trailer=trailer):
                wire = _Wire(_RECEIPT, ack=ack, exit_code=exit_code, trailer=trailer)
                phases = []
                port = OwnedPort(wire, {}, _NONCE, _PREFIX, {_NAME: b"F"}, _state, timeout=1)
                port._ready_reply()
                if ack is None or exit_code or trailer:
                    with self.assertRaises(Refused):
                        port.close(progress=phases.append)
                else:
                    port.close(progress=phases.append)
                self.assertEqual(phases, expected)
                self.assertEqual(wire.writes, [_CLOSE_0])
                port.receiver.join(timeout=1)
                self.assertFalse(port.receiver.is_alive())

    def test_process_handle_cleanup_does_not_relabel_body_failure(self):
        for body_error, handle_error, expected in (
                (Refused("incomplete body"), None, []),
                (None, OSError("unclosed handle"), ["port_process_cleanup"]),
                (Refused("incomplete body"), OSError("unclosed handle"), ["port_process_cleanup"])):
            with self.subTest(body=body_error, handles=handle_error):
                proc = MagicMock()
                proc.poll.return_value = 0
                proc.wait.return_value = 0
                proc.stdin.close.side_effect = handle_error
                phases = []
                with patch("owned_explorer_pipe.subprocess.Popen", return_value=proc) as launch:
                    with self.assertRaises(type(handle_error or body_error)):
                        with _owned_child(["trusted-owned-godot"], ".", {}, phases.append) as child:
                            self.assertIs(child.proc, proc)
                            if body_error is not None:
                                raise body_error
                self.assertEqual(phases, expected)
                launch.assert_called_once()
                proc.stdin.close.assert_called_once()
                proc.stdout.close.assert_called_once()

    def test_owned_child_reaps_a_real_blocked_reader_on_failed_body(self):
        phases = []
        with self.assertRaisesRegex(Refused, "^generated_body_failure$"):
            with _owned_child([sys.executable, "-c", "import time; time.sleep(30)"],
                              ".", os.environ.copy(), phases.append) as child:
                process = child.proc
                child.reader = Thread(target=process.stdout.readline, daemon=True)
                child.reader.start()
                raise Refused("generated_body_failure")
        self.assertIsNotNone(process.poll())
        self.assertFalse(child.reader.is_alive())
        self.assertTrue(process.stdin.closed and process.stdout.closed)
        self.assertEqual(phases, [])

    def test_save_tree_validation_and_actual_removal_are_both_required(self):
        for fault, expected in (
                ("none", "port_save_scope"), ("scope", "port_save_scope"),
                ("replaced", "port_save_scope"), ("retained", "port_temp_cleanup"),
                ("blocked", "port_temp_cleanup"), ("kill", "port_process_cleanup"),
                ("handles", "port_process_cleanup")):
            with self.subTest(fault=fault), tempfile.TemporaryDirectory() as outer:
                sample = {"status": "observed", "duration_us": 17}
                wire = _Wire({**_RECEIPT, "acceptance_timing": sample})
                phases = []
                temporary = tempfile.TemporaryDirectory(dir=outer)
                self.addCleanup(temporary.cleanup)

                def cleanup():
                    if fault == "blocked":
                        raise OSError("private cleanup details")
                    if fault != "retained":
                        temporary.cleanup()

                wrapper = SimpleNamespace(name=temporary.name, cleanup=cleanup)

                def spawn(argv, **kwargs):
                    self.assertEqual(argv[0], "trusted-owned-godot")
                    self.assertEqual(kwargs["env"]["URGAL_OWNED_EXPLORER_SAVE_DIR"],
                                     (Path(temporary.name) / "owned-saves").as_posix())
                    self.assertEqual(argv[-2:], [_NONCE, "--owned-acceptance-timing"])
                    proc = MagicMock()
                    proc.stdin, proc.stdout, proc.poll, proc.wait = wire.stdin, wire.stdout, wire.poll, wire.wait
                    proc.kill.side_effect = OSError("mock-owned kill failure")
                    if fault == "handles":
                        wire.stdout.close.side_effect = OSError("mock-owned handle cleanup failure")
                    return proc

                def verify(folder):
                    self.assertEqual(folder.parent, Path(temporary.name))
                    self.assertTrue(wire.closed and wire.waited)
                    if fault == "scope":
                        raise Refused("unexpected save")

                with patch("owned_explorer_pipe.TemporaryDirectory", return_value=wrapper), \
                     patch("owned_explorer_pipe.uuid4", return_value=SimpleNamespace(hex=_NONCE)), \
                     patch("owned_explorer_pipe.subprocess.Popen", side_effect=spawn):
                    try:
                        with start_owned_port("trusted-owned-godot", ".", "owned.gd", "--generated", (),
                                              {}, _PREFIX, {_NAME: b"F"}, _state,
                                              verify_saves=verify, progress=phases.append, acceptance_timing=True) as port:
                            if fault == "replaced":
                                folder = Path(temporary.name) / "owned-saves"
                                folder.rename(folder.with_name("old"))
                                folder.mkdir()
                            if fault == "kill":
                                raise Refused("owned flow incomplete")
                            self.assertEqual(port.enabled, (_NAME,))
                            with port.actions[_NAME]():
                                self.assert_refused_timing(port)
                    except (OSError, Refused):
                        self.assertNotEqual(fault, "none")
                        self.assert_refused_timing(port)
                    else:
                        self.assertEqual(fault, "none")
                        self.assertEqual(port.acceptance_timings, [{"action": _NAME, **sample}])
                    finally:
                        # A fake kill error never calls the built-in reader finalizer; retire its fake pipe.
                        wire.output.put(b"")
                self.assertEqual(phases[-1], expected)
                self.assertEqual(Path(temporary.name).exists(), fault in ("retained", "blocked"))

    def test_optional_final_catalog_reason_requires_valid_close_and_private_cleanup(self):
        for fault in ("none", "missing", "wrong", "extra", "trailer", "exit", "retained"):
            with self.subTest(fault=fault), tempfile.TemporaryDirectory() as outer:
                reason = "bounded_unverified"
                ack = {"catalog_reason": reason}
                if fault == "missing":
                    ack = {}
                elif fault == "wrong":
                    ack["catalog_reason"] = "private/path"
                elif fault == "extra":
                    ack["raw"] = "private"
                wire = _Wire(_RECEIPT, ack=ack, exit_code=2 if fault == "exit" else 0,
                             trailer=_frame(_row("closed", 1)) if fault == "trailer" else b"")
                temporary = tempfile.TemporaryDirectory(dir=outer)
                self.addCleanup(temporary.cleanup)
                wrapper = SimpleNamespace(name=temporary.name,
                    cleanup=(lambda: None) if fault == "retained" else temporary.cleanup)

                def spawn(*_args, **_kwargs):
                    proc = MagicMock()
                    proc.stdin, proc.stdout, proc.poll, proc.wait = wire.stdin, wire.stdout, wire.poll, wire.wait
                    return proc

                def validate(value, state, enabled):
                    _check(value == reason and state == _state("settled") and enabled == (_NAME,))
                    return value

                with patch("owned_explorer_pipe.TemporaryDirectory", return_value=wrapper), \
                     patch("owned_explorer_pipe.uuid4", return_value=SimpleNamespace(hex=_NONCE)), \
                     patch("owned_explorer_pipe.subprocess.Popen", side_effect=spawn):
                    try:
                        with start_owned_port("trusted-owned-godot", ".", "owned.gd", "--generated", (),
                                              {}, _PREFIX, {_NAME: b"F"}, _state,
                                              catalog_reason_validator=validate) as port:
                            with port.actions[_NAME]():
                                with self.assertRaises(Refused):
                                    _ = port.closed_catalog_reason
                    except (OSError, Refused):
                        self.assertNotEqual(fault, "none")
                        with self.assertRaises(Refused):
                            _ = port.closed_catalog_reason
                    else:
                        self.assertEqual(fault, "none")
                        self.assertEqual(port.closed_catalog_reason, reason)

    def assert_refused_timing(self, port):
        with self.assertRaisesRegex(Refused, "^explore_action_receipt$"):
            _ = port.acceptance_timings


class GeneratedPipeCleanupTests(unittest.TestCase):
    def assert_refused(self, port, reason):
        with self.assertRaisesRegex(Refused, f"^{reason}$"):
            with port.actions[_NAME]():
                self.fail("refused action yielded a trace")

    def test_media_gap_keeps_comparison_unverified_and_closes_both_sides(self):
        wires = {"left": [], "right": []}

        def start(side):
            gap = side == "right"
            wire = _Wire({**_RECEIPT, "audio": _GAP} if gap else _RECEIPT)
            wires[side].append(wire)
            return _port(wire, side, "audio" if gap else None)

        report = explore(_PROFILE, partial(start, "left"), partial(start, "right"),
                         max_edges=1, report_extra_actions=True, report_event_counts=True)
        edge = next(item for item in report["results"] if item["path"] == (_NAME,))
        self.assertEqual(edge, {"path": (_NAME,), "status": "not_run",
                                "first": {"kind": "adapter_unavailable", "side": "right"}})
        self.assertEqual(report["status"], "not_run")
        for children in wires.values():
            self.assertEqual([wire.writes for wire in children], [[_CLOSE_0], [_ACTION, _CLOSE_1]])
            self.assertTrue(all(wire.closed and wire.waited for wire in children))

    def test_unordered_dual_media_cannot_pass_as_a_visual_only_window(self):
        visual = {"status": "observed", "settled_us": 20, "mixed_us": 10}
        wires = []

        def start(side):
            reply = {**_RECEIPT, "visual": visual}
            if side == "right":
                reply["audio"] = {"status": "observed", "cue": True}
            wire = _Wire(reply)
            if side == "right":
                wires.append(wire)
            return _port(wire, side, "both" if side == "right" else "visual")

        report = explore(_PROFILE, partial(start, "left"), partial(start, "right"),
                         max_edges=1, report_event_counts=True)
        edge = next(item for item in report["results"] if item["path"] == (_NAME,))
        self.assertEqual(edge, {"path": (_NAME,), "status": "not_run",
                                "first": {"kind": "explore_action_receipt", "side": "right"}})
        self.assertEqual(report["status"], "not_run")
        self.assertEqual([wire.writes for wire in wires], [[_CLOSE_0], [_ACTION]])

    def test_acceptance_timing_keeps_the_semantic_trace_and_needs_more_than_a_wire_close(self):
        for sample in ({"status": "unobserved"}, {"status": "observed", "duration_us": 17}):
            with self.subTest(sample=sample):
                wire = _Wire({**_RECEIPT, "acceptance_timing": sample})
                with _port(wire, media=None, acceptance_timing=True) as port:
                    with port.actions[_NAME]() as stream:
                        rows = read_trace(_PROFILE, "right", stream)
                    self.assertEqual(rows, [accepted_action(_NAME), _state("settled")])
                    with self.assertRaisesRegex(Refused, "^explore_action_receipt$"):
                        _ = port.acceptance_timings
                self.assertTrue(port._closed)
                port.close()  # A successfully closed child needs no second request.
                self.assertEqual(wire.writes, [_ACTION, _CLOSE_1])
                with self.assertRaisesRegex(Refused, "^explore_action_receipt$"):
                    _ = port.acceptance_timings

    def test_missing_malformed_unsolicited_or_unsealed_timing_is_not_reported(self):
        observed = {"status": "observed", "duration_us": 17}
        invalid = ({}, {**observed, "duration_us": 0}, {**observed, "duration_us": True},
                   {**observed, "duration_us": MAX_ACCEPTANCE_DURATION_US + 1},
                   {**observed, "accepted_at_us": 1}, {"status": "unobserved", "duration_us": 17})
        cases = [(True, {"acceptance_timing": bad}) for bad in invalid]
        for enabled, fields in [*cases, (True, {}), (False, {"acceptance_timing": observed})]:
            with self.subTest(enabled=enabled, fields=fields):
                wire = _Wire({**_RECEIPT, **fields})
                with _port(wire, media=None, acceptance_timing=enabled) as port:
                    self.assert_refused(port, "explore_action_receipt")
                self.assertEqual(wire.writes, [_ACTION])
                with self.assertRaisesRegex(Refused, "^explore_action_receipt$"):
                    _ = port.acceptance_timings
        wire = _Wire({**_RECEIPT, "acceptance_timing": observed}, ack=None)
        with self.assertRaisesRegex(Refused, "^explore_action_receipt$"):
            with _port(wire, media=None, acceptance_timing=True) as port:
                with port.actions[_NAME]():
                    pass
        with self.assertRaisesRegex(Refused, "^explore_action_receipt$"):
            _ = port.acceptance_timings

    def test_typed_gap_quarantines_observe_and_submit_but_closes_once(self):
        for media in ("audio", "visual"):
            with self.subTest(media=media):
                wire = _Wire({**_RECEIPT, media: _GAP})
                with _port(wire, media=media) as port:
                    self.assert_refused(port, "adapter_unavailable")
                    with self.assertRaisesRegex(Refused, "^explore_action_receipt$"):
                        port.observe()
                    self.assert_refused(port, "explore_action_receipt")
                    self.assertEqual(wire.writes, [_ACTION])
                port.close()
                self.assertEqual(wire.writes, [_ACTION, _CLOSE_1])
                self.assertTrue(wire.closed and wire.waited)

    def test_invalid_receipt_or_untyped_gap_does_not_authorize_close(self):
        for fields in ({"nonce": "wrong"}, {"step": 2}, {"state": "unknown"}, {"accepted": "other"},
                       {"enabled": [_NAME, _NAME]}, {"audio": {**_GAP, "reason": "other"}},
                       {"audio": {**_GAP, "cue": False}}, None):
            with self.subTest(fields=fields):
                wire = _Wire(b"" if fields is None else {**_RECEIPT, "audio": _GAP, **fields})
                with _port(wire) as port:
                    self.assert_refused(port, "explore_action_receipt")
                self.assertEqual(wire.writes, [_ACTION])
                self.assertFalse(wire.closed or wire.waited)
        # A legacy visual fallback may also mean malformed producer data.
        wire = _Wire({**_RECEIPT, "visual": {"status": "incomplete"}})
        with _port(wire, media="visual") as port:
            self.assert_refused(port, "adapter_unavailable")
        self.assertEqual(wire.writes, [_ACTION])
        self.assertFalse(wire.closed or wire.waited)

    def test_disconnect_after_a_typed_gap_never_writes_to_the_closed_pipe(self):
        wire = _Wire({**_RECEIPT, "audio": _GAP})
        with self.assertRaisesRegex(Refused, "^explore_action_receipt$"):
            with _port(wire) as port:
                self.assert_refused(port, "adapter_unavailable")
                wire.output.put(b"")
                port.receiver.join(timeout=1)
                self.assertFalse(port.receiver.is_alive())
        self.assertEqual(wire.writes, [_ACTION])
        self.assertFalse(wire.closed or wire.waited)

    def test_close_after_media_gap_still_requires_ack_eof_and_zero_exit(self):
        for outcome in ({"ack": None}, {"ack": {"step": 0}}, {"ack": {"nonce": "wrong"}},
                        {"trailer": _frame(_row("closed", 1))}, {"exit_code": 2}):
            with self.subTest(outcome=outcome):
                wire = _Wire({**_RECEIPT, "audio": _GAP}, **outcome)
                with self.assertRaisesRegex(Refused, "^explore_action_receipt$"):
                    with _port(wire) as port:
                        self.assert_refused(port, "adapter_unavailable")
                port.close()
                self.assertEqual(wire.writes, [_ACTION, _CLOSE_1])
                self.assertTrue(wire.closed)
                self.assertEqual(wire.waited, "exit_code" in outcome)


class ConfirmedUnpairedPruningTests(unittest.TestCase):
    """Only a current pair's known peer registry gap can save a restart."""

    def run_pair(self, *, left=None, right=None, registry=None, complete=False, stale=False,
                 refuse_close=False, continuous=True, prune=True, change_registry=False, **limits):
        left = left if left is not None else {"title":["activate","unpaired","opaque.unmapped"], "settled":[]}
        right = right if right is not None else {"title":["activate"],"settled":[]}
        starts, closed, acts = [], [], []
        counts = {"left":0,"right":0}
        def factory(side):
            @contextmanager
            def open_session():
                counts[side] += 1
                starts.append(side)
                graph = left if side == "left" else right
                handlers = (registry(side, counts[side]) if registry else
                            ({"activate","unpaired"} if side == "left" else {"activate"}))
                class Session:
                    header = {"schema":1,**_PROFILE[side],"status":"ready"}
                    scene, seen = "title", 0
                    def observe(self):
                        self.seen += 1
                        if change_registry and side == "right" and self.seen == 3:
                            self.actions["unpaired"] = partial(self.act,"unpaired")
                        if stale and side == "right" and self.seen == 2:
                            raise Refused("explore_view")
                        enabled = graph[self.scene]
                        return {"state":_state(self.scene),"enabled":enabled,"terminal":not enabled and complete,
                                "catalog_complete":complete}
                    @contextmanager
                    def act(self,name):
                        self_outer.assertIn(name,graph[self.scene])
                        acts.append((side,name))
                        self.scene="settled"
                        yield _stream(self.header,accepted_action(name),_state(self.scene),{"end":True})
                    def verify_retained_close(self):
                        self_outer.assertIn(side,closed)
                        if refuse_close and side == "right":
                            raise Refused("explore_action_receipt")
                self_outer=self
                session=Session()
                session.actions={name:partial(session.act,name) for name in handlers}
                try: yield session
                finally: closed.append(side)
            return open_session
        report=explore(_PROFILE,factory("left"),factory("right"),continuous=continuous,
                       report_extra_actions=True,prune_unpaired_actions=prune,**limits)
        return report,starts,closed,acts

    def test_known_peer_gap_preserves_unknown_and_avoids_reopening_for_unsupported(self):
        old, opens, _, calls = self.run_pair(prune=False,max_edges=2,max_depth=1)
        self.assertEqual(len(opens),6,old)
        self.assertEqual(calls,[("left","activate"),("right","activate")])
        report, opens, closes, calls = self.run_pair(max_edges=2,max_depth=1)
        self.assertEqual(opens,["left","right"],report)
        self.assertEqual(closes,["right","left"])
        self.assertEqual(calls,[("left","activate"),("right","activate")])
        self.assertEqual([r["path"] for r in report["results"]],[(),("activate",)])
        self.assertEqual(report["status"],"not_run")
        self.assertEqual(report["frontier"],[{"at":(),"kind":"unsupported_action","count":1},
            {"path":("unpaired",),"kind":"unsupported_action","side":"right"}])
        self.assertNotIn("opaque.unmapped",repr(report))
        self.assertEqual(report["results"][1]["action_window_status"],"pass")

    def test_partial_or_complete_missing_offer_with_peer_handler_is_not_pruned(self):
        graph={"title":["unpaired"],"settled":[]}
        for complete, reason in ((False,"action_catalog_incomplete"),(True,"action_missing")):
            # A complete empty terminal differs at root. A known other
            # peer offer isolates the action-missing check in that mode.
            report,_,_,acts=self.run_pair(left=graph,right={"title":["other"] if complete else [],"settled":[]},
                complete=complete,registry=lambda *_:{"unpaired","other"},max_edges=1,max_depth=1)
            self.assertEqual(acts,[])
            self.assertEqual(report["results"][-1]["first"],{"kind":reason,"side":"right"},report)
            self.assertNotIn({"path":("unpaired",),"kind":"unsupported_action","side":"right"},report["frontier"])

    def test_unstable_view_or_failed_cooperative_close_has_no_pruned_frontier(self):
        for fault in ({"stale":True},{"refuse_close":True}):
            report,_,_,acts=self.run_pair(left={"title":["unpaired"],"settled":[]},**fault,max_edges=0)
            self.assertEqual(acts,[])
            self.assertEqual(report["frontier"],[{"at":(),"kind":"blocked_branch"}],report)
            self.assertEqual(report["status"],"not_run")

    def test_pruned_registry_plan_is_replayed_not_assumed_constant(self):
        def registry(side, ordinal):
            return {"a","b","unpaired"} if side=="left" or ordinal>1 else {"a","b"}
        report,_,_,acts=self.run_pair(left={"title":["a","b","unpaired"],"settled":[]},
            right={"title":["a","b"],"settled":[]},registry=registry,max_edges=2,max_depth=1)
        self.assertEqual(acts,[])
        self.assertEqual([r["first"]["kind"] for r in report["results"][1:]],["replay_changed","replay_changed"],report)
        self.assertIn({"path":("unpaired",),"kind":"unsupported_action","side":"right"},report["frontier"])

    def test_changed_same_view_registry_does_not_send_retained_child(self):
        report,_,_,acts=self.run_pair(change_registry=True,max_edges=2,max_depth=1)
        self.assertEqual(acts,[])
        self.assertEqual(report["results"][-1]["first"],{"kind":"action_view_changed"},report)
        self.assertEqual(report["results"][-1]["path"],("activate",))

    def test_budget_and_ambiguity_are_not_silently_consumed_or_pruned(self):
        report,_,_,acts=self.run_pair(max_edges=0)
        self.assertEqual(acts,[])
        self.assertIn({"path":("activate",),"kind":"edge_limit"},report["frontier"])
        self.assertIn({"path":("unpaired",),"kind":"unsupported_action","side":"right"},report["frontier"])
        report,_,_,acts=self.run_pair(left={"title":["unpaired","unpaired"],"settled":[]},max_edges=1,max_depth=1)
        self.assertEqual(acts,[])
        self.assertEqual(report["results"][-1]["path"],("unpaired",))
        self.assertNotIn({"path":("unpaired",),"kind":"unsupported_action","side":"right"},report["frontier"])
        report,_,_,acts=self.run_pair(left={"title":["unpaired"],"settled":[]},
            right={"title":["unpaired","unpaired"],"settled":[]},max_edges=1,max_depth=1)
        self.assertEqual(acts,[])
        self.assertEqual(report["results"][-1]["path"],("unpaired",))
        self.assertNotIn({"path":("unpaired",),"kind":"unsupported_action","side":"right"},report["frontier"])
        with self.assertRaisesRegex(Refused,"^explore_prune_option$"):
            explore(_PROFILE,None,None,prune_unpaired_actions=True)


if __name__ == "__main__":
    unittest.main()
