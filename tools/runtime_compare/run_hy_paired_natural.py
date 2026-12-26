"""Run the checked-in original and Godot SR01 natural or first-L GREAT probes."""
import argparse
import ctypes as C
from ctypes import wintypes as W
import hashlib
from importlib.util import find_spec
import json
import os
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import tempfile
from threading import Event, Thread
from time import monotonic, monotonic_ns, sleep
import zipfile

from compare_hy_first_l_frames import (TraceError, analyze, compare, summarize_keyed_observation,
                                       validate, _obj)
from hy_paired_evidence import PairEvidence, TRACE_PREFIX
from native.hy_sr_canvas import KEYED_OPTICS_WITNESSES
from native.hy_sr_freeplay_navigation import (
    SELECTOR_HOVER_REFUSALS, is_selector_hover_probe_phase, selector_diagnostic)
from native.hy_sr_ui_pump import INSTALL_REFUSALS as UI_INSTALL_REFUSALS
from native.hy_sr_rhythm import (COARSE_OBSERVATION, HIT_PHASE_PREFIX, INSTALL_REFUSALS, KEYED_ADMISSION_PREFIX,
                                 KEYED_OBSERVED, OPPORTUNITY_STATES, hit_phase_marker, keyed_admission)
from run_hy_port_authored_smoke import HOME_KEYS, isolated_env

ROOT = Path(__file__).resolve().parents[2]
HERE = Path(__file__).resolve().parent
DRIVER = "res://tools/runtime_compare/drivers/hy_rhythm_natural.gd"
GREAT_DRIVER = "res://tools/runtime_compare/drivers/hy_rhythm_first_hit.gd"
GREAT_ENV = "URGAL_HY_PAIR_FIRST_L_GREAT"
GREAT_REQUEST_ENV = "HY_PAIRED_FIRST_L_GREAT"
OBSERVE_GREAT_REQUEST_ENV = "HY_PAIRED_FIRST_L_OBSERVATION"
OBSERVE_GREAT_ENV = "URGAL_HY_PAIR_FIRST_L_OBSERVATION"
GREAT_RECEIPT = b"HY_PAIR_FIRST_L_RECEIPT="
GREAT_EDGE = {"original": b"buffered_edge", "godot": b"viewport_edge"}
ORIGINAL_GREAT = {"trigger": "buffered_edge", "tier": 3, "score_before": 0,
                  "score_after": 35, "motion": "unresolved"}
PREFIX = TRACE_PREFIX
# Same routed prefix, so bounded stdout logs never retain the scalar payload.
OBSERVED_PREFIX = TRACE_PREFIX + b"observation:"
OPTICS_WITNESS_PREFIX = TRACE_PREFIX + b"optical-witness:"
OBSERVED_MOTION_ISSUES = frozenset({
    "frame_sequence_gap", "producer_reported_gap", "baseline_frame_missing", "temporal_coverage_missing",
    "baseline_note_unverified", "note_sample_unobserved", "flat_followup_short",
    "visual_precedes_judgment", "return_unverified", "note_sample_unobserved_after_recovery",
})
EVENTS = tuple(b"HY_PAIR_WINDOW=" + label for label in (b"ready", b"open", b"closed"))
CHILD_PHASE = b"HY_PAIR_CHILD="
GODOT_RESULT = b"HY_RHYTHM_PORT="
GODOT_GREAT_RESULT = b"HY_RHYTHM_PORT_KEY="
OPTICS_DIAGNOSTIC_ENV = "URGAL_HY_PAIR_OPTICS_DIAGNOSTIC"
OPPORTUNITY_ENV = "URGAL_HY_PAIR_FIRST_L_OPPORTUNITY"
OPPORTUNITY_PREFIX = b"HY_PAIR_FIRST_L_OPPORTUNITY="
KEYED_FAILURE_PHASES = frozenset({"first_l_opportunity_unavailable", "first_l_dispatch_refused",
                                   "first_l_receipt_unverified", "first_l_observer_clock_unavailable"})
CHILD_PHASES = frozenset({
    "worker_job_refused", "worker_launch_gate_timeout", "worker_launch_admitted",
    "godot_start", "godot_launch_unavailable", "canvas_references_verified",
    "attach", "wait_title", "wait_selector", "wait_first_timeout",
    "paired_start_unavailable",
    "waiting_free_play", "free_play_entered", "perform_verified", "context_unavailable",
    "trial_mismatch", "phase_unobserved", "trial_unobserved", "closed",
    "host_unavailable", "provider_unavailable", "paired_child_unavailable",
    "canvas_scope_unavailable", "stock_fixture_unverified", "canvas_references_unavailable",
    "site_unavailable", "title_input_refused", "title_target_unavailable",
    "free_play_selector_input_refused", "free_play_selector_target_unavailable",
    "perform_not_reached", "timeout_unobserved", "observer_refused", "perform_unobserved",
    "canvas_packet_unavailable", "capture_refused", "first_l_opportunity_unavailable",
    "first_l_dispatch_refused", "first_l_receipt_unverified",
    "first_l_realtime_api_unavailable", "first_l_winmm_api_unavailable", "first_l_observer_clock_unavailable",
}) | INSTALL_REFUSALS | UI_INSTALL_REFUSALS
GODOT_FAILURES = frozenset({
    "paired_configuration", "configuration", "fixture", "boot", "title", "selector",
    "paired_start_unavailable", "play", "playback", "render", "chart", "render_trace_unavailable",
    "session", "pre_timeout", "timeout_unverified", "timeout_unobserved",
})
PORT_FILES = ("SR.exe", "SR.pak", "Script.pak", "Song/SR01/Key.pak",
              "Song/SR01/Song.pak", "Song/SR01/song.adp")
