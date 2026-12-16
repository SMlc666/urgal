"""Private one-edge title-audio exposure; never aligns PCM to an input clock."""
from contextlib import contextmanager
import os
from pathlib import Path
import stat
import subprocess
import tempfile
import time

from hosted_title_mix import (MONITOR, MAX_POLL_GAP, Refused, graph, ready_producer, stream_token)
from opening_hover_anchor import AFTER, BEFORE
from opening_hover_sound import classify, RATE, STEREO_FRAME


MIN_LEAD = RATE*3
MAX_LEAD = RATE*6
MIN_TAIL = RATE*8
MAX_TAIL = RATE*16

# Ordinals in the pinned in-tree tools/hosted_audio_fixture/monitor.c.
# Export fixed stages only, never stderr, a path, or a PCM extent.
MONITOR_PHASES = {
    1: "monitor_bad_config", 2: "monitor_wrong_stream", 3: "monitor_context_lost",
    4: "monitor_stream_lost", 5: "monitor_moved", 6: "monitor_suspended",
    7: "monitor_overflow", 8: "monitor_bad_peek", 9: "monitor_hole",
    10: "monitor_bad_frame", 11: "monitor_limit", 12: "monitor_bad_drop",
    13: "monitor_output_failed", 14: "monitor_timed_out", 15: "monitor_no_data",
}
CAPTURE_STAGES = frozenset((*MONITOR_PHASES.values(), "monitor_exited",
    "monitor_unowned", "hover_poll_gap", "hover_lead_extent",
    "hover_capture_deadline", "hover_tail_extent", "hover_read_short",
    "hover_window_unverified", "hover_socket_unverified", "hover_source_query_failed",
    "hover_producer_query_failed", "hover_monitor_spawn_failed", "hover_monitor_session_failed",
    "hover_pcm_extent_failed", "hover_pcm_storage_failed", "hover_pcm_read_failed",
    "hover_move_failed",
    "hover_role_cleanup_failed"))


@contextmanager
def fixed_boundary(stage):
    """Map adapter failures without replacing more specific typed refusals."""
    if stage not in CAPTURE_STAGES:
        raise ValueError("unapproved capture stage")
    try:
        yield
    except Refused:
        raise
    except (ValueError, OSError, RuntimeError, subprocess.SubprocessError) as exc:
        raise Refused(stage) from exc


def stream_rows(fixture, field):
    with fixed_boundary("hover_source_query_failed" if field == "source" else "hover_producer_query_failed"):
        return fixture.pactl("source-outputs" if field == "source" else "sink-inputs")



def monitor_failure(code):
    return MONITOR_PHASES.get(code, "monitor_exited") if type(code) is int else "monitor_exited"


def stop_recorder(obs, recorder):
    try:
        obs.terminate(recorder)
    except (OSError, RuntimeError, subprocess.SubprocessError) as exc:
        raise Refused("monitor_unowned") from exc


def untouched_lead(fd, extent):
    if extent % STEREO_FRAME or not MIN_LEAD <= extent <= MAX_LEAD:
        raise Refused("hover_lead_extent")
    # Do not seek on the inherited open file description while C writes.
    # A seek would also change the child process's file offset.
    import array
    with fixed_boundary("hover_pcm_read_failed"):
        data = os.pread(fd, extent, 0)
    if len(data) != extent:
        raise Refused("hover_read_short")
    import sys
    pcm = array.array("h", data)
    if sys.byteorder != "little":
        pcm.byteswap()
    if any(abs(sample) > 8 for sample in pcm):
        raise Refused("hover_lead_not_quiet")


class TitleEdge:
    def __init__(self, stage, move, hover):
        self.stage, self.move = stage, move
        self.hover = hover
        self.triggered = None
        self.after = 0

    def require_neutral(self):
        if self.stage() != BEFORE:
            raise Refused("hover_neutral_unverified")

    def observe(self):
        if self.triggered is None or not self.hover:
            self.require_neutral()
            return
        now = self.stage()
        if now == AFTER:
            self.after += 1
            return
        if now != BEFORE or self.after or time.monotonic() - self.triggered > .40:
            raise Refused("hover_visual_edge_unverified")

    def trigger_once(self):
        if self.triggered is not None:
            raise Refused("hover_repeated_edge")
        self.require_neutral()
        self.triggered = time.monotonic()
        if self.hover:
            with fixed_boundary("hover_move_failed"):
                self.move()

    def finish(self):
        if self.triggered is None or self.hover and self.after < 2:
            raise Refused("hover_visual_edge_unverified")
        self.observe()


