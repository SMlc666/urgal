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
from queue_clock_probe import (AFTER, BEFORE, ActionBracket, MAX_EXTENT, MAX_GAP_NS,
                               Refused as QueueRefused, Span, queue_sample_span, relation)
from queue_pilot import FRAME, RATE, pilot, waveform

SINK = "sr_probe"
SOURCE = SINK + ".monitor"
LEAD_BYTES = 3 * RATE * FRAME // 5
LEAD_NS = 1700 * NS // 1000
PCM_LEAD_LIMIT = 2 * RATE * FRAME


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


def ready_trace(raw, retained, recorder, source, generation, now):
    # A writer in fprintf may have published a trailing partial row. It
    # grants no credit; the final full trace is parsed again after stop.
    if len(raw) > TRACE_LIMIT:
        raise ValueError("quiet_trace_shape")
    prefix = raw[:raw.rfind(b"\n")+1]
    if prefix.count(b"\n") < 3:
        return 0
    try:
        rows = timing_rows(prefix, recorder, source, generation)
    except ValueError:
        raise ValueError("quiet_trace_shape") from None
    last = rows[-1]
    if last.span.end > now:
        raise ValueError("quiet_trace_clock")
    if now-last.span.end > MAX_GAP_NS:
        return 0
    extent = last.client_before
    if extent > retained:
        # The writer and fresh reply were sampled independently. Resample
        # both rather than granting bytes from a future file snapshot.
        return 0
    if extent <= rows[0].write_index:
        return 0
    try:
        queue_sample_span(generation, rows, extent, extent-FRAME)
    except QueueRefused:
        raise ValueError("quiet_trace_chain") from None
    return extent


def read_quiet(read_at_zero, extent):
    if type(extent) is not int or not 0 < extent < PCM_LEAD_LIMIT or extent % FRAME:
        raise ValueError("quiet_extent_shape")
    lead = read_at_zero(extent)
    if len(lead) != extent:
        raise ValueError("quiet_pcm_eof")
    if any(lead):
        raise ValueError("preaction_not_quiet")
    return lead


def wait_quiet(snapshot, trace_snapshot, *, baseline, added, recorder, source,
               generation, until, pcm_short, timing_short, clock=mono,
               checkpoint=obs.STOP.checkpoint, sleep=time.sleep):
    status = pcm_short
    previous = baseline
    while clock() <= until:
        checkpoint()
        extent = snapshot()
        raw = trace_snapshot()
        now = clock()
        if now > until:
            break
        if (type(extent) is not int or not previous <= extent < PCM_LEAD_LIMIT
                or extent % FRAME):
            raise ValueError("quiet_extent_shape")
        previous = extent
        if extent >= baseline+added:
            status = timing_short
            covered = ready_trace(raw, extent, recorder, source, generation, now)
            if covered >= baseline+added:
                return extent, covered
        sleep(.040)
    raise ValueError(status)


