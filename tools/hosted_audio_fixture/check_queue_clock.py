#!/usr/bin/env python3
"""Private asset-free Pulse queue transport. No product inputs or PCM egress."""
import array
import contextlib
import math
import os
from pathlib import Path
import re
import select
import stat
import subprocess
import sys
import tempfile
import time

from check import RATE, environment, launch, modules, obs, pactl, stream_on, topology, wait_owned
from queue_pilot import pilot, self_test as pilot_self_test, waveform
from queue_clock_probe import (AFTER, BEFORE, ActionBracket, MAX_EXTENT, QueueReply,
                               Span, queue_sample_span, relation)

SOURCE = "sr_audio_fixture.monitor"
TARGETS = (900, 1400)
TRACE_LIMIT = 256 * 170
NS = 1_000_000_000
ACTION = b"!"
PRODUCER_SECONDS = 10
OBSERVATION_SECONDS = 8
ACTION_NS = 3500 * 1_000_000
EARLY_BEGIN, EARLY_END = 55, 110
LATE_BEGIN, LATE_END = 450, 530


def mono():
    return time.clock_gettime_ns(time.CLOCK_MONOTONIC)

ECHO = ("import os; os.write(1,b'R'); "
        "b=os.read(0,1); "
        "raise SystemExit(0 if b==b'!' and os.write(1,b)==1 else 2)")


