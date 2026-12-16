"""Unwired bounded recorder adapter for an already owned original role."""
import json
import os
from pathlib import Path
import stat
import subprocess
import threading
import time

from hosted_hover_session import monitor_failure, private_pcm, stop_recorder
from hosted_opening import owned_pulse_socket, pulse_socket_path
from hosted_title_mix import MONITOR, Refused, graph, stream_token
from opening_a01_env12 import ActionProof, PRE_PC, TERMINAL_PC
from opening_a01_room_ordinary import SUCCESS as PREFIX
from opening_env12_audio_audit import (ARMS, Arm, GAP, IdleHold, MAX_POLLS, MIN_CAPTURE,
                                      SECOND, _profile, certify, owned_poll)
from opening_env12_audio_profile import Prepared, check_private_copy, live_controls
from opening_escape_stable import Interval, NS_MS, Unobserved, valid

ADMIT_MS, CAPTURE_MS, IDLE_MS = 3000, 13_000, 6500
POLL_MS, MIN_LEAD_MS = 40, 600


class TimedPulse:
    """Use the fixture parsers but bound the whole child-query batch, not each query."""
    def __init__(self,fixture,env,deadline,clock=time.monotonic_ns):
        self.base,self.env,self.deadline,self.clock = fixture,env,deadline,clock
        self.one,self.stream_on,self.topology = fixture.one,fixture.stream_on,fixture.topology

    def _command(self,*args):
        remaining=(self.deadline-self.clock())/1e9
        if remaining <= 0:
            raise Refused("env_audio_poll_deadline")
        try:
            result=subprocess.run(["pactl",*args],env=self.env,check=False,capture_output=True,
                                  text=True,timeout=min(remaining,GAP/1000))
        except subprocess.TimeoutExpired:
            raise Refused("env_audio_poll_deadline") from None
        if result.returncode != 0 or len(result.stdout) > 32768:
            raise Refused("env_audio_poll_transport")
        return result.stdout

    def pactl(self,key):
        if key not in ("sinks","sources","sink-inputs","source-outputs"):
            raise Refused("env_audio_poll_transport")
        return json.loads(self._command("-f","json","list",key))

    def modules(self):
        return self.base.module_rows(self._command("list","short","modules"))


class _Poller:
    """Background transport only. The game callback just reads a health flag."""
    def __init__(self,query,*,clock,deadline,admit):
        self.query,self.clock,self.deadline,self.admit = query,clock,deadline,admit
        self.error = None
        self.rows = []
        self.stop = threading.Event()
        self.lock = threading.Lock()
        self.thread = threading.Thread(target=self._run,daemon=True)

    def start(self):
        self.thread.start()

    def _run(self):
        try:
            while not self.stop.is_set():
                if self.clock() >= self.deadline:
                    raise Refused("env_audio_capture_deadline")
                try:
                    row = self.query()
                except Refused as exc:
                    # A new monitor source-output may be absent during
                    # initial admission, never after the first owned poll.
                    if exc.stage == "env_audio_recorder_missing" and not self.rows and self.clock() < self.admit:
                        self.stop.wait(POLL_MS/1000)
                        continue
                    raise
                with self.lock:
                    if not self.rows and row.interval.end >= self.admit:
                        raise Refused("env_audio_late_admission")
                    if len(self.rows) >= MAX_POLLS:
                        raise Refused("env_audio_poll_limit")
                    if self.rows:
                        previous = self.rows[-1]
                        if (row.lease != previous.lease or row.extent < previous.extent
                                or row.interval.begin-previous.interval.end > GAP*NS_MS):
                            raise Refused("env_audio_transport_changed")
                    self.rows.append(row)
                self.stop.wait(POLL_MS/1000)
        except (OSError,ValueError,RuntimeError,subprocess.SubprocessError) as err:
            with self.lock:
                self.error = err.stage if isinstance(err,Refused) else "env_audio_poll_transport"

    def health(self):
        with self.lock:
            if self.error is not None:
                raise Refused(self.error)

    def polls(self):
        self.health()
        with self.lock:
            return tuple(self.rows)

    def close(self):
        self.stop.set()
        self.thread.join(timeout=.8)
        if self.thread.is_alive():
            raise Refused("env_audio_poller_unstopped")


