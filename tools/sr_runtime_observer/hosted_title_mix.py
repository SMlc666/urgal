"""Observe idle, independently launched title mixes without exporting PCM."""
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import tempfile
import time

from PIL import ImageStat
from native_opening_calibration import observe_title
from opening_first_route import OwnedOpeningWindow, VirtualOpeningWindow, prepare_port_title
from option_pair import distance, grid
from title_mix_signal import MAX_CAPTURE, MIN_CAPTURE, QUIET, SIGNAL, UNOBSERVED, classify_pcm, paired_status


SINK = "sr_probe"
MONITOR = SINK + ".monitor"
STAGES = frozenset(("restore", "boot", "window", "stream", "capture"))
MAX_POLL_GAP = .45
PA_VOLUME_NORM = 65536


class Refused(ValueError):
    def __init__(self, stage):
        self.stage = stage


class TitleReference:
    def __init__(self, image):
        if image.size != (640, 480) or ImageStat.Stat(image.convert("L")).stddev[0] <= 12:
            raise Refused("window")
        self.cells = grid(image)

    def check_title(self, image):
        if image.size != (640, 480) or sum(distance(a, b) <= 30
                                           for a, b in zip(self.cells, grid(image))) < 1140:
            raise ValueError("not_title")


def pid_from(properties):
    if type(properties) is not dict:
        raise Refused("stream")
    pid = properties.get("application.process.id")
    if type(pid) is not str or not re.fullmatch("[1-9][0-9]{0,9}", pid):
        raise Refused("stream")
    return int(pid)


def stream_gains(row, *, unity):
    volume = row.get("volume")
    if type(volume) is not dict or len(volume) != 2:
        return ()
    channels = []
    for name, chan in sorted(volume.items()):
        value = chan.get("value") if type(chan) is dict else None
        if type(value) is not int or not 1 <= value <= 0x7fffffff or (unity and value != PA_VOLUME_NORM):
            return ()
        channels.append((name, value))
    return tuple(channels)


def stream_token(obs, fixture, rows, field, endpoint, owner):
    try:
        row = fixture.one(rows, "stream")
        token = fixture.stream_on(rows, endpoint, field)
        pid = pid_from(row.get("properties"))
        gains = stream_gains(row, unity=field == "source")
        if (row.get("corked") is not False or not gains
                or not obs.owned_anchor(owner)
                or os.getsid(pid) != owner.pid or os.getpgid(pid) != owner.pid
                or Path(f"/proc/{pid}").stat().st_uid != os.getuid()):
            raise Refused("stream")
    except (OSError, RuntimeError, ValueError) as err:
        raise Refused("stream") from err
    return token, pid, gains


def graph(fixture):
    try:
        sinks, sources = fixture.pactl("sinks"), fixture.pactl("sources")
        sid, mid = fixture.topology(sinks, sources, fixture.modules(), sink_name=SINK)
        # The virtual daemon has fresh settings. Refuse a muted or attenuated
        # source/sink instead of mistaking a capture configuration for silence.
        for row in (sinks[0], sources[0]):
            if row.get("mute") is not False or not stream_gains(row, unity=True):
                raise Refused("stream")
        return sid, mid
    except (OSError, RuntimeError, ValueError, subprocess.SubprocessError) as err:
        raise Refused("stream") from err


def ready_producer(obs, fixture, stage, receiver, sink):
    deadline = time.monotonic() + 5
    last = None
    stable = None
    while time.monotonic() < deadline:
        obs.STOP.checkpoint()
        stage()
        inputs = fixture.pactl("sink-inputs")
        if inputs:
            current = stream_token(obs, fixture, inputs, "sink", sink, receiver)
            if current != last:
                stable = time.monotonic()
            elif time.monotonic() - stable >= .8:
                return current
            last = current
        else:
            last, stable = None, None
        time.sleep(.09)
    raise Refused("stream")


def classify_covered(output, length):
    if type(length) is not int or length % 4 or not MIN_CAPTURE <= length <= MAX_CAPTURE:
        raise Refused("capture")
    output.seek(0)
    data = output.read(length)
    if len(data) != length:
        raise Refused("capture")
    return classify_pcm(data)