def run(recorder_binary, player_binary, *, producer_first=False):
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
        rec = stack.enter_context(contextlib.ExitStack())
        generation = object()
        producer = recorder = None

        def start_producer():
            p = launch([str(player_binary),str(root/"generated")])
            pp.callback(obs.terminate,p)
            idx = wait_stream("sink-inputs",pair[0],"sink",p,loading=True)
            return p, idx, mono()

        def start_recorder():
            r = open_recorder(recorder_binary,pcm,trace)
            rec.callback(obs.terminate,r)
            return r, wait_stream("source-outputs",pair[1],"source",r)

        def owned():
            if socket_key(sock) != owner or not obs.leader_running(daemon):
                raise ValueError("lease")
            if producer is None:
                if pactl("sink-inputs") != []:
                    raise ValueError("lease")
            elif admit("sink-inputs",pair[0],"sink",producer) != producer_id:
                raise ValueError("lease")
            if (admit("source-outputs",pair[1],"source",recorder) != recorder_id or
                    (fd_key(pcm.fileno()),fd_key(trace.fileno())) != fd_owner or
                    os.fstat(trace.fileno()).st_size > TRACE_LIMIT):
                raise ValueError("lease")
            return os.fstat(pcm.fileno()).st_size

        def raw_trace():
            return os.pread(trace.fileno(), TRACE_LIMIT+1, 0)

        def raw_pcm(extent):
            return os.pread(pcm.fileno(), extent, 0)

        # Negative/control CLI only: keep the historical ordering available
        # for the same gates without silently retrying with either setup.
        if producer_first:
            producer, producer_id, begin = start_producer()
            recorder, recorder_id = start_recorder()
        else:
            recorder, recorder_id = start_recorder()
            warm, _ = wait_quiet(owned, raw_trace, baseline=0, added=RATE*FRAME//20,
                                 recorder=recorder_id, source=pair[1], generation=generation,
                                 until=mono()+LEAD_NS, pcm_short="startup_pcm_short",
                                 timing_short="startup_timing_short")
            read_quiet(raw_pcm, warm)
            # With the 25-ms monitor already rendering, the long prebuffered
            # producer cannot render its initial block before capture attaches.
            producer, producer_id, begin = start_producer()
        clock = binding((daemon,producer,recorder,helper))
        baseline = owned()
        extent, covered = wait_quiet(owned, raw_trace, baseline=baseline, added=LEAD_BYTES,
                                     recorder=recorder_id, source=pair[1], generation=generation,
                                     until=begin+LEAD_NS, pcm_short="quiet_pcm_short",
                                     timing_short="quiet_timing_short")
        if binding((daemon,producer,recorder,helper)) != clock:
            raise ValueError("quiet_clock")
        lead = read_quiet(raw_pcm, extent)
        if mono() > begin+LEAD_NS:
            raise ValueError("quiet_deadline")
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
        lead_pos = queue_sample_span(generation,rows,len(retained),covered-FRAME)
        if relation(generation,lead_pos,action) != BEFORE:
            raise ValueError("quiet_order")
        for marked in pilot(retained,generated,len(retained)):
            candidate = queue_sample_span(generation,rows,len(retained),marked)
            if relation(generation,candidate,action) != AFTER:
                raise ValueError("queue_order")
    print("SYNTHETIC_PORT_QUEUE_STREAMING=PASS PREACTION_QUIET=PASS QUEUE_ORDER=AFTER GAME_AUDIO_CLOCK=UNMAPPED")


if __name__ == "__main__":
    try:
        args = sys.argv[1:]
        producer_first = args[:1] == ["--producer-first-control"]
        if producer_first:
            args = args[1:]
            print("SYNTHETIC_PORT_QUEUE_STARTUP=PRODUCER_FIRST_CONTROL", flush=True)
        if len(args) != 2:
            raise ValueError("arguments")
        binaries = [Path(arg).resolve(strict=True) for arg in args]
        for binary in binaries:
            meta = binary.stat(follow_symlinks=False)
            if not (stat.S_ISREG(meta.st_mode) and meta.st_uid == os.getuid() and 0 < meta.st_size <= 2*1024*1024):
                raise ValueError("binary")
        run(*binaries,producer_first=producer_first)
    except (OSError,ValueError,RuntimeError,subprocess.SubprocessError) as exc:
        reasons = frozenset({"private_file","private_socket_unavailable","clock_namespace","dirty_start",
                             "stream_admission","stream_owner","process_owner","lease","quiet_extent_shape",
                             "quiet_pcm_eof","quiet_trace_shape","quiet_trace_clock","quiet_trace_chain",
                             "startup_pcm_short","startup_timing_short","quiet_pcm_short","quiet_timing_short",
                             "quiet_clock","quiet_deadline","quiet_order","foreign_fd",
                             "preaction_not_quiet","action","terminal","recorder_refused","producer_refused",
                             "terminal_prefix","queue_order","arguments","binary",
                             "pilot_extent","pilot_offset_changed","pilot_payload_changed",
                             "pilot_retained_short","pilot_queue_prefix_short",
                             "pilot_early_absent","pilot_bridge_absent","pilot_late_absent","pilot_tail_absent",
                             "pilot_early_ambiguous","pilot_bridge_ambiguous",
                             "pilot_late_ambiguous","pilot_tail_ambiguous"})
        reason = str(exc) if type(exc) is ValueError and str(exc) in reasons else "fixture_refused"
        print("SYNTHETIC_PORT_QUEUE_STREAMING=NOT_RUN reason=" + reason,flush=True)
        raise SystemExit(2) from None
