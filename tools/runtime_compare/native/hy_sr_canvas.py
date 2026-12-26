"""Local scalar adapter for the opt-in SR01 composed-canvas Frida stream."""
from pathlib import Path
from threading import Event, Lock

from compare_hy_first_l_frames import perform_tail_entries, perform_tail_observation, qualified_row_paint

from .hy_first_l_optics import BPP, ClefCompositedFirstL, DY_MAX, NOTE_CELL_W, ROI, projected_note_x


SCRIPT = Path(__file__).with_suffix(".js")
ROI_PIXELS = ROI[2] * ROI[3]
HEADER = {"schema": 1, "profile": "hy_sr01_first_l", "source": "original",
          "surface": "final_game_canvas", "clock": "monotonic_us"}

# Authored maximum GClef bounding rectangle (see extract_free_play_first_hit).
# The aperture starts inside its horizontal range and the note Y range
# intersects it. This only labels possible overlap, never actual clef pixels.
CLEF_ENVELOPE_RIGHT = 236
NATURAL_OPTICS_UNMATCHED = frozenset({
    "no_crop", "no_cursor", "left_of_aperture", "right_of_aperture",
    "unmatched_clef_envelope", "unmatched_outside_clef_envelope",
})
KEYED_OPTICS_WITNESSES = frozenset({
    "no_crop", "no_cursor", "left_of_aperture", "right_of_aperture", "projected_x_mismatch",
    "transparent_underlay_changed", "opaque_unmatched_in_scope", "ambiguous_pose",
})


def _frame_optics(data, cursor, dy):
    if data is None:
        return "no_crop"
    if cursor is None:
        return "no_cursor"
    if dy is not None:
        return "matched_zero" if dy == 0 else "matched_displaced"
    x = projected_note_x(cursor)
    if x < ROI[0]:
        return "left_of_aperture"
    if x > ROI[0] + ROI[2] - NOTE_CELL_W:
        return "right_of_aperture"
    return "unmatched_clef_envelope" if x < CLEF_ENVELOPE_RIGHT else "unmatched_outside_clef_envelope"