MAX_OUTPUT = 128 * 1024
PAIR_TIMEOUT = 290
# Members of the 4.7 Windows ZIP pinned in native-runtime-profile.yml.
# Keep these installed-file pins in lockstep with that archive pin.
GODOT_CONSOLE = "Godot_v4.7-stable_win64_console.exe"
GODOT_BINARIES = {
    GODOT_CONSOLE: (198152, "d8055fb8c7e7f5010d7439ec69be051554055dae55a265f8647bd7301c34161c"),
    "Godot_v4.7-stable_win64.exe": (178485256, "b2ca888d5115a6cedee564764a2ee494a625f2ec2edbabd010fe33c9a88a6bf8"),
}
WORKER_ENV = {key.upper() for key in HOME_KEYS} | {
    "PATH", "PATHEXT", "SYSTEMROOT", "SYSTEMDRIVE", "WINDIR", "COMSPEC", "OS",
    "NUMBER_OF_PROCESSORS", "PROCESSOR_ARCHITECTURE", "SESSIONNAME",
}



def _win_api():
    api = C.WinDLL("kernel32", use_last_error=True)
    for name, result, args in (
        ("CreateJobObjectW", W.HANDLE, [C.c_void_p, W.LPCWSTR]),
        ("OpenProcess", W.HANDLE, [W.DWORD, W.BOOL, W.DWORD]),
        ("AssignProcessToJobObject", W.BOOL, [W.HANDLE, W.HANDLE]),
        ("IsProcessInJob", W.BOOL, [W.HANDLE, W.HANDLE, C.POINTER(W.BOOL)]),
        ("TerminateJobObject", W.BOOL, [W.HANDLE, W.UINT]),
        ("CloseHandle", W.BOOL, [W.HANDLE]),
        ("GetFileType", W.DWORD, [W.HANDLE]),
    ):
        fn = getattr(api, name)
        fn.restype, fn.argtypes = result, args
    return api


def _assign(api, job, pid):
    # The PID comes exclusively from Popen or the owned, still-suspended
    # Frida launch. No process lookup by game name or unrelated cleanup.
    process = api.OpenProcess(0x1101, False, pid)  # QUOTA | QUERY_LIMITED | TERMINATE
    if not process:
        return False
    try:
        assigned = W.BOOL()
        return bool(api.IsProcessInJob(process, job, C.byref(assigned)) and assigned.value
                    or api.AssignProcessToJobObject(job, process))
    finally:
        api.CloseHandle(process)


class _Job:
    def __init__(self):
        self.api = _win_api()
        self.handle = self.api.CreateJobObjectW(None, None)
        if not self.handle:
            raise OSError("job_unavailable")
        try:
            os.set_handle_inheritable(self.handle, True)
        except OSError:
            self.api.CloseHandle(self.handle)
            raise

    def options(self):
        return {"startupinfo": subprocess.STARTUPINFO(
            lpAttributeList={"handle_list": [self.handle]})}

    def add(self, pid):
        return _assign(self.api, self.handle, pid)

    def close(self):
        try:
            if not self.api.TerminateJobObject(self.handle, 2):
                raise C.WinError()
        finally:
            self.api.CloseHandle(self.handle)


