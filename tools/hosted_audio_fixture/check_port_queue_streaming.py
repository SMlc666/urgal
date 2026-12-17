#!/usr/bin/env python3
"""Explicit asset-free test of the port recorder's live private descriptors."""
import contextlib
import os
from pathlib import Path
import stat
import subprocess
import sys
import tempfile
import time

from check import environment, launch, modules, obs, pactl, topology, wait_owned
from check_queue_clock import (ACTION, ECHO, NS, TRACE_LIMIT, admit, mono, namespace, socket_key,
                               timing_rows, wait_byte, wait_stream)
from queue_clock_probe import AFTER, ActionBracket, MAX_EXTENT, Span, queue_sample_span, relation
from queue_pilot import FRAME, RATE, pilot, waveform

SINK = "sr_probe"
SOURCE = SINK + ".monitor"


def fd_key(fd):
    info = os.fstat(fd)
    if (not stat.S_ISREG(info.st_mode) or stat.S_IMODE(info.st_mode) != 0o600
            or info.st_uid != os.getuid() or info.st_nlink != 0):
        raise ValueError("private_file")
    return info.st_dev, info.st_ino


def binding(processes):
    ticks = namespace(os.getpid())
    keys = {p.pid: namespace(p.pid) for p in processes if obs.leader_running(p)}
    if len(keys) != len(processes) or set(keys.values()) != {ticks}:
        raise ValueError("clock_namespace")
    return ticks


def open_recorder(binary, out, trace):
    return subprocess.Popen([str(binary), SOURCE, str(trace.fileno())], stdin=subprocess.DEVNULL,
                            stdout=out, stderr=subprocess.DEVNULL, pass_fds=(trace.fileno(),),
                            start_new_session=True)


