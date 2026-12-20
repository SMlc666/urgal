"""Local scalar adapter for the opt-in SR01 composed-canvas Frida stream."""
from pathlib import Path
from threading import Event, Lock


SCRIPT = Path(__file__).with_suffix(".js")
ROI_PIXELS = 118 * 82
BPP = {"rgb565le": 2, "rgb555le": 2, "bgr24": 3, "bgrx32": 4}
HEADER = {"schema": 1, "profile": "hy_sr01_first_l", "source": "original",
          "surface": "final_game_canvas", "clock": "monotonic_us"}


class CanvasCollector:
    """Validate borrowed ROI bytes and retain only common scalar records.

    No atlas matcher is installed. Even a fresh crop has no note_dy; only
    independent optical recognition can add that measurement.
    """

    def __init__(self):
        self.done = Event()
        self._lock = Lock()
        self._rows = []
        self._seq = self._fresh = 0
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
            if (self._ended or message.get("type") != "send"
                    or payload.keys() != {"schema", "event", "record", "layout"}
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
            if kind == "capture_gap":
                self._fail("canvas_gap")
                return True
            if kind == "frame":
                if (row.keys() != {"kind", "seq", "t_us"} or type(row["seq"]) is not int
                        or row["seq"] != self._seq or self._seq >= 256):
                    self._fail("canvas_sequence")
                    return True
                if layout is None:
                    if data is not None:
                        self._fail("canvas_crop_layout")
                        return True
                elif (type(layout) is not str or layout not in BPP or type(data) is not bytes
                      or len(data) != ROI_PIXELS * BPP[layout]):
                    self._fail("canvas_crop_layout")
                    return True
                self._fresh += int(data is not None)
                self._seq += 1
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
                    "handoffs": self._seq, "fresh_crops": self._fresh, "note": "unidentified"}