class _Output:
    def __init__(self, pipe, side, evidence=None, *, keyed=False, observational=False):
        self.events, self.packets = [], []
        self.keyed = keyed
        self.observational = observational
        self.great_receipt = False
        self.optics_witness = None
        self.side = side
        self.evidence = evidence
        self.log = evidence.stream(side, "stdout") if evidence is not None else None
        self.stderr_owned = False
        self.selector = {}
        self.key_admission = None
        self.hit_phase = None
        self.opportunity = None
        self.selector_at = None
        self.play_released_at = None
        self.phase = None
        self.fault = self.eof = False
        self.done = Event()
        Thread(target=self._read, args=(pipe,), daemon=True).start()

    def _read(self, pipe):
        size = 0
        eof = False
        try:
            with pipe:
                while line := pipe.readline(MAX_OUTPUT + 1):
                    if self.log is not None:
                        self.log.feed(line)
                    size += len(line)
                    if size > MAX_OUTPUT:
                        self.fault = True
                        continue
                    if not line.endswith(b"\n"):
                        self.fault = True  # do not accept a partial terminal record
                        continue
                    line = line.rstrip(b"\r\n")
                    if line in EVENTS:
                        i = len(self.events)
                        if i >= len(EVENTS) or line != EVENTS[i]:
                            self.fault = True
                        else:
                            self.events.append(monotonic_ns())
                            self._phase(("selector_ready", "capture_open", "capture_closed")[i])
                    elif line.startswith(CHILD_PHASE):
                        value = line[len(CHILD_PHASE):].decode("ascii", errors="replace")
                        if value in CHILD_PHASES:
                            self._phase(value)
                        elif self.keyed and self.side == "original" and value.startswith(KEYED_ADMISSION_PREFIX):
                            # A duplicate, misplaced or malformed diagnostic is never usable.
                            if (self.key_admission is None and self.play_released_at is not None
                                    and self.phase != "closed" and self.phase not in KEYED_FAILURE_PHASES):
                                self.key_admission = keyed_admission(value) or False
                            else:
                                self.key_admission = False
                        elif self.keyed and value.startswith(HIT_PHASE_PREFIX):
                            qualified = len(self.events) == 3
                            if self.side == "original":
                                qualified &= (self.play_released_at is not None and self.observational
                                              and self.key_admission is None)
                            else:
                                qualified &= self.great_receipt and len(self.packets) == 1
                            self.hit_phase = (hit_phase_marker(self.side, value) or False
                                              if self.hit_phase is None and qualified else False)
                        elif self.side == "original" and self.events:
                            self._selector_refusal(value)
                    elif self.keyed and self.side == "godot" and line.startswith(GODOT_GREAT_RESULT):
                        value = line[len(GODOT_GREAT_RESULT):].decode("ascii", errors="replace")
                        if value in GODOT_FAILURES or value in ("great_window_unobserved", "key_unobserved",
                                "prior_note", "same_row_award_unverified", "draw_unsubmitted", "glyph_before_unresolved"):
                            self._phase("godot_" + value)
                    elif line.startswith(GODOT_RESULT):
                        value = line[len(GODOT_RESULT):].decode("ascii", errors="replace")
                        if value in GODOT_FAILURES:
                            self._phase("godot_" + value)
                    elif self.side == "original" and line.startswith(OPPORTUNITY_PREFIX):
                        value = line[len(OPPORTUNITY_PREFIX):].decode("ascii", errors="replace")
                        self.opportunity = (value if self.opportunity is None and len(self.packets) == 1
                                            and value in OPPORTUNITY_STATES else "refused")
                    elif self.keyed and line.startswith(GREAT_RECEIPT):
                        if (self.observational or self.great_receipt or len(self.events) != 3 or len(self.packets) != 1
                                or line[len(GREAT_RECEIPT):] != GREAT_EDGE[self.side]):
                            self.fault = True
                        else:
                            self.great_receipt = True
                    elif line.startswith(OPTICS_WITNESS_PREFIX):
                        if self.observational and self.side == "original":
                            value = line[len(OPTICS_WITNESS_PREFIX):].decode("ascii", errors="replace")
                            self.optics_witness = (value if self.optics_witness is None and len(self.packets) == 1
                                                   and value in KEYED_OPTICS_WITNESSES and self.phase == "closed"
                                                   else False)
                        else:
                            self.fault = True
                    elif line.startswith(PREFIX):
                        observed = line.startswith(OBSERVED_PREFIX)
                        if (self.observational != observed or self.packets or len(self.events) != 3
                                or (observed and (self.evidence is None or self.phase != "closed"))):
                            self.fault = True
                        else:
                            self.packets.append(line[len(OBSERVED_PREFIX if observed else PREFIX):])
                eof = True
        except OSError:
            self.fault = True
        finally:
            if self.log is not None:
                self.log.finish(eof)
            self.eof = eof
            self.done.set()

    def _phase(self, phase):
        self.phase = phase
        if self.evidence is not None:
            self.evidence.phase(self.side, phase)

    def _selector_refusal(self, category):
        detail = selector_diagnostic(category)
        if detail is None or self.selector is None:
            return
        if self.evidence is not None:
            self.evidence.phase(self.side, category)
        if "reason" in detail:
            self.selector_at = monotonic_ns()
            self.selector = detail if not self.selector else None  # conflicting refusal receipts
        elif self.selector.get("reason") in SELECTOR_HOVER_REFUSALS:
            if "hover" in self.selector:
                self.selector = None
            else:
                self.selector.update(detail)

    def packet(self):
        if len(self.packets) != 1 or self.fault:
            raise TraceError("packet_missing")
        packet = json.loads(self.packets[0], object_pairs_hook=_obj)
        if type(packet) is not dict or "records" not in packet:
            raise TraceError("packet_unverified")
        return packet

    def natural_trace(self, side):
        packet = self.packet()
        header = {k: v for k, v in packet.items() if k != "records"}
        trace = validate(header, packet["records"])
        # Scope is narrow; an absent/failed receipt is not a natural zero.
        if (trace[0] != side or trace[3] != 0 or "input_received" in trace[2]
                or not {"judgment", "window_end"} <= trace[2].keys()):
            raise TraceError("natural_route_unverified")
        return trace

    def great_trace(self, side):
        packet = self.packet()
        trace = validate({k: v for k, v in packet.items() if k != "records"}, packet["records"])
        source, _, anchors, score, _ = trace
        if (self.observational or not self.great_receipt or source != side or type(score) is not int or score != 35
                or anchors.keys() != {"input_received", "judgment", "window_end"}
                or not anchors["input_received"] <= anchors["judgment"] < anchors["window_end"]):
            raise TraceError("great_route_unverified")
        return trace


def _original_observation_candidate(out):
    """Check terminal records; before EOF this qualifies only a pending read."""
    admission = out.key_admission
    if (not out.observational or out.fault or out.great_receipt
            or out.phase != "first_l_receipt_unverified" or type(admission) is not dict
            or out.play_released_at is None or len(out.events) != 3
            or not out.events[0] <= out.play_released_at <= out.events[1] < out.events[2]
            or any(admission.get(k) != v for k, v in (("host", "delivered_fresh"), ("source", "offered"),
                                                             ("dispatch", "submitted"), ("submission", "returned_full")))):
        return None
    packet = out.packet()
    trace = validate({k: v for k, v in packet.items() if k != "records"}, packet["records"])
    source, frames, anchors, score, _ = trace
    if (source != "original" or score != 35 or anchors.keys() != {"input_received", "judgment", "window_end"}
            or not anchors["input_received"] < anchors["judgment"] < anchors["window_end"]
            or not frames or frames[-1][0] != anchors["window_end"]):
        return None
    optical = analyze(trace)
    motion, issues = optical.get("motion"), optical.get("issues")
    if (type(motion) is not str or admission["native"] != KEYED_OBSERVED.get(motion)
            or type(issues) is not list or len(issues) > 2
            or any(type(issue) is not str or issue not in OBSERVED_MOTION_ISSUES for issue in issues)):
        return None
    return packet, issues


def _closed_original_observation(out):
    """Validate an already-closed source observation, without archiving it."""
    if not out.done.is_set() or not out.eof:
        return None
    return _original_observation_candidate(out)


def _retain_original_observation(out, evidence):
    """Archive a completed observation, never a strict input or parity result."""
    closed = _closed_original_observation(out)
    if closed is None:
        return None
    packet, issues = closed
    evidence.trace("original", packet)
    return issues


def _closed_godot_observation(out, released):
    """A peer's actual typed trace and complete receipt-window boundaries."""
    if (not out.done.is_set() or not out.eof or out.fault or out.phase != "capture_closed"
            or released is None or len(out.events) != 3
            or not out.events[0] <= released <= out.events[1] < out.events[2]):
        raise TraceError("window_markers_unverified")
    return out.great_trace("godot")


def _unavailable(reason):
    return {"status": "not_run", "reason": reason}, 2


class _StageError(Exception):
    def __init__(self, stage, cause):
        self.stage, self.cause = stage, cause