def run(recorder_binary, player_binary):
    os.umask(0o077)
    obs.enable_subreaper()
    with tempfile.TemporaryDirectory(prefix="urgal-port-sideband-", dir="/tmp") as raw, contextlib.ExitStack() as stack:
        root = Path(raw)
        os.environ.clear()
        os.environ.update(environment(root))
        os.environ.update(PULSE_SINK=SINK, PULSE_SOURCE=SOURCE)
        sock = Path(os.environ["PULSE_RUNTIME_PATH"]) / "native"
        daemon = launch(["pulseaudio", "-n", "--daemonize=no", "--use-pid-file=no",
                         "--exit-idle-time=-1", "--disable-shm=true", "--log-target=stderr",
                         "--load=module-native-protocol-unix socket=" + str(sock) + " auth-anonymous=1",
                         "--load=module-null-sink sink_name="+SINK+" rate=44100 channels=2 format=s16le"])
        stack.callback(obs.terminate, daemon)
        deadline = time.monotonic() + 3
        while not sock.is_socket() and obs.leader_running(daemon) and time.monotonic() < deadline:
            obs.STOP.checkpoint()
            time.sleep(.03)
        if not sock.is_socket():
            raise ValueError("private_socket_unavailable")
        owner = socket_key(sock)
        pair = topology(pactl("sinks"), pactl("sources"), modules(), sink_name=SINK)
        if pactl("sink-inputs") or pactl("source-outputs"):
            raise ValueError("dirty_start")

        # Reject aliased or named descriptors before Pulse creates a stream.
        with tempfile.TemporaryFile(dir=root) as out, tempfile.NamedTemporaryFile(dir=root) as named:
            for invalid in (out,named):
                wrong = open_recorder(recorder_binary, out, invalid)
                try:
                    if wrong.wait(timeout=2) != 1 or pactl("source-outputs"):
                        raise ValueError("foreign_fd")
                finally:
                    if wrong.poll() is None:
                        obs.terminate(wrong)

        generated = waveform()
        piloted = bytes(2 * RATE * FRAME) + generated[:-2 * RATE * FRAME]
        with (root / "generated").open("xb") as f:
            f.write(piloted)
        pcm = stack.enter_context(tempfile.TemporaryFile(dir=root))
        trace = stack.enter_context(tempfile.TemporaryFile(dir=root))
        fd_owner = (fd_key(pcm.fileno()),fd_key(trace.fileno()))
        if fd_owner[0] == fd_owner[1]:
            raise ValueError("foreign_fd")
        helper = subprocess.Popen([sys.executable, "-I", "-B", "-c", ECHO], stdin=subprocess.PIPE,
                                  stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, start_new_session=True)
        stack.callback(obs.terminate, helper)
        stack.enter_context(helper.stdin)
        stack.enter_context(helper.stdout)
        wait_byte(helper.stdout,b"R",.7)
        pp = stack.enter_context(contextlib.ExitStack())
        producer = launch([str(player_binary),str(root/"generated")])
        pp.callback(obs.terminate,producer)
        producer_id = wait_stream("sink-inputs",pair[0],"sink",producer,loading=True)
        begin = mono()
        rec = stack.enter_context(contextlib.ExitStack())
        recorder = open_recorder(recorder_binary,pcm,trace)
        rec.callback(obs.terminate,recorder)
        recorder_id = wait_stream("source-outputs",pair[1],"source",recorder)
        clock = binding((daemon,producer,recorder,helper))
        generation = object()

        def owned():
            if (socket_key(sock) != owner or
                    admit("sink-inputs",pair[0],"sink",producer) != producer_id or
                    admit("source-outputs",pair[1],"source",recorder) != recorder_id or
                    (fd_key(pcm.fileno()),fd_key(trace.fileno())) != fd_owner or
                    not obs.leader_running(daemon) or os.fstat(trace.fileno()).st_size > TRACE_LIMIT):
                raise ValueError("lease")
            return os.fstat(pcm.fileno()).st_size

        # The same streaming PCM file must already contain real quiet frames
        # prior to the actual independent action. It is not a timing witness.
        start_approval = mono()
        extent = owned()
        while extent < 3 * RATE * FRAME // 5:
            obs.STOP.checkpoint()
            if mono() - begin > 1700 * NS // 1000:
                raise ValueError("quiet_extent")
            time.sleep(.040)
            extent = owned()
        if not (extent % FRAME == 0 and 0 < extent < 2 * RATE * FRAME and
                mono()-start_approval <= 1700 * NS // 1000 and
                binding((daemon,producer,recorder,helper)) == clock and
                os.fstat(trace.fileno()).st_size > 0):
            raise ValueError("quiet_extent")
        lead = os.pread(pcm.fileno(), extent, 0)
        if len(lead) != extent or any(lead):
            raise ValueError("preaction_not_quiet")
        action_start = mono()
        if os.write(helper.stdin.fileno(),ACTION) != 1:
            raise ValueError("action")
        wait_byte(helper.stdout,ACTION,.030)
        action = ActionBracket(generation,Span(action_start,mono()))
        wait_owned(helper,time.monotonic()+.7)

        while mono() - begin < 8 * NS:
            obs.STOP.checkpoint()
            owned()
            time.sleep(.055)
        owned()
        if (topology(pactl("sinks"),pactl("sources"),modules(),sink_name=SINK) != pair or
                binding((daemon,producer,recorder)) != clock):
            raise ValueError("terminal")
        rec.close()
        pp.close()
        if recorder.returncode != 0:
            raise ValueError("recorder_refused")
        if producer.returncode != 0:
            raise ValueError("producer_refused")
        if (fd_key(pcm.fileno()),fd_key(trace.fileno())) != fd_owner:
            raise ValueError("terminal")
        rows = timing_rows(os.pread(trace.fileno(),TRACE_LIMIT+1,0),recorder_id,pair[1],generation)
        retained = os.pread(pcm.fileno(),MAX_EXTENT+1,0)
        if (not extent < len(retained) <= min(MAX_EXTENT, rows[-1].write_index) or
                lead != retained[:extent]):
            raise ValueError("terminal_prefix")
        for marked in pilot(retained,generated,len(retained)):
            candidate = queue_sample_span(generation,rows,len(retained),marked)
            if relation(generation,candidate,action) != AFTER:
                raise ValueError("queue_order")
    print("SYNTHETIC_PORT_QUEUE_STREAMING=PASS PREACTION_QUIET=PASS QUEUE_ORDER=AFTER GAME_AUDIO_CLOCK=UNMAPPED")


if __name__ == "__main__":
    try:
        if len(sys.argv) != 3:
            raise ValueError("arguments")
        binaries = [Path(arg).resolve(strict=True) for arg in sys.argv[1:]]
        for binary in binaries:
            meta = binary.stat(follow_symlinks=False)
            if not (stat.S_ISREG(meta.st_mode) and meta.st_uid == os.getuid() and 0 < meta.st_size <= 2*1024*1024):
                raise ValueError("binary")
        run(*binaries)
    except (OSError,ValueError,RuntimeError,subprocess.SubprocessError) as exc:
        reasons = frozenset({"private_file","private_socket_unavailable","clock_namespace","dirty_start",
                             "stream_admission","stream_owner","process_owner","lease","quiet_extent",
                             "foreign_fd",
                             "preaction_not_quiet","action","terminal","recorder_refused","producer_refused",
                             "terminal_prefix","queue_order","arguments","binary"})
        reason = str(exc) if type(exc) is ValueError and str(exc) in reasons else "fixture_refused"
        print("SYNTHETIC_PORT_QUEUE_STREAMING=NOT_RUN reason=" + reason,flush=True)
        raise SystemExit(2) from None
