#!/usr/bin/env python3
"""Live generated PCM control for the monitor's hole-aware negative gate."""
import array
import contextlib
import math
import os
from pathlib import Path
import signal
import stat
import subprocess
import sys
import tempfile
import time

from check import RATE, environment, launch, modules, obs, pactl, stream_on, topology

SOURCE = "sr_audio_fixture.monitor"
PILOT_HZ = 1200
SEC_BYTES = RATE * 4


def write_signal(path):
    samples = array.array("h")
    for i in range(2 * RATE):
        val = round(8000 * math.sin(math.tau * PILOT_HZ * i / RATE))
        samples.extend((val, val))
    if sys.byteorder != "little":
        samples.byteswap()
    with path.open("xb") as out:
        out.write(samples.tobytes())
        # Keep the owned producer alive across capture startup/batching; the
        # scored prefix and its contiguous-quiet requirement do not change.
        out.write(bytes(10 * SEC_BYTES))


def continuous_quiet_after_pilot(raw):
    if len(raw) % 4 or not 2 * SEC_BYTES <= len(raw) <= 8 * SEC_BYTES:
        return False
    pcm = array.array("h", raw)
    if sys.byteorder != "little":
        pcm.byteswap()
    pilot_run = quiet_run = 0
    has_pilot = False
    length = RATE // 20
    for start in range(0, len(pcm) - length * 2 + 1, length * 2):
        stereo = pcm[start:start + length * 2]
        if not any(stereo):
            quiet_run = quiet_run + 1 if has_pilot else 0
            pilot_run = 0
            if quiet_run >= 40:
                return True
            continue
        quiet_run = 0
        left = stereo[::2]
        expected = max(abs(n) for n in left) >= 4000
        if expected:
            crossings = sum(a <= 0 < b for a, b in zip(left, left[1:]))
            expected = abs(20 * crossings - PILOT_HZ) <= 40
        pilot_run = pilot_run + 1 if expected else 0
        has_pilot = has_pilot or pilot_run >= 6
    return False


def self_test():
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "generated"
        write_signal(path)
        signal = path.read_bytes()
    good = signal[:5 * SEC_BYTES]
    if not continuous_quiet_after_pilot(good):
        raise ValueError("good_window_unverified")
    for invalid in (good[:-1], bytes(len(good)), signal[:3 * SEC_BYTES],
                    signal[:SEC_BYTES] + (bytes(SEC_BYTES) + signal[:SEC_BYTES]) * 2):
        if continuous_quiet_after_pilot(invalid):
            raise ValueError("false_quiet_window")
    print("SYNTHETIC_QUIET_WINDOW_SELF_TEST=PASS", flush=True)


def sole_stream(endpoint, kind, binding, allow_empty=False):
    rows = pactl(kind)
    index = stream_on(rows, binding, endpoint, optional=allow_empty)
    if index is not None and rows[0].get("corked") is not False:
        raise ValueError("corked_stream")
    return index


def wait_stream(daemon, client, endpoint, kind, binding):
    until = time.monotonic() + 3
    while time.monotonic() < until:
        if not obs.leader_running(daemon) or not obs.leader_running(client):
            break
        idx = sole_stream(endpoint, kind, binding, allow_empty=True)
        if idx is not None:
            return idx
        time.sleep(.03)
    raise ValueError("stream_unverified")


