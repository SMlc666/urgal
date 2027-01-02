#!/usr/bin/env python3
"""Asset-free producer-to-private-mixer witness, not a release clock or device test."""
import array
import contextlib
from itertools import groupby
import json
import math
import os
import signal
import shutil
from pathlib import Path
import stat
import subprocess
import sys
import tempfile
import time

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "hosted_synthetic"))
import observe as obs

RATE = 44100
MIN_CAPTURE = RATE * 4 * 2
MAX_CAPTURE = RATE * 4 * 28


def one(rows, resource):
    if type(rows) is not list or len(rows) != 1 or not isinstance(rows[0], dict):
        raise ValueError(resource)
    return rows[0]


def natural(record, key):
    v = record.get(key)
    if type(v) is not int or not 0 <= v < 0xFFFFFFFF:
        raise ValueError("index")
    return v


def topology(sinks, sources, modules, *, sink_name="sr_audio_fixture"):
    """Only a reciprocal 44.1 kHz stereo null-sink/monitor with one owning module."""
    sink, src = one(sinks, "sink_count"), one(sources, "source_count")
    sid, mid = natural(sink, "index"), natural(src, "index")
    owner = natural(sink, "owner_module")
    module = one([x for x in modules if isinstance(x, dict) and x.get("index") == owner], "null_module")
    if (sink.get("name") != sink_name or src.get("name") != sink_name + ".monitor"
            or sink.get("driver") != "module-null-sink.c" or src.get("driver") != "module-null-sink.c"
            or sink.get("sample_specification") != "s16le 2ch 44100Hz"
            or sink.get("sample_specification") != src.get("sample_specification")
            or natural(src, "owner_module") != owner
            or sink.get("monitor_source") != src["name"]
            or src.get("monitor_source") != sink["name"]
            or module.get("name") != "module-null-sink"):
        raise ValueError("null_topology")
    return sid, mid


def stream_on(rows, binding, endpoint, *, optional=False):
    if optional and rows == []:
        return None
    row = one(rows, "stream_count")
    if natural(row, endpoint) != binding or row.get("mute") is not False:
        raise ValueError("stream_binding")
    return natural(row, "index")


class SignalMissing(ValueError):
    def __init__(self, receipt, runs, first_half_hz):
        super().__init__("tone_or_quiet_missing")
        self.receipt = receipt
        self.runs = runs
        self.first_half_hz = first_half_hz
        self.prelaunch_frames = None


def failure_shape(states, pcm, first, block):
    # Report timings only in 50 ms sample windows on the synthetic fixture.
    # Retain the start and end if many short runs occur; no PCM is emitted.
    runs = [f"{kind}{sum(1 for _ in items)}"
            for kind, items in groupby(states.upper().replace("?", "U"))]
    if len(runs) > 80:
        runs = runs[:40] + ["..."] + runs[-40:]
    first_half_hz = None
    if first >= 0:
        start = first * block * 2
        frame = pcm[start:start+block*2]
        mono = [(left + right) / 2 for left, right in zip(frame[::2], frame[1::2])]
        first_half_hz = tone_halves_hz(mono)
    return ",".join(runs), first_half_hz


def tone_halves_hz(mono):
    split = len(mono) // 2
    return tuple(
        round(sum(a <= 0 < b for a, b in zip(half, half[1:])) * RATE / len(half))
        for half in (mono[:split], mono[split:])
    )