def _cause(error):
    # Nothing from the exception's text, filename, or argv reaches the log.
    if isinstance(error, (subprocess.TimeoutExpired, TimeoutError)):
        return "timeout"
    if isinstance(error, PermissionError):
        return "access_denied"
    if isinstance(error, FileNotFoundError):
        return "missing"
    if isinstance(error, zipfile.BadZipFile):
        return "invalid_archive"
    if isinstance(error, ValueError):
        return "invalid"
    return "system_error"


def _at(stage, call):
    try:
        return call()
    except (OSError, ValueError, RuntimeError, zipfile.BadZipFile, subprocess.SubprocessError) as error:
        raise _StageError(stage, _cause(error)) from None


def _failed_stage(error):
    return {"status": "not_run", "reason": error.stage, "cause": error.cause}, 2


def _after_cleanup(outcome, problems):
    if not problems:
        return outcome
    result, _ = outcome
    failure = {"status": "cleanup_unverified", "reason": "owned_cleanup_unverified",
               "cleanup": problems}
    if result.get("status") == "cleanup_unverified":
        failure.update(result)
        failure["cleanup"] = result["cleanup"] + problems
    elif "scores" in result:
        # Comparison evidence remains useful; the canary requires owned cleanup.
        failure["observation"] = {k: v for k, v in result.items() if k != "original_first_l_opportunity"}
    else:
        failure["prior_failure"] = result
    return failure, 2


def _cleanup_processes(job, procs, outputs):
    problems = []

    def attempt(phase, call):
        try:
            call()
        except (OSError, ValueError, subprocess.SubprocessError) as error:
            problems.append({"phase": phase, "cause": _cause(error)})

    if job is not None:
        attempt("job_close", job.close)
    for side, p in procs.items():
        attempt(side + "_terminate", lambda: p.kill() if p.poll() is None else None)
    for side, p in procs.items():
        attempt(side + "_wait", lambda: p.wait(timeout=3))
        # A reader normally owns the pipe, including error paths.
        if side not in outputs:
            attempt(side + "_pipe_close", p.stdout.close)
        if p.stderr is not None and (side not in outputs or not outputs[side].stderr_owned):
            attempt(side + "_stderr_close", p.stderr.close)
    return problems


def _run_pair(specs, gate, *, timeout=PAIR_TIMEOUT, progress=lambda _phase: None, evidence=None, keyed=False):
    """Only main supplies the fixed checked-in Windows worker commands."""
    procs, outputs = {}, {}
    job = None
    try:
        job = _at("job_create", _Job) if os.name == "nt" else None
        outcome = _collect_pair(specs, gate, timeout, job, procs, outputs, progress, evidence, keyed)
    except _StageError as error:
        outcome = _failed_stage(error)
    finally:
        before = {side: proc.returncode for side, proc in procs.items()}
        # Job termination can itself close inherited pipes. An observational
        # trace must have reached natural EOF before this cleanup boundary.
        natural_eof = {side: out.done.is_set() and out.eof for side, out in outputs.items()}
        problems = _cleanup_processes(job, procs, outputs)
        if evidence is not None:
            for side, proc in procs.items():
                evidence.exits[side] = {"before_cleanup": before[side], "after_cleanup": proc.returncode}
    if outcome[0].get("reason") == "original_child_failed" and (original := outputs.get("original")):
        # The worker's descendant may still have held stdout when the
        # worker exited. Wait for a bounded post-cleanup drain before
        # deciding whether its diagnostic (not the comparison) is usable.
        original.done.wait(timeout=.25)
        if (original.play_released_at is not None and original.done.is_set() and not original.fault
                and original.selector and original.selector_at >= original.play_released_at
                and original.phase == "free_play_selector_input_refused"):
            outcome[0]["original_selector"] = dict(original.selector)
        if (keyed and not problems and original.done.is_set() and not original.fault
                and original.phase in KEYED_FAILURE_PHASES and original.key_admission):
            observed = specs["original"][2].get(OBSERVE_GREAT_ENV) == "1"
            if observed or original.key_admission["native"] not in KEYED_OBSERVED.values():
                admission = dict(original.key_admission)
                if not observed or not original.eof or original.phase != "first_l_receipt_unverified":
                    admission.pop("receipt_stage", None)
                    admission.pop("base_score_envelope", None)
                elif before.get("original") != 2 or procs["original"].returncode != 2:
                    # A killed or crashing worker cannot close a base score
                    # envelope, even if it already wrote a diagnostic phase.
                    admission.pop("base_score_envelope", None)
                coarse_advisory = admission.get("clock_relation") == COARSE_OBSERVATION
                coarse_closed = None
                if coarse_advisory:
                    if (not natural_eof.get("original") or original.phase != "first_l_receipt_unverified"
                            or before.get("original") != 2 or procs["original"].returncode != 2):
                        admission.pop("clock_relation", None)
                        admission.pop("host_attributed", None)
                        admission.update(source="unobserved", native="unobserved")
                    else:
                        try:
                            coarse_closed = _closed_original_observation(original)
                        except (TraceError, ValueError, RecursionError):
                            pass
                        if coarse_closed is None and admission["native"] in (
                                KEYED_OBSERVED["observed_flat"], KEYED_OBSERVED["observed_excursion_return"]):
                            # Native hit does not by itself qualify motion.
                            admission["native"] = KEYED_OBSERVED["inconclusive"]
                elif observed and not natural_eof.get("original") and admission["native"] in KEYED_OBSERVED.values():
                    admission.update(source="unobserved", native="unobserved")
                outcome[0]["original_key_admission"] = admission
                if observed and original.key_admission["host"] == "delivered_fresh":
                    outcome[0]["trial"] = "first_l_observation"
                    if (evidence is not None and natural_eof.get("original")
                            and before.get("original") == procs["original"].returncode == 2):
                        try:
                            if coarse_advisory:
                                issues = None
                                if coarse_closed is not None:
                                    packet, issues = coarse_closed
                                    evidence.trace("original", packet)
                            else:
                                issues = _retain_original_observation(original, evidence)
                        except (TraceError, ValueError, RecursionError):
                            issues = None
                        if issues is not None:
                            outcome[0]["original_motion_issues"] = issues
                            if "note_sample_unobserved" in issues and original.optics_witness:
                                outcome[0]["original_first_unknown_optics"] = original.optics_witness
    if evidence is not None:
        for side, out in outputs.items():
            if out.done.is_set() and not out.observational:
                try:
                    if side == "godot" and keyed and outputs["original"].observational:
                        # An EOF obtained by terminating a still-running peer
                        # cannot authenticate an independently closed action.
                        if not natural_eof.get(side) or before.get(side) != 0 or procs[side].returncode != 0:
                            continue
                        _closed_godot_observation(out, outputs["original"].play_released_at)
                    evidence.trace(side, out.packet())
                except (TraceError, ValueError, RecursionError):
                    pass  # Keep valid peers independently; never archive rejected records.
        if (not problems and outcome[0].get("godot_observation") == {"status": "observed_trace_only"}
                and evidence.traces.keys() == {"original", "godot"}):
            try:
                optics = summarize_keyed_observation(evidence.traces["original"], evidence.traces["godot"])
            except (ValueError, RecursionError):
                pass  # No summary without two valid, independently closed sources.
            else:
                outcome[0]["keyed_motion_observation"] = {"status": "observed_trace_only", **optics}
                if all(optics[k] == "observed_excursion_return" for k in ("original_motion", "godot_motion")):
                    phase = {side: out.hit_phase or {"status": "unobserved"} for side, out in outputs.items()}
                    if any(out.hit_phase for out in outputs.values()):
                        outcome[0]["hit_phase_observation"] = phase
    if outcome[1] == 2 and "scores" not in outcome[0]:
        phases = {side: out.phase for side, out in outputs.items() if out.phase is not None}
        if phases:
            outcome[0]["last_child_phase"] = phases
    if (not keyed and not problems and "scores" in outcome[0] and evidence is not None
            and specs["original"][2].get(OPPORTUNITY_ENV) == "1"):
        outcome[0]["original_first_l_opportunity"] = outputs["original"].opportunity or "refused"
    return _after_cleanup(outcome, problems)