def put_tones():
    out = array.array("h")
    # The hosted fixture retained fewer than twelve late-tone blocks.
    # Leave a post-tone observation tail; never reduce marker or queue gates.
    for i in range(PRODUCER_SECONDS * RATE):
        hz = (900 if EARLY_BEGIN * RATE // 100 <= i < EARLY_END * RATE // 100 else
              1400 if LATE_BEGIN * RATE // 100 <= i < LATE_END * RATE // 100 else 0)
        v = round(8000 * math.sin(math.tau * hz * i / RATE)) if hz else 0
        out.extend((v, v))
    if sys.byteorder != "little":
        out.byteswap()
    return out.tobytes()


def markers(data):
    if not 0 < len(data) <= MAX_EXTENT or len(data) % 4:
        raise ValueError("pcm_extent")
    pcm = array.array("h", data)
    if sys.byteorder != "little":
        pcm.byteswap()
    block = RATE // 50
    # Only a marked interior frame, never a claimed first audible sample.
    tags = []
    for start in range(0, len(pcm) - 2 * block + 1, 2 * block):
        left = pcm[start:start + 2 * block:2]
        right = pcm[start + 1:start + 2 * block:2]
        if max(abs(v) for v in left) < 64 and max(abs(v) for v in right) < 64:
            tags.append(0)
            continue
        tag = []
        for channel in (left, right):
            crossings = sum(a <= 0 < b for a, b in zip(channel, channel[1:]))
            tag.append(next((hz for hz in TARGETS if max(channel) >= 2000
                             and min(channel) <= -2000 and abs(50 * crossings - hz) <= 75), -1))
        tags.append(tag[0] if tag[0] == tag[1] else -1)

    def run(hz):
        hits = [n for n, tag in enumerate(tags) if tag == hz]
        role = "early" if hz == TARGETS[0] else "late"
        if not hits:
            raise ValueError("generated_" + role + "_absent")
        if len(hits) < 12:
            raise ValueError("generated_" + role + "_short")
        if hits != list(range(hits[0], hits[-1] + 1)):
            raise ValueError("generated_" + role + "_split")
        if hits[0] < 6 or any(tags[n] != 0 for n in range(hits[0] - 6, hits[0] - 2)):
            raise ValueError("generated_" + role + "_lead")
        return hits[0], hits[-1], (hits[0] + 4) * block * 4

    first, second = (run(hz) for hz in TARGETS)
    if first[1] >= second[0] or any(tags[n] != 0 for n in
            range(first[1] + 3, second[0] - 2)):
        raise ValueError("marker_order")
    return first[2], second[2]


def timing_rows(raw, rec, source, lease):
    lines = raw.splitlines()
    if (len(raw) > TRACE_LIMIT or not raw.endswith(b"\n") or not 3 <= len(lines) <= 256):
        raise ValueError("trace_extent")
    reply = []
    for line in lines:
        if not re.fullmatch(rb"Q(?: (?:0|[1-9][0-9]{0,19})){8}", line):
            raise ValueError("trace_shape")
        seq, got_rec, got_source, begin, end, client, read, write = map(int, line.split()[1:])
        if (got_rec, got_source) != (rec, source):
            raise ValueError("trace_owner")
        reply.append(QueueReply(lease, seq, Span(begin, end), client, read, write))
    return tuple(reply)


def namespace(pid):
    identity = Path(f"/proc/{pid}/ns/time").stat()
    return identity.st_dev, identity.st_ino


def wait_byte(pipe, value, within):
    if not select.select([pipe], [], [], within)[0] or os.read(pipe.fileno(), 1) != value:
        raise ValueError("action_pipe")


def socket_key(path):
    node = path.stat(follow_symlinks=False)
    if not stat.S_ISSOCK(node.st_mode) or node.st_uid != os.getuid():
        raise ValueError("socket_owner")
    return node.st_dev, node.st_ino


def admit(kind, target, endpoint, process, optional=False, loading=False):
    if not obs.leader_running(process):
        raise ValueError("prebuffer_producer_refused" if kind == "sink-inputs" else "process_owner")
    if namespace(process.pid) != namespace(os.getpid()):
        raise ValueError("process_owner")
    rows = pactl(kind)
    idx = stream_on(rows, target, endpoint, optional=optional)
    if idx is not None:
        if (rows[0].get("properties", {}).get("application.process.id") != str(process.pid)
                or rows[0].get("sample_specification") != "s16le 2ch 44100Hz"):
            raise ValueError("stream_owner")
        corked = rows[0].get("corked")
        if loading and corked is True:
            return None
        if corked is not False:
            raise ValueError("stream_owner")
    return idx


def wait_stream(kind, target, endpoint, process, *, loading=False):
    deadline = time.monotonic() + 2
    while time.monotonic() < deadline:
        obs.STOP.checkpoint()
        index = admit(kind, target, endpoint, process, optional=True, loading=loading)
        if index is not None:
            return index
        time.sleep(.03)
    raise ValueError("stream_admission")


def run(monitor, player):
    os.umask(0o077)
    obs.enable_subreaper()
    with tempfile.TemporaryDirectory(prefix="urgal-queue-clock-", dir="/tmp") as raw, contextlib.ExitStack() as stack:
        root = Path(raw)
        os.environ.clear()
        os.environ.update(environment(root))
        socket = Path(os.environ["PULSE_RUNTIME_PATH"]) / "native"
        daemon = launch(["pulseaudio", "-n", "--daemonize=no", "--use-pid-file=no",
                         "--exit-idle-time=-1", "--disable-shm=true", "--log-target=stderr",
                         "--load=module-native-protocol-unix socket=" + str(socket) + " auth-anonymous=1",
                         "--load=module-null-sink sink_name=sr_audio_fixture rate=44100 channels=2 format=s16le"])
        stack.callback(obs.terminate, daemon)
        deadline = time.monotonic() + 3
        while not socket.is_socket() and obs.leader_running(daemon) and time.monotonic() < deadline:
            obs.STOP.checkpoint()
            time.sleep(.03)
        owner = socket_key(socket)
        if namespace(daemon.pid) != namespace(os.getpid()):
            raise ValueError("clock_namespace")
        pair = topology(pactl("sinks"), pactl("sources"), modules())
        if pactl("sink-inputs") != [] or pactl("source-outputs") != []:
            raise ValueError("dirty_start")
        generated = waveform()
        with (root / "generated").open("xb") as f:
            f.write(generated)
        output = stack.enter_context((root / "retained").open("x+b"))
        trace = stack.enter_context((root / "trace").open("x+b"))
        recorder_stack = stack.enter_context(contextlib.ExitStack())
        recorder = launch([str(monitor), SOURCE], output=output, diagnostic=trace)
        recorder_stack.callback(obs.terminate, recorder)
        rec = wait_stream("source-outputs", pair[1], "source", recorder)
        helper = subprocess.Popen([sys.executable, "-I", "-B", "-c", ECHO], stdin=subprocess.PIPE,
                                  stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, start_new_session=True)
        stack.callback(obs.terminate, helper)
        stack.enter_context(helper.stdin)
        stack.enter_context(helper.stdout)
        wait_byte(helper.stdout, b"R", .7)
        if namespace(helper.pid) != namespace(os.getpid()):
            raise ValueError("clock_namespace")
        lease = object()
        producer_stack = stack.enter_context(contextlib.ExitStack())
        producer = launch([str(player), str(root / "generated")])
        producer_stack.callback(obs.terminate, producer)
        producer_index = wait_stream("sink-inputs", pair[0], "sink", producer, loading=True)
        start = mono()
        action = None
        while mono() - start < OBSERVATION_SECONDS * NS:
            obs.STOP.checkpoint()
            if (not obs.leader_running(daemon) or socket_key(socket) != owner
                    or admit("sink-inputs", pair[0], "sink", producer) != producer_index
                    or admit("source-outputs", pair[1], "source", recorder) != rec
                    or os.fstat(trace.fileno()).st_size > TRACE_LIMIT or os.fstat(output.fileno()).st_size != 0):
                raise ValueError("lease_changed")
            if action is None and mono() - start >= ACTION_NS:
                # Real owned local action, independent of recorder/pilot data.
                begin = mono()
                if os.write(helper.stdin.fileno(), ACTION) != 1:
                    raise ValueError("action_pipe")
                wait_byte(helper.stdout, ACTION, .030)
                action = ActionBracket(lease, Span(begin, mono()))
            time.sleep(.075)
        wait_owned(helper, time.monotonic() + .7)
        if (action is None or socket_key(socket) != owner
                or topology(pactl("sinks"), pactl("sources"), modules()) != pair
                or admit("sink-inputs", pair[0], "sink", producer) != producer_index
                or admit("source-outputs", pair[1], "source", recorder) != rec):
            raise ValueError("terminal_binding")

        recorder_stack.close()
        producer_stack.close()
        if producer.returncode != 0:
            raise ValueError("prebuffer_producer_refused")
        if recorder.returncode != 0:
            raise ValueError("recorder_refused")
        rows = timing_rows(os.pread(trace.fileno(), TRACE_LIMIT + 1, 0), rec, pair[1], lease)
        pcm = os.pread(output.fileno(), MAX_EXTENT + 1, 0)
        if not 0 < len(pcm) <= MAX_EXTENT or len(pcm) % 4:
            raise ValueError("pcm_extent")
        # A final drained suffix may be newer than the last timing request.
        # That suffix cannot be used by the bracket reader.
        extent = min(len(pcm), rows[-1].write_index)
        early, late = pilot(pcm, generated, extent)
        if (relation(lease, queue_sample_span(lease, rows, extent, early), action) != BEFORE
                or relation(lease, queue_sample_span(lease, rows, extent, late), action) != AFTER):
            raise ValueError("queue_order")
    print("SYNTHETIC_LIVE_RECORD_QUEUE_ORDER=PASS DELAYED_FILE=PASS GAME_AUDIO_CLOCK=UNMAPPED", flush=True)


def self_test():
    pilot_self_test()
    old = put_tones()
    early, late = markers(old)
    # Replay the two previously opaque classifier outcomes using generated data.
    b = RATE * 4 // 50
    for data, reason in (
        (old[:(LATE_BEGIN // 2 + 7) * b], "generated_late_short"),
        (old[:43 * b] + bytes(b) + old[44 * b:], "generated_early_split"),
    ):
        try:
            markers(data)
        except ValueError as err:
            if str(err) == reason:
                continue
            raise
        raise AssertionError(reason)
    if not EARLY_BEGIN * RATE * 4 // 100 < early < EARLY_END * RATE * 4 // 100 or not (
            LATE_BEGIN * RATE * 4 // 100 < late < LATE_END * RATE * 4 // 100):
        raise ValueError("synthetic_marker_control")
    for data in (bytes(len(put_tones())), put_tones()[:-1], put_tones()[:2 * RATE * 4]):
        try:
            markers(data)
        except ValueError:
            continue
        raise ValueError("synthetic_missing_marker")
    good = b"Q 1 2 3 100 110 0 0 4\nQ 2 2 3 120 130 4 4 8\nQ 3 2 3 140 150 8 8 12\n"
    if len(timing_rows(good, 2, 3, object())) != 3:
        raise ValueError("synthetic_trace_control")
    for bad in (good[:-1], good.replace(b"Q 2 2", b"Q 2 5"), good.replace(b" 120 ", b" -1 ")):
        try:
            timing_rows(bad, 2, 3, object())
        except ValueError:
            continue
        raise ValueError("synthetic_foreign_or_torn_trace")
    print("SYNTHETIC_LIVE_QUEUE_CONTROLS=PASS", flush=True)


if __name__ == "__main__":
    try:
        if sys.argv[1:] == ["--self-test"]:
            self_test()
        elif len(sys.argv) == 3:
            monitor, player = (Path(arg).resolve(strict=True) for arg in sys.argv[1:])
            for executable in (monitor, player):
                meta = executable.stat()
                if (not stat.S_ISREG(meta.st_mode) or meta.st_uid != os.getuid()
                        or not 0 < meta.st_size <= 1024 * 1024):
                    raise ValueError("monitor_pin")
            run(monitor, player)
        else:
            raise ValueError("arguments")
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as exc:
        # Fixed categories only: never print raw diagnostics, samples or paths.
        categories = frozenset({
            "pcm_extent", "marker_order", "trace_extent",
            "generated_early_absent", "generated_early_short", "generated_early_split", "generated_early_lead",
            "generated_late_absent", "generated_late_short", "generated_late_split", "generated_late_lead",
            "trace_shape", "trace_owner", "action_pipe", "socket_owner",
            "process_owner", "stream_owner", "stream_admission", "clock_namespace",
            "dirty_start", "lease_changed", "terminal_binding", "recorder_refused",
            "queue_order", "monitor_pin", "arguments", "prebuffer_producer_refused",
            "pilot_extent", "pilot_offset_changed", "pilot_payload_changed",
            "pilot_retained_short", "pilot_queue_prefix_short",
            "pilot_early_absent", "pilot_bridge_absent", "pilot_late_absent", "pilot_tail_absent",
            "pilot_early_ambiguous", "pilot_bridge_ambiguous", "pilot_late_ambiguous", "pilot_tail_ambiguous",
        })
        label = str(exc) if type(exc) is ValueError and str(exc) in categories else "fixture_environment"
        print("SYNTHETIC_LIVE_RECORD_QUEUE_ORDER=NOT_RUN reason=" + label, flush=True)
        raise SystemExit(2) from None