def signal_counts(raw, hz):
    if len(raw) % 4:
        raise ValueError("partial_stereo_frame")
    if len(raw) < MIN_CAPTURE:
        raise ValueError("short_pcm")
    if len(raw) > MAX_CAPTURE:
        raise ValueError("capture_limit")
    pcm = array.array("h")
    pcm.frombytes(raw)
    if sys.byteorder != "little":
        pcm.byteswap()
    block = RATE // 20
    bins = []
    peak_rms = 0
    for start in range(0, len(pcm) - block * 2 + 1, block * 2):
        left, right = pcm[start:start+block*2:2], pcm[start+1:start+block*2:2]
        stereo_rms = math.sqrt(sum(a*a + b*b for a, b in zip(left, right)) / (2 * block))
        peak_rms = max(peak_rms, int(stereo_rms))
        if stereo_rms < 25:
            bins.append("q")
            continue
        mono = [(a + b) / 2 for a, b in zip(left, right)]
        rms = math.sqrt(sum(v*v for v in mono) / block)
        crosses = sum(a <= 0 < b for a, b in zip(mono, mono[1:]))
        # A clipped, unscored 880 Hz pilot followed/preceded by silence can
        # alias the intended 440 Hz tone in a single 50 ms crossing count.
        # Require both halves to agree with the existing frequency tolerance;
        # keep the original whole-bin RMS, crossing and quiet/run requirements.
        steady = (rms >= 500 and abs(crosses * 20 - hz) <= 40
                  and all(abs(half_hz - hz) <= 40 for half_hz in tone_halves_hz(mono)))
        bins.append("t" if steady else "?")
    # Distinguish both a contiguous signal and quiet before/after it. Any
    # middle dropout breaks that run; this is still not sample-clock proof.
    states = "".join(bins)
    first, last = states.find("t"), states.rfind("t")
    lead = states[:first].count("q") if first >= 0 else 0
    tail = states[last+1:].count("q") if last >= 0 else 0
    run = max((len(x) for x in states.replace("?", "q").split("q")), default=0)
    if first < 0 or run < 12 or lead < 2 or tail < 2:
        runs, first_half_hz = failure_shape(states, pcm, first, block)
        raise SignalMissing({"frames": len(raw) // 4, "peak_rms": peak_rms,
                             "tone": states.count("t"), "quiet": states.count("q"),
                             "uncertain": states.count("?"), "longest": run,
                             "quiet_lead": lead, "quiet_tail": tail}, runs, first_half_hz)
    return states.count("t"), states.count("q")


def environment(root):
    out = {"PATH": "/usr/bin:/bin", "LC_ALL": "C.UTF-8", "LIBGL_ALWAYS_SOFTWARE": "1",
           "WINEARCH": "win32", "WINEDEBUG": "-all", "WINEDLLOVERRIDES": "mscoree,mshtml=",
           "PULSE_SINK": "sr_audio_fixture",
           "PULSE_SOURCE": "sr_audio_fixture.monitor"}
    for name in ("HOME", "XDG_CACHE_HOME", "XDG_CONFIG_HOME", "XDG_DATA_HOME",
                 "XDG_STATE_HOME", "TMPDIR", "PULSE_RUNTIME_PATH"):
        child = root / name.lower()
        child.mkdir(mode=0o700)
        out[name] = str(child)
    out["PULSE_SERVER"] = "unix:" + str(Path(out["PULSE_RUNTIME_PATH"]) / "native")
    return out


def launch(argv, *, output=subprocess.DEVNULL, diagnostic=subprocess.DEVNULL):
    return subprocess.Popen(argv, stdin=subprocess.DEVNULL, stdout=output,
                            stderr=diagnostic, start_new_session=True)


def wait_owned(process, until):
    while obs.leader_running(process):
        obs.STOP.checkpoint()
        if time.monotonic() >= until:
            raise ValueError("fixture_deadline")
        time.sleep(.03)
    state = os.waitid(os.P_PID, process.pid, os.WEXITED | os.WNOWAIT)
    if state.si_code != os.CLD_EXITED or state.si_status != 0:
        raise ValueError("producer_failed")


def pactl(kind):
    result = obs.command(["pactl", "-f", "json", "list", kind])
    if result.returncode != 0 or len(result.stdout) > 32768:
        raise ValueError("pactl_failed")
    return json.loads(result.stdout)


def module_rows(data):
    # PulseAudio's pactl JSON encoder does not emit module indices even
    # in the full response. Other resource JSON encoders do emit indices.
    rows, seen = [], set()
    for line in data.splitlines():
        cols = line.split("\t")
        if (len(cols) < 2 or len(cols[0]) > 10 or not cols[0].isascii()
                or not cols[0].isdecimal() or not cols[1]):
            raise ValueError("module_table")
        index = int(cols[0])
        if index >= 0xFFFFFFFF or index in seen:
            raise ValueError("module_table")
        seen.add(index)
        rows.append({"index": index, "name": cols[1]})
    return rows