def run(monitor):
    os.umask(0o077)
    obs.enable_subreaper()
    with tempfile.TemporaryDirectory(prefix="urgal-quiet-", dir="/tmp") as raw, contextlib.ExitStack() as stack:
        root = Path(raw)
        for name in tuple(os.environ):
            del os.environ[name]
        os.environ.update(environment(root))
        socket = Path(os.environ["PULSE_RUNTIME_PATH"]) / "native"
        daemon = launch(["pulseaudio", "-n", "--daemonize=no", "--use-pid-file=no",
                         "--exit-idle-time=-1", "--disable-shm=true", "--log-target=stderr",
                         "--load=module-native-protocol-unix socket=" + str(socket) + " auth-anonymous=1",
                         "--load=module-null-sink sink_name=sr_audio_fixture rate=44100 channels=2 format=s16le"])
        stack.callback(obs.terminate, daemon)
        end = time.monotonic() + 5
        while not socket.is_socket() and obs.leader_running(daemon) and time.monotonic() < end:
            obs.STOP.checkpoint()
            time.sleep(.03)
        info = socket.stat(follow_symlinks=False)
        if not stat.S_ISSOCK(info.st_mode) or info.st_uid != os.getuid():
            raise ValueError("unowned_socket")
        sink, source = topology(pactl("sinks"), pactl("sources"), modules())
        if pactl("sink-inputs") != [] or pactl("source-outputs") != []:
            raise ValueError("unexpected_stream")
        generated = root/"generated"
        write_signal(generated)
        capture = root/"retained"
        output = stack.enter_context(capture.open("xb"))
        err = stack.enter_context((root/"diagnostic").open("x+b"))
        recorder_stack = stack.enter_context(contextlib.ExitStack())
        recorder = launch([str(monitor), SOURCE], output=output, diagnostic=err)
        recorder_stack.callback(obs.terminate, recorder)
        caught = None
        try:
            rec_idx = wait_stream(daemon, recorder, "source", "source-outputs", source)
            producer = launch(["pacat", "--playback", "--raw", "--device=sr_audio_fixture",
                               "--format=s16le", "--rate=44100", "--channels=2", "--latency-msec=25",
                               str(generated)])
            stack.callback(obs.terminate, producer)
            prod_idx = wait_stream(daemon, producer, "sink", "sink-inputs", sink)
            deadline = time.monotonic() + 9
            while time.monotonic() < deadline:
                obs.STOP.checkpoint()
                if (not obs.leader_running(daemon) or not obs.leader_running(producer) or
                        not obs.leader_running(recorder) or
                        sole_stream("sink", "sink-inputs", sink) != prod_idx or
                        sole_stream("source", "source-outputs", source) != rec_idx):
                    raise ValueError("stream_lost")
                if capture.stat().st_size >= 5 * SEC_BYTES:
                    break
                time.sleep(.06)
            else:
                captured = min(capture.stat().st_size, 5 * SEC_BYTES)
                print(f"SYNTHETIC_QUIET_CAPTURE frames={captured // 4} required={5 * RATE}",
                      flush=True)
                raise ValueError("pcm_duration_unverified")
            inode = socket.stat(follow_symlinks=False)
            if ((info.st_dev, info.st_ino) != (inode.st_dev, inode.st_ino) or
                    topology(pactl("sinks"), pactl("sources"), modules()) != (sink, source)):
                raise ValueError("topology_changed")
        except (ValueError, OSError, RuntimeError, subprocess.SubprocessError) as e:
            caught = e
        recorder_stack.close()
        if recorder.returncode != 0:
            # All reasons originate in the monitor's finite enum, not the server.
            err.seek(0)
            line = err.read(96).decode("ascii", "replace").strip()
            for reason in ("bad_config", "wrong_stream", "context_lost", "stream_lost", "moved",
                           "suspended", "overflow", "bad_peek", "hole", "bad_frame", "limit",
                           "bad_drop", "output_failed", "timed_out", "no_data"):
                if line == "PULSE_MONITOR=NOT_RUN reason=" + reason:
                    print(line, flush=True)
                    break
            raise ValueError("monitor_unverified")
        if caught:
            raise caught
        with capture.open("rb") as file:
            if not continuous_quiet_after_pilot(file.read(8 * SEC_BYTES + 1)):
                raise ValueError("captured_quiet_unverified")
        print("SYNTHETIC_CONTIGUOUS_QUIET=PASS AUDIO_CLOCK=NOT_RUN", flush=True)


if __name__ == "__main__":
    signal.signal(signal.SIGINT, lambda *_: obs.STOP.record("signal"))
    signal.signal(signal.SIGTERM, lambda *_: obs.STOP.record("signal"))
    try:
        if sys.argv[1:] == ["--self-test"]:
            self_test()
        elif len(sys.argv) == 2:
            run(Path(sys.argv[1]).resolve(strict=True))
        else:
            raise ValueError("arguments")
    except (OSError, RuntimeError, ValueError, subprocess.SubprocessError) as err:
        fixed = {"stream_unverified", "stream_lost", "pcm_duration_unverified", "topology_changed",
                 "monitor_unverified", "captured_quiet_unverified", "unowned_socket", "corked_stream",
                 "unexpected_stream", "good_window_unverified", "false_quiet_window"}
        reason = str(err) if type(err) is ValueError and str(err) in fixed else "environment"
        print("SYNTHETIC_CONTIGUOUS_QUIET=NOT_RUN reason=" + reason, file=sys.stderr)
        sys.exit(2)