def capture(obs, fixture, monitor, stage, receiver):
    server = os.environ.get("PULSE_SERVER", "")
    if not server.startswith("unix:/"):
        raise Refused("stream")
    sock = Path(server[5:])
    node = sock.stat(follow_symlinks=False)
    if not stat.S_ISSOCK(node.st_mode) or node.st_uid != os.getuid():
        raise Refused("stream")
    sink, source = graph(fixture)
    if fixture.pactl("source-outputs") != []:
        raise Refused("stream")
    producer = ready_producer(obs, fixture, stage, receiver, sink)
    with tempfile.TemporaryFile(mode="w+b") as output:
        recorder = fixture.launch([str(monitor), MONITOR], output=output)
        ready = time.monotonic() + 3
        deadline = time.monotonic() + 9
        entry = last = None
        observations = 0
        covered = 0
        try:
            while time.monotonic() < deadline:
                obs.STOP.checkpoint()
                if not obs.owned_anchor(recorder):
                    raise Refused("capture")
                stage()
                now = time.monotonic()
                if last is not None and now - last > MAX_POLL_GAP:
                    raise Refused("capture")
                last = now
                extent = os.fstat(output.fileno()).st_size
                if stream_token(obs, fixture, fixture.pactl("sink-inputs"), "sink", sink, receiver) != producer:
                    raise Refused("stream")
                rows = fixture.pactl("source-outputs")
                if rows:
                    current = stream_token(obs, fixture, rows, "source", source, recorder)
                    if entry is not None and current != entry:
                        raise Refused("stream")
                    entry = current
                    observations += 1
                elif entry is not None or now >= ready:
                    raise Refused("stream")
                # Do not score recorder bytes collected after the last owned
                # stream check, including the drain during termination.
                covered = extent
                if observations >= 12 and covered >= MIN_CAPTURE:
                    break
                time.sleep(.08)
            else:
                raise Refused("capture")
            current = sock.stat(follow_symlinks=False)
            if (node.st_dev, node.st_ino) != (current.st_dev, current.st_ino) or graph(fixture) != (sink, source):
                raise Refused("stream")
            stage()
            if (stream_token(obs, fixture, fixture.pactl("source-outputs"), "source", source, recorder) != entry
                    or stream_token(obs, fixture, fixture.pactl("sink-inputs"), "sink", sink, receiver) != producer):
                raise Refused("stream")
            if last is None or time.monotonic() - last > MAX_POLL_GAP:
                raise Refused("capture")
        finally:
            obs.terminate(recorder)
        if recorder.returncode != 0:
            raise Refused("capture")
        return classify_covered(output, covered)


def diagnose(owned_role, restore_game, obs, fixture, run, godot, game, common, report, monitor, digest):
    results = {}
    reference = None
    for role in ("original", "port"):
        failure = "boot"
        try:
            if role == "port":
                failure = "restore"
                restore_game(run, game, digest, nosync=True)
                failure = "boot"
            with owned_role(obs, run, "title-audio-" + role, role, godot, game, common,
                            virtual=role == "original", title_audio=True) as (process, xid):
                failure = "window"
                if role == "original":
                    window = VirtualOpeningWindow(os.environ["DISPLAY"], int(xid), 16, role, process.pid)
                    window.command("mousemove", "639", "479")
                    reference = TitleReference(observe_title(window, obs.STOP.checkpoint))
                else:
                    window = OwnedOpeningWindow(os.environ["DISPLAY"], int(xid), 24, role, process.pid,
                                                exact_focus=True)
                    prepare_port_title(window, reference)

                def idle_title():
                    try:
                        if role == "original":
                            window.verify_input_boundary()  # Verify focus and exact Wine desktop ancestry.
                        else:
                            window.check()
                        image = window.grab().convert("RGB")
                        reference.check_title(image)
                        if role == "original":
                            window.require_neutral_title(image)
                    except (OSError, RuntimeError, ValueError, subprocess.SubprocessError) as err:
                        raise Refused("window") from err

                failure = "capture"
                results[role] = capture(obs, fixture, monitor, idle_title, process)
        except (OSError, RuntimeError, ValueError, subprocess.SubprocessError) as err:
            report.write(json.dumps(dict(status="NOT_RUN", side=role,
                                         stage=err.stage if isinstance(err, Refused) else failure)).encode())
            return 2
    report.write(json.dumps(dict(status=paired_status(results["original"], results["port"]), **results)).encode())
    return 2  # Always an audio-only observation, never ORIGINAL_PAIR=PASS.


def published(rc, path, read_report):
    if rc != 2:
        return None
    try:
        with path.open("rb") as raw:
            row = read_report(raw)
        if type(row) is not dict:
            return None
        if (set(row) == {"status", "side", "stage"} and row["status"] == "NOT_RUN"
                and row["side"] in ("original", "port") and row["stage"] in STAGES):
            return row
        if (set(row) == {"status", "original", "port"}
                and row["original"] in (QUIET, SIGNAL, UNOBSERVED)
                and row["port"] in (QUIET, SIGNAL, UNOBSERVED)
                and row["status"] == paired_status(row["original"], row["port"])):
            return row
    except (OSError, ValueError, TypeError):
        return None
    return None