def modules():
    p = obs.command(["pactl", "list", "short", "modules"])
    if p.returncode != 0 or len(p.stdout) > 32768:
        raise ValueError("module_table")
    return module_rows(p.stdout)


def capture(root, producer, hz):
    # No capture export; all WAV-like bytes remain beneath the temporary role.
    sock = Path(os.environ["PULSE_RUNTIME_PATH"]) / "native"
    with contextlib.ExitStack() as stack:
        diag = stack.enter_context((root / "diag").open("xb"))
        daemon = launch(["pulseaudio", "-n", "--daemonize=no", "--use-pid-file=no",
                         "--exit-idle-time=-1", "--disable-shm=true", "--log-target=stderr",
                         "--load=module-native-protocol-unix socket=" + str(sock) + " auth-anonymous=1",
                         "--load=module-null-sink sink_name=sr_audio_fixture rate=44100 channels=2 format=s16le"],
                        diagnostic=diag)
        stack.callback(obs.terminate, daemon)
        deadline = time.monotonic() + 5
        while not sock.is_socket() and obs.leader_running(daemon) and time.monotonic() < deadline:
            obs.STOP.checkpoint()
            time.sleep(.03)
        node = sock.stat(follow_symlinks=False)
        if not stat.S_ISSOCK(node.st_mode) or node.st_uid != os.getuid():
            raise ValueError("private_socket")
        binding = topology(pactl("sinks"), pactl("sources"), modules())
        if pactl("source-outputs") != [] or pactl("sink-inputs") != []:
            raise ValueError("unknown_stream")
        raw_path = root / "disposable-pcm"
        target = stack.enter_context(raw_path.open("xb"))
        recorder = stack.enter_context(contextlib.ExitStack())
        monitor = launch(["parec", "--device=sr_audio_fixture.monitor", "--raw",
                          "--format=s16le", "--rate=44100", "--channels=2",
                          "--latency-msec=25"], output=target, diagnostic=diag)
        recorder.callback(obs.terminate, monitor)
        deadline = time.monotonic() + 4
        while time.monotonic() < deadline and obs.leader_running(monitor):
            rec = stream_on(pactl("source-outputs"), binding[1], "source", optional=True)
            if rec is not None:
                break
            time.sleep(.04)
        else:
            raise ValueError("monitor_missing")

        # A bound source-output is not necessarily writing PCM yet. Count
        # what really arrived at the recorder before starting the producer.
        prelaunch_frames = raw_path.stat().st_size // 4
        with contextlib.ExitStack() as owned:
            stream = launch(producer, output=diag, diagnostic=diag)
            owned.callback(obs.terminate, stream)
            deadline = time.monotonic() + 16
            producer_index = None
            observed = 0
            while obs.leader_running(stream) and time.monotonic() < deadline:
                if not obs.leader_running(daemon) or not obs.leader_running(monitor):
                    raise ValueError("collector_exited")
                if stream_on(pactl("source-outputs"), binding[1], "source") != rec:
                    raise ValueError("monitor_changed")
                current = stream_on(pactl("sink-inputs"), binding[0], "sink", optional=True)
                if current is not None:
                    if producer_index is not None and producer_index != current:
                        raise ValueError("producer_changed")
                    producer_index = current
                    observed += 1
                if raw_path.stat().st_size > MAX_CAPTURE:
                    raise ValueError("capture_limit")
                time.sleep(.075)
            wait_owned(stream, deadline)
            if observed < 3:
                raise ValueError("producer_unobserved")
        # Allow a bounded monitor drain. Neither pipe arrival nor this
        # timeout is evidence of sample alignment.
        earliest = time.monotonic() + .3
        latest = earliest + .8
        while time.monotonic() < latest:
            obs.STOP.checkpoint()
            if not obs.leader_running(daemon) or not obs.leader_running(monitor):
                raise ValueError("collector_exited")
            if time.monotonic() >= earliest and raw_path.stat().st_size >= MIN_CAPTURE:
                break
            time.sleep(.04)
        if topology(pactl("sinks"), pactl("sources"), modules()) != binding:
            raise ValueError("binding_changed")
        if stream_on(pactl("source-outputs"), binding[1], "source") != rec:
            raise ValueError("monitor_changed")
        # Join the writer before checking PCM length and stereo framing.
        recorder.close()
        with raw_path.open("rb") as raw:
            data = raw.read(MAX_CAPTURE + 1)
        if len(data) < MIN_CAPTURE or len(data) % 4:
            print(f"SYNTHETIC_CAPTURE_FRAMES={len(data) // 4} trailing_bytes={len(data) % 4}",
                  flush=True)
        try:
            return signal_counts(data, hz)
        except SignalMissing as err:
            err.prelaunch_frames = prelaunch_frames
            raise