def _collect_pair(specs, gate, timeout, job, procs, outputs, progress, evidence, keyed=False):
    for side, (argv, cwd, env) in specs.items():
        if job is not None:
            env = {**env, "URGAL_HY_PAIR_JOB": str(job.handle)}
        p = procs[side] = _at(side + "_spawn", lambda: subprocess.Popen(
            argv, cwd=cwd, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
            stderr=subprocess.PIPE if evidence is not None else subprocess.DEVNULL,
            **(job.options() if job else {})))
        if job is not None and not _at(side + "_job_assign", lambda: job.add(p.pid)):
            return _unavailable(side + "_job_unavailable")
        observed = keyed and side == "original" and env.get(OBSERVE_GREAT_ENV) == "1"
        outputs[side] = _at(side + "_pipe_start", lambda: _Output(
            p.stdout, side, evidence, keyed=keyed, observational=observed))
        if evidence is not None:
            def start_stderr():
                log = evidence.stream(side, "stderr")
                Thread(target=log.drain, args=(p.stderr,), daemon=True).start()

            _at(side + "_stderr_start", start_stderr)
            outputs[side].stderr_owned = True
    deadline = monotonic() + timeout
    _at("launch_gate", lambda: (gate / "launch").touch(exist_ok=False))
    progress("workers_launched")
    released = None
    original_observed = False

    def unavailable(reason):
        if not original_observed:
            return _unavailable(reason)
        # This source deliberately failed the strict receipt. Report the
        # independent peer's outcome, never reinterpret the pair as a pass.
        result, code = _unavailable("original_child_failed")
        result["godot_observation"] = {"status": "not_run", "reason": reason}
        return result, code

    while True:
        codes = {side: _at(side + "_poll", p.poll) for side, p in procs.items()}
        for side, code in codes.items():
            if side == "original" and original_observed:
                continue  # already exited 2, fully drained and independently verified
            if code not in (None, 0):
                out = outputs[side]
                bounded = out.observational or original_observed
                out.done.wait(timeout=min(.1, max(0., deadline - monotonic())) if bounded else .1)
                if side == "original" and code == 2 and evidence is not None and out.observational:
                    try:
                        if not out.done.is_set() and _original_observation_candidate(out) is not None:
                            # An exited worker can have a complete terminal packet
                            # while an inherited pipe or scheduled reader still
                            # awaits EOF. Preserve this same peer and deadline;
                            # a late duplicate, malformed or non-EOF tail cannot
                            # qualify the source on the provisional packet.
                            out.done.wait(timeout=max(0., deadline - monotonic()))
                        original_observed = _closed_original_observation(out) is not None
                    except (TraceError, ValueError, RecursionError):
                        original_observed = False
                    if original_observed:
                        # The native buffered hit and its optical packet are
                        # valid despite unprovable request attribution. Let the
                        # same healthy Godot owner finish, with no new input or
                        # deadline. Incomplete/malformed source exits do not wait.
                        continue
                return unavailable(side + "_child_failed")
            if outputs[side].fault:
                return unavailable(side + "_output_unverified")
        if not released and all(len(o.events) >= 1 for o in outputs.values()):
            released = monotonic_ns()
            outputs["original"].play_released_at = released
            _at("play_gate", lambda: (gate / "go").touch(exist_ok=False))
            progress("paired_play_released")
        if original_observed:
            remaining = deadline - monotonic()
            if remaining <= 0:
                return unavailable("capture_timeout")
            peer = outputs["godot"]
            if codes["godot"] == 0 and peer.done.is_set():
                try:
                    _closed_godot_observation(peer, released)
                except (TraceError, ValueError, RecursionError):
                    return unavailable("godot_trace_unverified")
                result, code = _unavailable("original_child_failed")
                result["godot_observation"] = {"status": "observed_trace_only"}
                return result, code
            sleep(min(.01, remaining))
            continue
        if all(code == 0 for code in codes.values()) and all(o.done.is_set() for o in outputs.values()):
            break
        if monotonic() >= deadline:
            return _unavailable("capture_timeout" if released else "selector_ready_timeout")
        sleep(.01)
    traces = {}
    for side in ("original", "godot"):
        try:
            out = outputs[side]
            traces[side] = out.great_trace(side) if keyed else out.natural_trace(side)
        except (TraceError, ValueError, RecursionError):
            return _unavailable(side + "_trace_unverified")
    verdict = compare(*traces.values())
    if not released or any(len(o.events) != 3 or not o.events[0] <= released <= o.events[1]
                           for o in outputs.values()):
        return _unavailable("window_markers_unverified")
    progress("paired_traces_verified")
    start = max(o.events[1] for o in outputs.values())
    end = min(o.events[2] for o in outputs.values())
    overlap_us = max(0, (end - start) // 1000)
    relation = verdict["relation"]
    if not overlap_us:
        relation = "host_observation_overlap_unverified"
    result = {"status": relation, "host_receipt_overlap_us": overlap_us,
              "scores": {side: verdict[side]["score_delta"] for side in outputs},
              "motion": {side: verdict[side]["motion"] for side in outputs},
              "issues": {side: verdict[side]["issues"] for side in outputs}}
    if keyed:
        result["trial"] = "first_l_great"
        result["key_receipts"] = {side: GREAT_EDGE[side].decode("ascii") for side in outputs}
        # Existing comparison owns bracket overlap and the 175 ms flat rule.
        # No trace times, displacements, input phase or pixel data leaves here.
    if verdict["visual_limits"]:
        result["visual_limits"] = verdict["visual_limits"]
    return result, {"no_resolved_difference_observed": 0, "observed_difference": 1,
                    "observed_timing_difference": 1,
                    "natural_judgment_agrees_visual_unverified": 3}.get(relation, 2)


def _wait(gate, name, seconds):
    until = monotonic() + seconds
    while not (gate / name).is_file():
        if monotonic() >= until:
            return False
        sleep(.01)
    return True


def _mark(name):
    print("HY_PAIR_WINDOW=" + name, flush=True)


def _child_phase(category):
    if type(category) is str and (category in CHILD_PHASES or selector_diagnostic(category) is not None
                                  or is_selector_hover_probe_phase(category) or keyed_admission(category) is not None
                                  or hit_phase_marker("original", category) is not None):
        # Only the coordinator's verified fixed diagnostics leave child stdout.
        print(CHILD_PHASE.decode("ascii") + category, flush=True)


def _original(gate, game, reader, api, job, *, optics_diagnostics=False,
              first_l_opportunity=False, keyed=False, observational=False):
    from capture_hy_rhythm_natural import capture
    from native.hy_sr_canvas import CanvasCollector

    class PairedCanvas(CanvasCollector):
        opened, closed = False, False

        def accept(self, message, data):
            handled = super().accept(message, data)
            if handled and not self.opened and self.summary()["handoffs"]:
                self.opened = True
                _mark("open")
            if handled and self.opened and not self.closed and self.done.is_set():
                self.closed = True
                _mark("closed")
            return handled

    def paired_start():
        _mark("ready")
        return _wait(gate, "go", PAIR_TIMEOUT)

    canvas = PairedCanvas(optics_diagnostics=optics_diagnostics, defer_optics=keyed,
                          keyed_optics_diagnostics=observational, observe_perform_tail=observational)
    keyed_options = {"first_l_keyed": True} if keyed else {}
    observed_packet = None

    def retain(packet):
        nonlocal observed_packet
        observed_packet = packet

    if observational:
        if not keyed:
            _child_phase("canvas_scope_unavailable")
            return 2
        keyed_options.update(first_l_keyed_observation=True, retain_observed_trace=retain)
    verdict, failure = capture(game, _child_phase, canvas=canvas, canvas_reader=reader,
                               paired_start=paired_start, own_child=lambda pid: _assign(api, job, pid),
                               first_l_opportunity=first_l_opportunity, **keyed_options)
    optics_witness = canvas.keyed_optics_diagnostic() if observed_packet is not None else None
    if keyed and (verdict is None or observational):
        canvas.cancel_deferred_optics()
    if observational and verdict is not None:
        _child_phase("first_l_receipt_unverified")
        return 2  # Never let an observed-only worker emit a strict key receipt.
    if observational and failure == "first_l_receipt_unverified" and observed_packet is not None:
        print(OBSERVED_PREFIX.decode("ascii") + json.dumps(observed_packet, separators=(",", ":")), flush=True)
        if optics_witness in KEYED_OPTICS_WITNESSES:
            print(OPTICS_WITNESS_PREFIX.decode("ascii") + optics_witness, flush=True)
    packet = canvas.packet() if verdict is not None else None
    if packet is None:
        _child_phase(failure if failure in CHILD_PHASES else
                     "canvas_packet_unavailable" if verdict is not None else "capture_refused")
        return 2
    if keyed and (verdict != ORIGINAL_GREAT or not all(type(verdict[k]) is int
            for k in ("tier", "score_before", "score_after"))):
        _child_phase("first_l_receipt_unverified")
        return 2
    print(PREFIX.decode("ascii") + json.dumps(packet, separators=(",", ":")), flush=True)
    if keyed:
        print((GREAT_RECEIPT + GREAT_EDGE["original"]).decode("ascii"), flush=True)
    if first_l_opportunity:
        status = verdict.get("opportunity")
        if type(status) is str and status in OPPORTUNITY_STATES:
            print(OPPORTUNITY_PREFIX.decode("ascii") + status, flush=True)
    if (optics_diagnostics and sys.stderr is not None
            and (diagnostic := canvas.optics_diagnostic()) is not None):
        try:
            # Only the coordinator with private evidence enables this; stderr
            # goes to the existing bounded sealed stream, not the verdict.
            sys.stderr.write("HY_PAIR_ORIGINAL_OPTICS=" + json.dumps(diagnostic, separators=(",", ":")) + "\n")
            sys.stderr.flush()
        except (OSError, ValueError):
            pass  # An unavailable diagnostic cannot invalidate the captured trace.
    return 0


def _worker(role, gate, thing, reader):
    # A worker is only reached with an inherited job handle and the unique
    # gate from this parent. No flag is available on a standalone stock run.
    if os.name != "nt" or not gate.is_absolute() or not sys.stdout:
        return 2
    import msvcrt
    api, job = _win_api(), int(os.environ.get("URGAL_HY_PAIR_JOB", "0"))
    if api.GetFileType(msvcrt.get_osfhandle(sys.stdout.fileno())) != 3:  # FILE_TYPE_PIPE
        return 2
    assigned = W.BOOL()
    if not job or not api.IsProcessInJob(W.HANDLE(-1), job, C.byref(assigned)) or not assigned.value:
        _child_phase("worker_job_refused")
        return 2
    if not _wait(gate, "launch", 5):
        _child_phase("worker_launch_gate_timeout")
        return 2
    _child_phase("worker_launch_admitted")
    keyed = os.environ.get(GREAT_ENV) == "1"
    if role == "original":
        return _original(gate, thing, reader, api, job,
                         optics_diagnostics=os.environ.get(OPTICS_DIAGNOSTIC_ENV) == "1",
                         first_l_opportunity=os.environ.get(OPPORTUNITY_ENV) == "1", keyed=keyed,
                         observational=os.environ.get(OBSERVE_GREAT_ENV) == "1")
    base = [str(thing), "--headless", "--audio-driver", "Dummy", "--max-fps", "120", "--path", str(reader)]
    _child_phase("godot_start")
    try:
        driver = GREAT_DRIVER if keyed else DRIVER
        return subprocess.run(base + ["--script", driver], stdin=subprocess.DEVNULL, check=False).returncode
    except (OSError, subprocess.SubprocessError):
        _child_phase("godot_launch_unavailable")
        return 2


def _verified_godot(console):
    if console.name != GODOT_CONSOLE:
        return False
    for name, (size, digest) in GODOT_BINARIES.items():
        path = console.with_name(name)
        if path.resolve(strict=True) != path or not path.is_file() or path.stat().st_size != size:
            return False
        with path.open("rb") as f:
            if hashlib.file_digest(f, "sha256").hexdigest() != digest:
                return False
    return True


def _run_preparation(stage, argv, timeout, cwd, env, evidence):
    if evidence is None:
        return subprocess.run(argv, cwd=cwd, env=env, stdin=subprocess.DEVNULL,
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                              timeout=timeout).returncode == 0
    # Files, not pipes: a preparation tool's descendant must not hold a
    # reader open or extend the preparation timeout.
    with tempfile.TemporaryFile() as stdout, tempfile.TemporaryFile() as stderr:
        try:
            code = subprocess.run(argv, cwd=cwd, env=env, stdin=subprocess.DEVNULL,
                                  stdout=stdout, stderr=stderr, timeout=timeout).returncode
            evidence.exits[stage] = {"state": "exited", "exit_code": code}
            return code == 0
        except subprocess.TimeoutExpired:
            evidence.exits[stage] = {"state": "timed_out", "exit_code": None}
            raise
        finally:
            for kind, stream in (("stdout", stdout), ("stderr", stderr)):
                stream.seek(0)
                evidence.stream(stage, kind).drain(stream)


def _prepare(game, godot, codec, run, env, progress, evidence=None):
    def quiet(argv, timeout, cwd=ROOT):
        return subprocess.run(argv, cwd=cwd, env=env, stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=timeout).returncode == 0

    version = _at("godot_version_probe", lambda: subprocess.run(
        [str(godot), "--version"], env=env, stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=15))
    if version.returncode or version.stdout.strip() != b"4.7.stable.official.5b4e0cb0f":
        return "godot_version_unverified"
    progress("godot_version_verified")
    archive, project = run / "project.zip", run / "project"
    if not _at("port_tree_check", lambda: quiet(["git", "diff", "--quiet", "HEAD", "--"], 10)):
        return "port_source_unverified"
    if not _at("port_project_export", lambda: quiet(
            ["git", "archive", "--format=zip", "-o", str(archive), "HEAD"], 30)):
        return "port_source_unavailable"

    def extract():
        with zipfile.ZipFile(archive) as z:
            z.extractall(project)
        archive.unlink()
        library = project / "native/bin/windows/urgal_native.dll"
        library.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(codec, library)

    _at("port_project_extract", extract)
    progress("port_project_staged")
    if not _at("port_overlay_stage", lambda: _run_preparation(
            "port_overlay_stage", [sys.executable, "-B", "tools/prepare_entis_player.py"],
            40, project, env, evidence)):
        return "port_overlay_failed"
    if not _at("port_editor_import", lambda: _run_preparation(
            "port_editor_import", [str(godot), "--headless", "--audio-driver", "Dummy",
             "--path", str(project), "--editor", "--import", "--quit"], 105, project, env, evidence)):
        return "port_import_failed"
    progress("port_imported")

    def stage_assets():
        for relative in PORT_FILES:
            source, dest = game / relative, run / "port-game" / relative
            if source.resolve(strict=True) != source or not source.is_file():
                return False
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(source, dest)
        return True

    if not _at("port_fixture_stage", stage_assets):
        return "port_fixture_unverified"
    progress("port_fixture_staged")
    return None


def _in_scratch(callback):
    try:
        scratch = _at("scratch_create", lambda: tempfile.TemporaryDirectory(prefix="urgal-hy-pair-"))
    except _StageError as error:
        return _failed_stage(error)
    problems = []
    try:
        try:
            run = _at("scratch_resolve", lambda: Path(scratch.name).resolve(strict=True))
            outcome = callback(run)
        except _StageError as error:
            outcome = _failed_stage(error)
    finally:
        try:
            scratch.cleanup()
        except OSError as error:
            problems.append({"phase": "scratch_cleanup", "cause": _cause(error)})
    return _after_cleanup(outcome, problems)


def _opportunity_scope(env):
    repo = "SMlc666/urgal"
    return all(env.get(key) == value for key, value in {
        "GITHUB_ACTIONS": "true", "GITHUB_EVENT_NAME": "workflow_dispatch",
        "GITHUB_REPOSITORY": repo, "GITHUB_REF": "refs/heads/main",
        "GITHUB_WORKFLOW_REF": repo + "/.github/workflows/native-runtime-profile.yml@refs/heads/main",
        "GITHUB_ACTOR": "SMlc666", "GITHUB_TRIGGERING_ACTOR": "SMlc666",
        "GAME_PROFILE": "hy-sr-paired-natural",
    }.items()) and (env.get("HY_RHYTHM_SOURCE") == "cache"
                    or (env.get("HY_RHYTHM_SOURCE") == "private-release"
                        and env.get("URGAL_NATIVE_PRIVATE_BUNDLE_VERIFIED") == "hy")) and not any(env.get(key) == "true" for key in (
        "HY_OBSERVE_FIRST_KEY_WINDOW", "HY_OBSERVE_TITLE_WGC", "HY_OBSERVE_FINAL_CANVAS"))


def _profile(a, progress, evidence=None):
    keyed = os.environ.get(GREAT_REQUEST_ENV) == "true"
    opportunity = os.environ.get("HY_OBSERVE_FIRST_L_OPPORTUNITY") == "true"
    observational = os.environ.get(OBSERVE_GREAT_REQUEST_ENV) == "true"
    if observational and not keyed:
        return _unavailable("first_l_great_scope_unavailable")
    if keyed and (opportunity or evidence is None or not _opportunity_scope(os.environ)):
        return _unavailable("first_l_great_scope_unavailable")
    if opportunity and (evidence is None or not _opportunity_scope(os.environ)):
        return _unavailable("first_l_opportunity_scope_unavailable")
    try:
        game, godot, codec, reader = _at("input_paths", lambda: tuple(
            p.resolve(strict=True) for p in (a.game, a.godot, a.codec, a.canvas_reader)))
        if find_spec("frida") is None:
            return _unavailable("original_provider_unavailable")
        if (codec.name, reader.name) != ("urgal_native.dll", "urgal_hy_first_l_refs.dll"):
            return _unavailable("fixture_unverified")
        if not _at("godot_install_check", lambda: _verified_godot(godot)):
            return _unavailable("godot_install_unverified")
    except _StageError as error:
        return _failed_stage(error)
    progress("godot_install_verified")

    def run_profile(run):
        gate, saves = run / "gate", run / "saves"
        _at("scratch_gate", gate.mkdir)
        _at("scratch_saves", saves.mkdir)
        base = [sys.executable, "-B", str(Path(__file__).resolve()), "_worker"]

        def profile_env(role):
            return {k: v for k, v in isolated_env(run, role).items() if k.upper() in WORKER_ENV}

        original, port = _at("scratch_env", lambda: (profile_env("original"), profile_env("godot")))
        if evidence is not None and not keyed:
            original[OPTICS_DIAGNOSTIC_ENV] = "1"
        if keyed:
            original[GREAT_ENV] = port[GREAT_ENV] = "1"
        if observational:
            original[OBSERVE_GREAT_ENV] = port[OBSERVE_GREAT_ENV] = "1"
        if opportunity:
            original[OPPORTUNITY_ENV] = "1"
        error = _prepare(game, godot, codec, run, port, progress, evidence)
        if error:
            return _unavailable(error)
        port.update(URGAL_HY_COMPOSITE_TRACE="1", URGAL_HY_PAIRED_DIR=gate.as_posix(),
                    URGAL_PRIVATE_HY_GAME=(run / "port-game").as_posix(),
                    URGAL_PRIVATE_HY_SAVES=saves.as_posix())
        return _run_pair({
            "original": (base + ["original", str(gate), str(game), str(reader)], ROOT, original),
            "godot": (base + ["godot", str(gate), str(godot), str(run / "project")], ROOT, port),
        }, gate, progress=progress, evidence=evidence, keyed=keyed)

    return _in_scratch(run_profile)


def main():
    if len(sys.argv) == 6 and sys.argv[1] == "_worker" and sys.argv[2] in ("original", "godot"):
        try:
            # Avoid Frida/COM teardown holding a launcher after normal close.
            code = _worker(sys.argv[2], *(Path(v) for v in sys.argv[3:]))
        except (OSError, ValueError, subprocess.SubprocessError):
            code = 2
        os._exit(code)
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("game", "godot", "codec", "canvas_reader"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--evidence-dir", type=Path, help="fresh private pair evidence directory")
    a = parser.parse_args()
    result, code = _unavailable("windows_x64_required")
    evidence = None
    if os.name == "nt" and struct.calcsize("P") == 8:
        if a.evidence_dir is not None:
            try:
                evidence = PairEvidence(a.evidence_dir)
            except (OSError, ValueError, RuntimeError):
                print("HY_PAIRED_EVIDENCE_CAPTURE=unavailable", flush=True)

        def progress(phase):
            if evidence is not None:
                evidence.phase("coordinator", phase)
            print("HY_PAIRED_PHASE=" + phase, flush=True)

        result, code = _profile(a, progress, evidence)
    prefix = "HY_PAIRED_GREAT=" if os.environ.get(GREAT_REQUEST_ENV) == "true" else "HY_PAIRED_NATURAL="
    print(prefix + json.dumps(result, separators=(",", ":")), flush=True)
    if evidence is not None:
        try:
            evidence.finish(result, code)
            evidence.announce()
        except (OSError, ValueError, RuntimeError):
            print("HY_PAIRED_EVIDENCE_CAPTURE=failed", flush=True)
    return code


if __name__ == "__main__":
    sys.exit(main())