class CanvasCollector:
    """Validate borrowed ROI bytes and export only common scalar records.

    The optional profile-local reference matcher observes only the crop
    and a private chart cursor. It never reads native draw geometry.
    """

    def __init__(self, optics=None, *, optics_diagnostics=False, defer_optics=False,
                 keyed_optics_diagnostics=False, observe_perform_tail=False):
        self.done = Event()
        self._lock = Lock()
        self._rows = []
        # This queue holds only validated immutable ROI bytes (at most
        # 256 * 118 * 82 * 4 bytes), never an original surface or log data.
        self._pending_optics = [] if defer_optics else None
        self._matching = False
        self._keyed_optics_pending = bool(keyed_optics_diagnostics and defer_optics)
        self._keyed_first_unknown = None
        self._observe_perform_tail = observe_perform_tail
        self._pending_row_paint = {}
        self._optics_states = [] if optics_diagnostics or self._keyed_optics_pending else None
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
                keys = row.keys() - {"perform_tail", "row_paint"} if self._observe_perform_tail else row.keys()
                if (keys != {"kind", "seq", "t_us"} or type(row["seq"]) is not int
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
                if "perform_tail" in row:
                    # A malformed/partial optional witness must not discard the
                    # independently valid optical capture.
                    entries = row["perform_tail"]
                    row = {k: v for k, v in row.items() if k != "perform_tail"}
                    if data is not None and perform_tail_entries(entries):
                        row["perform_tail"] = [list(entry) for entry in entries]
                if "row_paint" in row:
                    # Native geometry is only a candidate. The packet keeps a
                    # row binding only after the existing independent optics
                    # recognizes both glyph/stem in this exact borrowed crop.
                    if data is not None and cursor is not None and qualified_row_paint(row, optical=False):
                        self._pending_row_paint[len(self._rows)] = list(row["row_paint"])
                    row = {k: v for k, v in row.items() if k != "row_paint"}
                self._fresh += int(data is not None)
                self._seq += 1
                dy = None
                if data is not None and cursor is not None and self.optics is not None:
                    if self._pending_optics is not None:
                        diagnostic = len(self._optics_states) if self._optics_states is not None else None
                        self._pending_optics.append((len(self._rows), diagnostic, self.optics, layout, data, cursor))
                    else:
                        dy = self.optics.displacement(layout, data, cursor)
                        if dy is not None:
                            row = {**row, "note_dy": dy}
                            self._identified += 1
                if self._optics_states is not None and self.optics is not None:
                    self._optics_states.append((row["t_us"], _frame_optics(data, cursor, dy)))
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
                if self._observe_perform_tail and perform_tail_observation(self._rows) is None:
                    for record in self._rows:
                        record.pop("perform_tail", None)
                    self._pending_row_paint.clear()
                self.done.set()
            return True

    def _fail(self, reason):
        self._failure = reason
        self._keyed_first_unknown = None
        self._rows.clear()
        self._pending_row_paint.clear()
        if self._pending_optics is not None:
            self._pending_optics.clear()
        if self._optics_states is not None:
            self._optics_states.clear()
        self.done.set()

    def cancel_deferred_optics(self):
        """Drop the pending ROI bytes on an abandoned owned keyed trial."""
        with self._lock:
            if self._pending_optics is not None and not self._failure:
                self._fail("canvas_canceled")

    def packet(self, *, keyed_observation_anchors=None):
        """Comparator input, not a visual verdict. Never contains byte data."""
        with self._lock:
            if self._failure or not self._ended or self._matching:
                return None
            if not self._pending_optics and not self._keyed_optics_pending:
                self._qualify_row_paints()
                return {**HEADER, "records": [dict(record) for record in self._rows]}
            pending, self._pending_optics = self._pending_optics, []
            self._matching = True
            clef_scope = self._clef_scope(keyed_observation_anchors)

        # Do not hold the callback lock while matching. In the keyed worker
        # this runs only after native evidence and the complete frame stream.
        matches = []
        try:
            for index, diagnostic, optics, layout, data, cursor in pending:
                with self._lock:
                    if self._failure:
                        break
                dy = optics.displacement(layout, data, cursor)
                if dy is not None:
                    matches.append((index, diagnostic, dy))
        except Exception:
            with self._lock:
                self._fail("canvas_optics")

        direct_matches = {index for index, _, _ in matches}
        # Optional exact composite proof is deferred, after native judgment
        # and window close. Neither a matching clock nor a bbox supplies Y.
        if clef_scope is not None:
            try:
                matches.extend(self._clef_recovery(clef_scope, pending, matches))
            except Exception:
                pass  # Optional atlas or proof failure cannot affect the strict receipt.

        # There is no second matcher pass on recognized or unrelated frames.
        try:
            witness = self._first_unknown_witness(pending, matches) if self._keyed_optics_pending else None
        except Exception:
            witness = None  # A one-frame diagnosis cannot change any admitted trace.
        with self._lock:
            self._matching = self._keyed_optics_pending = False
            if self._failure:
                return None
            self._keyed_first_unknown = (
                witness if type(witness) is str and witness in KEYED_OPTICS_WITNESSES else None)
            for index, diagnostic, dy in matches:
                row = self._rows[index]
                row["note_dy"] = dy
                if diagnostic is not None:
                    self._optics_states[diagnostic] = (
                        row["t_us"], "matched_zero" if dy == 0 else "matched_displaced")
            self._identified += len(matches)
            self._qualify_row_paints(direct_matches)
            return {**HEADER, "records": [dict(record) for record in self._rows]}

    def _qualify_row_paints(self, direct_matches=None):
        # Call under the collector lock. Clef-overwrite recovery remains
        # separate; it must not satisfy this full unoverwritten row witness.
        anchor = next((r["t_us"] for r in self._rows if r.get("name") == "judgment"), None)
        for index, paint in self._pending_row_paint.items():
            row = self._rows[index]
            if (anchor is not None and 0 <= row["t_us"] - anchor <= 1_000_000
                    and (direct_matches is None or index in direct_matches)
                    and qualified_row_paint({**row, "row_paint": paint})):
                row["row_paint"] = paint
        self._pending_row_paint.clear()

    def _clef_scope(self, times):
        """Call under the collector lock; frame copies never include crop bytes."""
        if (not self._keyed_optics_pending or type(times) is not tuple or len(times) != 2
                or any(type(t) is not int for t in times) or not times[0] < times[1]
                or type(getattr(self.optics, "clef_composite", None)) is not ClefCompositedFirstL
                or self._anchors != ["input_received", "judgment", "window_end"]):
            return None
        anchors = [r for r in self._rows if r["kind"] == "anchor"]
        if ((anchors[0]["t_us"], anchors[1]["t_us"]) != times or anchors[1]["score_delta"] != 35
                or not times[1] < anchors[2]["t_us"]):
            return None
        frames = [(i, r["t_us"]) for i, r in enumerate(self._rows) if r["kind"] == "frame"]
        baseline = next((i for i in range(len(frames)-1, -1, -1) if frames[i][1] < times[0]), None)
        return (frames[baseline:], times[1]) if baseline is not None else None

    @staticmethod
    def _clef_recovery(scope, pending, matches):
        frames, judged = scope
        known = {i: dy for i, _, dy in matches}
        if known.get(frames[0][0]) != 0:
            return []
        queued = {i: (diagnostic, optics, layout, data, cursor)
                  for i, diagnostic, optics, layout, data, cursor in pending}
        recovered, strict_excursion = [], False
        for i, stamp in frames:
            if i in known:
                strict_excursion |= stamp >= judged and known[i] > 0
                continue
            if not strict_excursion or stamp < judged or i not in queued:
                break
            diagnostic, optics, layout, data, cursor = queued[i]
            state, dy = optics.clef_composite.probe(layout, data, cursor)
            if (state != "matched_overwrite" or type(dy) is not int or not 0 <= dy <= DY_MAX
                    or optics.unmatched_witness(layout, data, cursor) != "opaque_unmatched_in_scope"):
                break  # The comparer cannot bridge an unobserved frame.
            recovered.append((i, diagnostic, dy))
        return recovered

    def _first_unknown_witness(self, pending, matches):
        # Follow the keyed aligner's exact last-pre-input baseline and first hole.
        if (self._anchors != ["input_received", "judgment", "window_end"]
                or len(self._optics_states) != self._seq):
            return None
        start = next(row["t_us"] for row in self._rows if row.get("name") == "input_received")
        frames = [(i, r) for i, r in enumerate(self._rows) if r["kind"] == "frame"]
        baseline = next((i for i in range(len(frames) - 1, -1, -1) if frames[i][1]["t_us"] < start), None)
        if baseline is None:
            return None
        matched = {i for i, _, _ in matches}
        unknown = next(((i, r) for i, r in frames[baseline:] if i not in matched), None)
        if unknown is None:
            return None
        index, row = unknown
        state = self._optics_states[row["seq"]][1]
        if state in KEYED_OPTICS_WITNESSES:
            return state
        for i, _, optics, layout, data, cursor in pending:
            if i == index:
                return optics.unmatched_witness(layout, data, cursor)
        return None

    def keyed_optics_diagnostic(self):
        with self._lock:
            return self._keyed_first_unknown if self._ended and not self._failure else None

    def optics_diagnostic(self):
        """Fixed geometry/recognition classes, not pixels or proof of absence."""
        with self._lock:
            if (self._failure or not self._ended or self._matching or self._pending_optics
                    or self._anchors != ["judgment", "window_end"]
                    or self._optics_states is None or len(self._optics_states) != self._seq):
                return None
            judged = next(row["t_us"] for row in self._rows if row.get("name") == "judgment")
            last_pre, post = "no_pre_frame", {}
            for t_us, state in self._optics_states:
                if t_us < judged:
                    last_pre = state
                else:
                    post[state] = post.get(state, 0) + 1
            if not post:
                return None
            return {"schema": 1, "last_pre": last_pre, "post_total": sum(post.values()), "post": post}

    def summary(self):
        with self._lock:
            return {"state": self._failure or ("complete" if self._ended else "incomplete"),
                    "handoffs": self._seq, "fresh_crops": self._fresh,
                    "identified_frames": self._identified,
                    "note": "identified" if self._identified else "unidentified"}