def private_pcm(directory):
    """Use the current role's anonymous file, not Python's cached tempdir."""
    with fixed_boundary("hover_pcm_storage_failed"):
        directory = Path(directory)
        if not directory.is_absolute():
            raise Refused("hover_pcm_storage_failed")
        node = directory.stat(follow_symlinks=False)
        if (not stat.S_ISDIR(node.st_mode) or node.st_uid != os.getuid()
                or stat.S_IMODE(node.st_mode) != 0o700):
            raise Refused("hover_pcm_storage_failed")
        return tempfile.TemporaryFile(mode="w+b", dir=directory)


def sample(obs, fixture, monitor, edge, receiver, *, pcm_dir):
    server = os.environ.get("PULSE_SERVER", "")
    if not server.startswith("unix:/"):
        raise Refused("stream")
    location = Path(server[5:])
    with fixed_boundary("hover_socket_unverified"):
        node = location.stat(follow_symlinks=False)
    if not stat.S_ISSOCK(node.st_mode) or node.st_uid != os.getuid():
        raise Refused("stream")
    sid, mid = graph(fixture)
    if stream_rows(fixture, "source"):
        raise Refused("stream")
    # ready_producer uses the same exact sink identity for the lead period.
    with fixed_boundary("hover_producer_query_failed"):
        producer = ready_producer(obs, fixture, edge.require_neutral, receiver, sid)
    with private_pcm(pcm_dir) as pcm:
        with fixed_boundary("hover_monitor_spawn_failed"):
            recorder = fixture.launch([str(monitor), MONITOR], output=pcm)
        token = last = None
        pre = covered = 0
        limit = time.monotonic() + 10
        initialized = time.monotonic() + 3
        try:
            while time.monotonic() < limit:
                obs.STOP.checkpoint()
                with fixed_boundary("hover_monitor_session_failed"):
                    active = obs.owned_anchor(recorder)
                if not active:
                    # Leave it unreaped until the scoped cleanup verifies
                    # the group. The exit enum is used only after reaping.
                    raise Refused("monitor_exited")
                edge.observe()
                now = time.monotonic()
                if last is not None and now-last > MAX_POLL_GAP:
                    raise Refused("hover_poll_gap")
                last = now
                with fixed_boundary("hover_pcm_extent_failed"):
                    extent = os.fstat(pcm.fileno()).st_size
                if stream_token(obs, fixture, stream_rows(fixture, "sink"), "sink", sid, receiver) != producer:
                    raise Refused("stream")
                nodes = stream_rows(fixture, "source")
                if nodes:
                    current = stream_token(obs, fixture, nodes, "source", mid, recorder)
                    if token is not None and current != token:
                        raise Refused("stream")
                    token = current
                elif token is not None or now >= initialized:
                    raise Refused("stream")
                if token is not None and extent >= MIN_LEAD and not pre:
                    untouched_lead(pcm.fileno(), extent)
                    pre = extent
                    edge.trigger_once()
                if pre and extent-pre >= MIN_TAIL:
                    covered = extent
                    break
                time.sleep(.06)
            else:
                raise Refused("hover_capture_deadline")
            edge.finish()
            with fixed_boundary("hover_socket_unverified"):
                now_node = location.stat(follow_symlinks=False)
            if ((node.st_dev,node.st_ino) != (now_node.st_dev,now_node.st_ino)
                    or graph(fixture) != (sid,mid) or time.monotonic()-last > MAX_POLL_GAP
                    or stream_token(obs, fixture, stream_rows(fixture, "source"), "source", mid, recorder) != token
                    or stream_token(obs, fixture, stream_rows(fixture, "sink"), "sink", sid, receiver) != producer
                    or time.monotonic()-last > MAX_POLL_GAP):
                raise Refused("stream")
        except Refused as exc:
            stop_recorder(obs, recorder)
            # A competing error while the recorder was alive (e.g. graph
            # ownership or visual proof lost) still stands on its own.
            if exc.stage == "monitor_exited":
                raise Refused(monitor_failure(recorder.returncode)) from exc
            raise
        except BaseException:
            stop_recorder(obs, recorder)
            raise
        else:
            stop_recorder(obs, recorder)
        if recorder.returncode != 0:
            raise Refused(monitor_failure(recorder.returncode))
        if not MIN_TAIL <= covered-pre <= MAX_TAIL or covered % STEREO_FRAME:
            raise Refused("hover_tail_extent")
        with fixed_boundary("hover_pcm_read_failed"):
            pcm.seek(0)
            data = pcm.read(covered)
        if len(data) != covered:
            raise Refused("hover_read_short")
        return classify(data, pre)
