"""Private one-edge title-audio exposure; never aligns PCM to an input clock."""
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


def untouched_lead(fd, extent):
    if extent % STEREO_FRAME or not MIN_LEAD <= extent <= MAX_LEAD:
        raise Refused("capture")
    # Do not seek on the inherited open file description while C writes.
    # A seek would also change the child process's file offset.
    import array
    data = os.pread(fd, extent, 0)
    if len(data) != extent:
        raise Refused("capture")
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
            self.move()

    def finish(self):
        if self.triggered is None or self.hover and self.after < 2:
            raise Refused("hover_visual_edge_unverified")
        self.observe()


def sample(obs, fixture, monitor, edge, receiver):
    server = os.environ.get("PULSE_SERVER", "")
    if not server.startswith("unix:/"):
        raise Refused("stream")
    location = Path(server[5:])
    node = location.stat(follow_symlinks=False)
    if not stat.S_ISSOCK(node.st_mode) or node.st_uid != os.getuid():
        raise Refused("stream")
    sid, mid = graph(fixture)
    if fixture.pactl("source-outputs"):
        raise Refused("stream")
    producer = ready_producer(obs, fixture, edge.require_neutral, receiver, sid)
    with tempfile.TemporaryFile(mode="w+b") as pcm:
        recorder = fixture.launch([str(monitor), MONITOR], output=pcm)
        token = last = None
        pre = covered = 0
        limit = time.monotonic() + 10
        initialized = time.monotonic() + 3
        try:
            while time.monotonic() < limit:
                obs.STOP.checkpoint()
                if not obs.owned_anchor(recorder):
                    raise Refused("capture")
                edge.observe()
                now = time.monotonic()
                if last is not None and now-last > MAX_POLL_GAP:
                    raise Refused("capture")
                last = now
                extent = os.fstat(pcm.fileno()).st_size
                if stream_token(obs, fixture, fixture.pactl("sink-inputs"), "sink", sid, receiver) != producer:
                    raise Refused("stream")
                nodes = fixture.pactl("source-outputs")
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
                raise Refused("capture")
            edge.finish()
            now_node = location.stat(follow_symlinks=False)
            if ((node.st_dev,node.st_ino) != (now_node.st_dev,now_node.st_ino)
                    or graph(fixture) != (sid,mid) or time.monotonic()-last > MAX_POLL_GAP
                    or stream_token(obs, fixture, fixture.pactl("source-outputs"), "source", mid, recorder) != token
                    or stream_token(obs, fixture, fixture.pactl("sink-inputs"), "sink", sid, receiver) != producer
                    or time.monotonic()-last > MAX_POLL_GAP):
                raise Refused("stream")
        finally:
            obs.terminate(recorder)
        if recorder.returncode != 0 or not MIN_TAIL <= covered-pre <= MAX_TAIL or covered % STEREO_FRAME:
            raise Refused("capture")
        pcm.seek(0)
        data = pcm.read(covered)
        if len(data) != covered:
            raise Refused("capture")
        return classify(data, pre)
