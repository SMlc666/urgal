"""Local scalar adapter for the opt-in SR01 composed-canvas Frida stream."""
from pathlib import Path
from threading import Event, Lock

from .hy_first_l_optics import BPP, ROI


SCRIPT = Path(__file__).with_suffix(".js")
ROI_PIXELS = ROI[2] * ROI[3]
HEADER = {"schema": 1, "profile": "hy_sr01_first_l", "source": "original",
          "surface": "final_game_canvas", "clock": "monotonic_us"}


class CanvasCollector:
    """Validate borrowed ROI bytes and retain only common scalar records.

    The optional profile-local reference matcher observes only the crop
    and a private chart cursor. It never reads native draw geometry.
    """

    def __init__(self, optics=None):
        self.done = Event()
        self._lock = Lock()
        self._rows = []
        self._seq = self._fresh = self._identified = 0
        self._last_cursor = None
        self.optics = optics
        self._anchors = []
        self._failure = None
        self._ended = False

    def accept(self, message, data):
        payload = message.get("payload") if isinstance(message, dict) else None
        if not isinstance(payload, dict) or payload.get("event") != "hy.canvas.record":
            return False
        with self._lock:
            if self._failure:
                return True
            fields = {"schema", "event", "record", "layout"}
            if (self._ended or message.get("type") != "send"
                    or payload.keys() not in (fields, fields | {"pcm_cursor"})
                    or type(payload["schema"]) is not int or payload["schema"] != 1):
                self._fail("canvas_wire")
                return True
            row, layout = payload["record"], payload["layout"]
            if (type(row) is not dict or type(row.get("t_us")) is not int
                    or not 0 <= row["t_us"] < 2**53
                    or self._rows and row["t_us"] < self._rows[-1]["t_us"]):
                self._fail("canvas_time")
                return True
            kind = row.get("kind")
            cursor = payload.get("pcm_cursor")
            if "pcm_cursor" in payload:
                if kind != "frame" or type(cursor) is not int or not 0 <= cursor <= 0x7fffffff:
                    self._fail("canvas_clock")
                    return True
                if self._last_cursor is not None and cursor < self._last_cursor:
                    self._fail("canvas_clock")
                    return True
                self._last_cursor = cursor
            if kind == "capture_gap":
                self._fail("canvas_gap")
                return True
            if kind == "frame":
                if (row.keys() != {"kind", "seq", "t_us"} or type(row["seq"]) is not int
                        or row["seq"] != self._seq or self._seq >= 256):
                    self._fail("canvas_sequence")
                    return True
                if layout is None:
                    if data is not None or cursor is not None:
                        self._fail("canvas_crop_layout")
                        return True
                elif (type(layout) is not str or layout not in BPP or type(data) is not bytes
                      or len(data) != ROI_PIXELS * BPP[layout]):
                    self._fail("canvas_crop_layout")
                    return True
                self._fresh += int(data is not None)
                self._seq += 1
                if data is not None and cursor is not None and self.optics is not None:
                    dy = self.optics.displacement(layout, data, cursor)
                    if dy is not None:
                        row = {**row, "note_dy": dy}
                        self._identified += 1
            elif kind == "anchor":
                name = row.get("name")
                expected = {"kind", "name", "t_us", "action_id"}
                if name == "judgment":
                    expected.add("score_delta")
                if (row.keys() != expected or row["action_id"] != "first_l"
                        or layout is not None or data is not None):
                    self._fail("canvas_anchor")
                    return True
                if name == "input_received" and not self._anchors:
                    pass
                elif (name == "judgment" and self._anchors in ([], ["input_received"])
                      and type(row["score_delta"]) is int
                      and row["score_delta"] in ((0, 8, 35) if self._anchors else (0,))):
                    pass
                elif (name == "window_end" and self._anchors[-1:] == ["judgment"]
                      and self._rows[-1]["kind"] == "frame" and self._rows[-1]["t_us"] == row["t_us"]):
                    self._ended = True
                else:
                    self._fail("canvas_anchor")
                    return True
                self._anchors.append(name)
            else:
                self._fail("canvas_wire")
                return True
            self._rows.append(dict(row))
            if self._ended:
                self.done.set()
            return True

    def _fail(self, reason):
        self._failure = reason
        self._rows.clear()
        self.done.set()

    def packet(self):
        """Comparator input, not a visual verdict. Never contains byte data."""
        with self._lock:
            if self._failure or not self._ended:
                return None
            return {**HEADER, "records": [dict(record) for record in self._rows]}

    def summary(self):
        with self._lock:
            return {"state": self._failure or ("complete" if self._ended else "incomplete"),
                    "handoffs": self._seq, "fresh_crops": self._fresh,
                    "identified_frames": self._identified,
                    "note": "identified" if self._identified else "unidentified"}