def run(godot, win_fixture):
    os.umask(0o077)
    obs.enable_subreaper()
    any_failed = False
    for role, hz in (("wine", 440), ("godot", 660)):
        with tempfile.TemporaryDirectory(prefix="up-audio-", dir="/tmp") as raw, \
                contextlib.ExitStack() as stack:
            root = Path(raw)
            saved = dict(os.environ)
            def restore():
                os.environ.clear()
                os.environ.update(saved)
            stack.callback(restore)
            os.environ.clear()
            os.environ.update(environment(root))
            # The existing owned Wine setup also unwinds the private server.
            if role == "wine":
                stack.enter_context(obs.isolated_display(root, 16))
                producer = ["/usr/bin/wine", str(win_fixture)]
            else:
                project = root / "project"
                project.mkdir(mode=0o700)
                for file in ("project.godot", "fixture.gd"):
                    shutil.copyfile(HERE / (file + ".in"), project / file)
                producer = ["/usr/bin/xvfb-run", "-a", str(godot), "--path", str(project),
                            "--display-driver", "x11", "--audio-driver", "PulseAudio",
                            "--script", str(project / "fixture.gd")]
            try:
                tone, quiet = capture(root, producer, hz)
            except SignalMissing as err:
                # A completed, framed PCM take failed the expected synthetic
                # shape. Its role is not a transport pass. Cleanup still
                # runs before giving the other independent role a turn.
                any_failed = True
                counts = " ".join(f"{k}={v}" for k, v in err.receipt.items())
                halves = ("none" if err.first_half_hz is None
                          else "/".join(str(hz) for hz in err.first_half_hz))
                print(f"SYNTHETIC_AUDIO={role}:NOT_RUN reason=tone_or_quiet_missing {counts} "
                      f"prelaunch_frames={err.prelaunch_frames} runs_50ms={err.runs} "
                      f"first_tone_halves_hz={halves}", flush=True)
                continue
            except (ValueError, OSError, RuntimeError, subprocess.SubprocessError) as err:
                fixed = {"sink_count", "source_count", "index", "null_module", "null_topology",
                         "stream_count", "stream_binding", "short_pcm", "partial_stereo_frame", "tone_or_quiet_missing", "module_table",
                         "fixture_deadline", "producer_failed", "pactl_failed", "private_socket",
                         "unknown_stream", "monitor_missing", "collector_exited", "monitor_changed",
                         "producer_changed", "capture_limit", "producer_unobserved", "binding_changed"}
                reason = str(err) if type(err) is ValueError and str(err) in fixed else "environment"
                print(f"SYNTHETIC_AUDIO={role}:NOT_RUN reason={reason}", flush=True)
                raise
            print(f"SYNTHETIC_AUDIO={role}:PASS tone_blocks={tone} quiet_blocks={quiet} clock=NOT_RUN",
                  flush=True)
    if any_failed:
        raise ValueError("synthetic_signal_unverified")


if __name__ == "__main__":
    signal.signal(signal.SIGINT, lambda *_: obs.STOP.record("signal"))
    signal.signal(signal.SIGTERM, lambda *_: obs.STOP.record("signal"))
    try:
        run(Path(sys.argv[1]).resolve(strict=True), Path(sys.argv[2]).resolve(strict=True))
    except (ValueError, OSError, RuntimeError, subprocess.SubprocessError, IndexError):
        print("SYNTHETIC_AUDIO_PROBE=NOT_RUN", file=sys.stderr)
        sys.exit(2)