def _monitor(path,run):
    meta = path.stat(follow_symlinks=False)
    if (not path.is_absolute() or path.parent != run or not stat.S_ISREG(meta.st_mode)
            or meta.st_uid != os.getuid() or stat.S_IMODE(meta.st_mode) != 0o700
            or meta.st_nlink != 1 or not 0 < meta.st_size <= 2*1024*1024):
        raise Refused("env_audio_monitor_unverified")


def _ready(rows):
    return (len(rows) >= 2 and rows[-1].interval.end-rows[0].interval.end >= MIN_LEAD_MS*NS_MS
            and rows[-1].extent-rows[0].extent >= 3*SECOND//5)


def _bounds_ready(rows,cut,terminal):
    first_after = next((r for r in rows if r.interval.begin >= terminal),None)
    last_before = next((r for r in reversed(rows) if r.interval.end <= cut),None)
    return (first_after is not None and last_before is not None and rows[-1].interval.end-terminal >= 500*NS_MS
            and rows[-1].extent-first_after.extent >= SECOND//4
            and rows[-1].extent-last_before.extent >= MIN_CAPTURE)


def _capture_arm(obs,fixture,*,run,sandbox,monitor,receiver,scope,read,prefix,prepared,
                verify_owner,verify_idle=None,take_action=None,verify_port=None,
                clock=time.monotonic_ns,sleep=time.sleep):
    """One private already-owned arm; returns a no-PCM Verdict.

    take_action(scope, health, approve_audio) is the existing ENV12 action
    primitive behind its owner. Its actual XRecord approval must call
    approve_audio() once after fresh optical approval and before down.
    Idle accepts only a repeated owned PC956 optical/scope witness, never
    this callback. A future launcher must abort the role on any refusal.
    """
    if (type(scope) is not object or type(prepared) is not Prepared or prepared.kind not in ARMS
            or type(prefix) is not dict or prefix != {"status":"OBSERVED","stage":PREFIX}
            or (prepared.kind=="idle" and (take_action is not None or not callable(verify_idle)))
            or (prepared.kind!="idle" and (not callable(take_action) or verify_idle is not None))):
        raise Refused("env_audio_arm_unverified")
    _profile(prepared.profile,prepared.kind)
    run,sandbox,monitor = Path(run),Path(sandbox),Path(monitor)
    if sandbox.parent != run:
        raise Refused("env_audio_scope")
    if prepared.profile.role == "port":
        if (sandbox != run/"port" or prepared.kind != "enabled" or read is not None
                or not callable(verify_port)):
            raise Refused("env_audio_scope")
    elif verify_port is not None:
        raise Refused("env_audio_scope")

    def check_stage(pc):
        if verify_port is None:
            live_controls(read,prepared,pc)
        else:
            verify_port(pc)

    try:
        socket_path = pulse_socket_path(sandbox)
        server = "unix:"+str(socket_path)
        socket_key = owned_pulse_socket(socket_path)
        if socket_key is None or os.environ.get("PULSE_SERVER") != server:
            raise Refused("env_audio_socket_unverified")
        _monitor(monitor,run)
        check_private_copy(run,prepared)
        verify_owner()
        check_stage(PRE_PC)
        frozen_env = dict(os.environ)
        preflight = TimedPulse(fixture,frozen_env,clock()+GAP*NS_MS,clock)
        endpoints=graph(preflight)
        inputs=preflight.pactl("sink-inputs")
        if inputs == []:
            raise Refused("env_audio_producer_missing")
        producer=stream_token(obs,preflight,inputs,"sink",endpoints[0],receiver)
        if preflight.pactl("source-outputs") != []:
            raise Refused("env_audio_recorder_unowned")
    except Refused:
        raise
    except (OSError,ValueError,RuntimeError,subprocess.SubprocessError) as exc:
        raise Refused("env_audio_arm_unverified") from exc

    with private_pcm(sandbox/"tmp") as pcm:
        recorder = fixture.launch([str(monitor),MONITOR],output=pcm)
        begin=clock()
        deadline=begin+CAPTURE_MS*NS_MS
        admit=begin+ADMIT_MS*NS_MS

        def query():
            if not obs.owned_anchor(recorder):
                raise Refused("env_audio_monitor_exited")
            # This is the only code doing pactl while the game is active;
            # each batch has one budget and the game thread never joins it
            # until its action/tail are finished.
            pulse=TimedPulse(fixture,frozen_env,min(deadline,clock()+GAP*NS_MS),clock)
            row=owned_poll(obs,pulse,scope,receiver,recorder,lambda:os.fstat(pcm.fileno()).st_size,
                           clock=clock,server=server)
            if (row.lease.socket,row.lease.endpoints,row.lease.producer) != (socket_key,endpoints,producer):
                raise Refused("env_audio_transport_changed")
            return row

        poller = _Poller(query,clock=clock,deadline=deadline,admit=admit)

        def health():
            obs.STOP.checkpoint()
            if clock() >= deadline:
                raise Refused("env_audio_capture_deadline")
            poller.health()

        last_idle_end = None

        def idle_check():
            nonlocal last_idle_end
            check_stage(PRE_PC)
            span=verify_idle()
            check_stage(PRE_PC)
            if (not valid(span,55) or span.end > clock() or clock()-span.end > GAP*NS_MS
                    or (last_idle_end is not None and not 0 <= span.begin-last_idle_end <= GAP*NS_MS)):
                raise Refused("env_audio_idle_unverified")
            last_idle_end = span.end
            return span

        started=False
        refusal=None
        try:
            if prepared.kind=="idle":
                idle_check()
            poller.start()
            started=True
            while not _ready(poller.polls()):
                health()
                if clock() >= admit:
                    raise Refused("env_audio_lead_uncovered")
                if prepared.kind=="idle":
                    idle_check()
                sleep(.04)
            # Refuse a noisy lead before input, as above audit also checks.
            from opening_env12_audio_audit import _quiet
            rows=poller.polls()
            pre=os.pread(pcm.fileno(),rows[-1].extent-rows[0].extent,rows[0].extent)
            if len(pre) != rows[-1].extent-rows[0].extent:
                raise Refused("env_audio_extent_unverified")
            if not _quiet(pre):
                raise Refused("env_audio_background_lead")

            if prepared.kind=="idle":
                anchor=idle_check()
                while True:
                    health()
                    idle_check()
                    rows=poller.polls()
                    if clock()-anchor.end >= IDLE_MS*NS_MS and _bounds_ready(rows,anchor.end,anchor.end):
                        break
                    sleep(.06)
                proof=IdleHold(scope,anchor,idle_check())
                verify_owner()
            else:
                approved_at=None
                def approve_audio():
                    nonlocal approved_at
                    if approved_at is not None:
                        raise Refused("env_audio_repeated_approval")
                    health()
                    # The existing action callback binds window ownership.
                    # Here the independent game-layer controls are cheap
                    # native reads, never Pulse queries or file reads.
                    check_stage(PRE_PC)
                    approved_at=clock()
                health()
                proof=take_action(scope,health,approve_audio)
                if (type(proof) is not ActionProof or proof.scope is not scope or approved_at is None
                        or not valid(proof.approval,55) or not valid(proof.down,55)
                        or not valid(proof.terminal,55)
                        or not proof.approval.begin <= approved_at <= proof.down.begin):
                    raise Refused("env_audio_action_unverified")
                verify_owner()
                check_stage(TERMINAL_PC)
                while True:
                    health()
                    rows=poller.polls()
                    if _bounds_ready(rows,proof.down.begin,proof.terminal.end):
                        break
                    sleep(.04)
                verify_owner()
                check_stage(TERMINAL_PC)
            poller.close()
            started=False
            poller.health()
        except Refused as exc:
            refusal=exc
        finally:
            try:
                if started:
                    poller.close()
            finally:
                stop_recorder(obs,recorder)
        if refusal is not None:
            if refusal.stage=="env_audio_monitor_exited":
                raise Refused(monitor_failure(recorder.returncode)) from None
            raise refusal
        if recorder.returncode != 0:
            raise Refused(monitor_failure(recorder.returncode))
        check_private_copy(run,prepared)
        raw=os.pread(pcm.fileno(),rows[-1].extent,0)
        if len(raw) != rows[-1].extent:
            raise Refused("env_audio_extent_unverified")
        return certify(Arm(prepared.profile,proof,rows,raw,recorder.returncode),prepared.kind)


def capture_arm(*args,**kwargs):
    """Public unwired seam returning fixed refusals, never recorder diagnostics."""
    try:
        return _capture_arm(*args,**kwargs)
    except Refused:
        raise
    except (OSError,ValueError,RuntimeError,TypeError,subprocess.SubprocessError):
        raise Refused("env_audio_arm_unverified") from None
